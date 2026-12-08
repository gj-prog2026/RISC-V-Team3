#include <gtest/gtest.h>
#include <memory>
#include <random>
#include <cstdint>
#include "verilated.h"
#include "Vmmu_tlb.h"

static constexpr int ENTRIES = 16;

struct Lookup {
    bool     hit  = false;
    uint32_t ppn  = 0;
    bool     mega = false;
    uint32_t perm = 0;
};

class MmuTlbTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vmmu_tlb>         top;

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        top = std::make_unique<Vmmu_tlb>(ctx.get());

        top->clk           = 0;
        top->rst           = 1;
        top->flush_i       = 0;
        top->lookup_vpn_i  = 0;
        top->refill_i      = 0;
        top->refill_vpn_i  = 0;
        top->refill_ppn_i  = 0;
        top->refill_mega_i = 0;
        top->refill_perm_i = 0;

        for (int i = 0; i < 3; i++) tick();
        top->rst = 0;
        tick();
    }

    void TearDown() override { top->final(); }

    void tick() {
        top->clk = 0;
        top->eval();
        top->clk = 1;
        top->eval();
        top->clk = 0;
        top->eval();
    }

    Lookup lookup(uint32_t vpn) {
        top->lookup_vpn_i = vpn;
        top->eval();
        Lookup r;
        r.hit  = top->hit_o;
        r.ppn  = top->ppn_o;
        r.mega = top->mega_o;
        r.perm = top->perm_o;
        return r;
    }

    void refill(uint32_t vpn, uint32_t ppn, bool mega, uint32_t perm, bool flush = false) {
        top->refill_i      = 1;
        top->refill_vpn_i  = vpn;
        top->refill_ppn_i  = ppn;
        top->refill_mega_i = mega;
        top->refill_perm_i = perm;
        top->flush_i       = flush;
        tick();
        top->refill_i = 0;
        top->flush_i  = 0;
        top->eval();
    }

    void flush() {
        top->flush_i = 1;
        tick();
        top->flush_i = 0;
        top->eval();
    }
};

TEST_F(MmuTlbTest, MissAfterReset) {
    for (uint32_t vpn : {0x00000u, 0x00403u, 0x00800u, 0xFFFFFu}) {
        EXPECT_FALSE(lookup(vpn).hit) << "vpn " << std::hex << vpn;
    }
}

TEST_F(MmuTlbTest, Refill4KiBHitsOnlyItsOwnPage) {
    refill(0x00403, 0x80010, false, 0xC7);

    Lookup r = lookup(0x00403);
    ASSERT_TRUE(r.hit);
    EXPECT_EQ(r.ppn, 0x80010u);
    EXPECT_FALSE(r.mega);
    EXPECT_EQ(r.perm, 0xC7u);

    EXPECT_FALSE(lookup(0x00404).hit);   // same VPN1, different VPN0
    EXPECT_FALSE(lookup(0x00803).hit);   // different VPN1, same VPN0
}

TEST_F(MmuTlbTest, MegapageCoversEveryVpn0) {
    refill(0x00800, 0x80400, true, 0x4B);

    for (uint32_t vpn0 : {0x000u, 0x001u, 0x155u, 0x3FFu}) {
        Lookup r = lookup(0x00800 | vpn0);
        ASSERT_TRUE(r.hit) << "vpn0 " << std::hex << vpn0;
        EXPECT_EQ(r.ppn, 0x80400u);
        EXPECT_TRUE(r.mega);
        EXPECT_EQ(r.perm, 0x4Bu);
    }
    EXPECT_FALSE(lookup(0x00C00).hit);   // next VPN1
}

TEST_F(MmuTlbTest, RoundRobinOverwritesOldestWhenFull) {
    for (int i = 0; i < ENTRIES; i++) {
        refill(0x10000 + i, 0x100 + i, false, 0x01);
    }
    for (int i = 0; i < ENTRIES; i++) {
        Lookup r = lookup(0x10000 + i);
        ASSERT_TRUE(r.hit) << "slot " << i;
        EXPECT_EQ(r.ppn, uint32_t(0x100 + i));
    }

    refill(0x20000, 0x999, false, 0x01);   // 17th refill -> slot 0

    EXPECT_FALSE(lookup(0x10000).hit);
    for (int i = 1; i < ENTRIES; i++) {
        EXPECT_TRUE(lookup(0x10000 + i).hit) << "slot " << i;
    }
    Lookup r = lookup(0x20000);
    ASSERT_TRUE(r.hit);
    EXPECT_EQ(r.ppn, 0x999u);
}

TEST_F(MmuTlbTest, FlushClearsEverything) {
    refill(0x00403, 0x80010, false, 0xC7);
    refill(0x00800, 0x80400, true,  0x4B);
    flush();

    EXPECT_FALSE(lookup(0x00403).hit);
    EXPECT_FALSE(lookup(0x00800).hit);
    EXPECT_FALSE(lookup(0x00855).hit);

    refill(0x00403, 0x80011, false, 0xC7);   // still works after a flush
    Lookup r = lookup(0x00403);
    ASSERT_TRUE(r.hit);
    EXPECT_EQ(r.ppn, 0x80011u);
}

TEST_F(MmuTlbTest, FlushBeatsRefillInSameCycle) {
    refill(0x00403, 0x80010, false, 0xC7);
    refill(0x00800, 0x80400, true, 0x4B, /*flush=*/true);

    EXPECT_FALSE(lookup(0x00800).hit);   // refill dropped
    EXPECT_FALSE(lookup(0x00403).hit);   // older entry flushed too
}

TEST_F(MmuTlbTest, LowestIndexWinsMegapageFirst) {
    refill(0x00800, 0x80400, true,  0x4B);   // slot 0
    refill(0x00805, 0x12345, false, 0xC7);   // slot 1, inside the megapage

    Lookup r = lookup(0x00805);
    ASSERT_TRUE(r.hit);
    EXPECT_EQ(r.ppn, 0x80400u);
    EXPECT_TRUE(r.mega);
}

TEST_F(MmuTlbTest, LowestIndexWins4KiBFirst) {
    refill(0x00805, 0x12345, false, 0xC7);   // slot 0
    refill(0x00800, 0x80400, true,  0x4B);   // slot 1, covers slot 0's page

    Lookup r = lookup(0x00805);
    ASSERT_TRUE(r.hit);
    EXPECT_EQ(r.ppn, 0x12345u);
    EXPECT_FALSE(r.mega);

    r = lookup(0x00806);                     // only the megapage covers this
    ASSERT_TRUE(r.hit);
    EXPECT_EQ(r.ppn, 0x80400u);
}

TEST_F(MmuTlbTest, RandomAgainstModel) {
    struct Entry { bool v; uint32_t tag, ppn; bool mega; uint32_t perm; };
    Entry m[ENTRIES] = {};
    int   ptr = 0;

    auto model_lookup = [&](uint32_t vpn) {
        Lookup r;
        for (int i = 0; i < ENTRIES; i++) {
            const Entry& e = m[i];
            if (e.v && (e.tag >> 10) == (vpn >> 10) &&
                (e.mega || (e.tag & 0x3FF) == (vpn & 0x3FF))) {
                r.hit = true; r.ppn = e.ppn; r.mega = e.mega; r.perm = e.perm;
                break;
            }
        }
        return r;
    };

    std::mt19937 rng(12345);
    auto rand_vpn = [&] { return ((rng() % 4) << 10) | (rng() % 8); };  // small space -> many hits

    for (int it = 0; it < 50000; it++) {
        uint32_t op = rng() % 20;

        if (op == 0) {
            flush();
            for (auto& e : m) e.v = false;
        } else if (op <= 6) {
            uint32_t vpn  = rand_vpn();
            uint32_t ppn  = rng() & 0x3FFFFF;
            bool     mega = (rng() % 4) == 0;
            uint32_t perm = rng() & 0xFF;
            bool     fl   = (rng() % 50) == 0;
            refill(vpn, ppn, mega, perm, fl);
            if (fl) {
                for (auto& e : m) e.v = false;
            } else {
                m[ptr] = {true, vpn, ppn, mega, perm};
                ptr = (ptr + 1) % ENTRIES;
            }
        } else {
            uint32_t vpn = rand_vpn();
            Lookup got = lookup(vpn);
            Lookup exp = model_lookup(vpn);
            ASSERT_EQ(got.hit, exp.hit) << "iter " << it << " vpn " << std::hex << vpn;
            if (exp.hit) {
                ASSERT_EQ(got.ppn,  exp.ppn)  << "iter " << it;
                ASSERT_EQ(got.mega, exp.mega) << "iter " << it;
                ASSERT_EQ(got.perm, exp.perm) << "iter " << it;
            }
        }
    }
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}