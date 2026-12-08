#include <gtest/gtest.h>
#include <memory>
#include <unordered_map>
#include <cstdint>
#include "verilated.h"
#include "Vptw_top.h"

enum class Outcome { Timeout, Refill, PageFault, AccessFault };

struct WalkResult {
    Outcome  kind  = Outcome::Timeout;
    uint32_t ppn   = 0;
    uint32_t vpn   = 0;
    uint32_t perm  = 0;
    bool     mega  = false;
    bool     inst  = false;
    bool     store = false;
};

class PtwTopTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vptw_top>         top;

    // ---- fake memory: one outstanding read, data after (latency + 1) cycles ----
    std::unordered_map<uint64_t, uint32_t> mem;
    uint64_t err_addr = ~0ULL;   // reading this address returns mem_err_i = 1
    int      latency  = 0;
    bool     pending  = false;
    int      cnt      = 0;
    uint64_t paddr    = 0;
    bool     rvalid   = false;   // registered memory outputs
    bool     rerr     = false;
    uint32_t rdata    = 0;

    static constexpr uint32_t SATP_PPN = 0x80000;   // root table at PA 0x8000_0000

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        top = std::make_unique<Vptw_top>(ctx.get());

        top->clk            = 0;
        top->rst            = 1;
        top->req_valid_i    = 0;
        top->req_vpn_i      = 0;
        top->req_is_inst_i  = 0;
        top->req_is_store_i = 0;
        top->flush_i        = 0;
        top->satp_ppn_i     = SATP_PPN;

        // root table (level 1), index = VPN[1]
        mem[0x080000004ULL] = 0x20000401;  // VPN1=1: pointer -> table at PPN 0x80001
        mem[0x080000008ULL] = 0x2010004B;  // VPN1=2: megapage leaf, PPN 0x80400, A X R V
        mem[0x08000000CULL] = 0x2010044B;  // VPN1=3: megapage leaf, PPN 0x80401 (misaligned)
                                           // VPN1=4: absent -> reads 0 (V = 0)
        mem[0x080000014ULL] = 0x20000441;  // VPN1=5: pointer with A set (reserved)

        // level-0 table at PPN 0x80001 (PA 0x8000_1000), index = VPN[0]
        mem[0x08000100CULL] = 0x200040C7;  // VPN0=3: 4 KiB leaf, PPN 0x80010, D A W R V
        mem[0x080001010ULL] = 0x20000801;  // VPN0=4: pointer at level 0

        for (int i = 0; i < 3; i++) tick();
        top->rst = 0;
        tick();
    }

    void TearDown() override { top->final(); }

    uint32_t read_mem(uint64_t a) {
        auto it = mem.find(a);
        return it == mem.end() ? 0 : it->second;
    }

    void drive_mem() {
        top->mem_ready_i  = !pending;
        top->mem_rvalid_i = rvalid;
        top->mem_err_i    = rerr;
        top->mem_rdata_i  = rdata;
    }

    void tick() {
        drive_mem();
        top->clk = 0;
        top->eval();

        bool     accept = top->mem_req_o && !pending;   // sampled before the edge
        uint64_t a      = top->mem_addr_o;

        top->clk = 1;
        top->eval();

        bool     n_rvalid = false;
        bool     n_err    = false;
        uint32_t n_data   = rdata;
        if (top->rst) {
            pending = false;
            cnt     = 0;
            n_data  = 0;
        } else if (pending) {
            if (cnt == 0) {
                n_rvalid = true;
                n_data   = read_mem(paddr);
                n_err    = (paddr == err_addr);
                pending  = false;
            } else {
                cnt--;
            }
        } else if (accept) {
            pending = true;
            paddr   = a;
            cnt     = latency;
        }
        rvalid = n_rvalid;
        rerr   = n_err;
        rdata  = n_data;

        drive_mem();
        top->eval();
    }

    WalkResult run_walk(uint32_t vpn, bool inst, bool store) {
        top->req_valid_i    = 1;
        top->req_vpn_i      = vpn;
        top->req_is_inst_i  = inst;
        top->req_is_store_i = store;
        tick();
        top->req_valid_i    = 0;

        WalkResult r;
        for (int t = 0; t < 100; t++) {
            if (top->refill_o) {
                r.kind = Outcome::Refill;
                r.ppn  = top->refill_ppn_o;
                r.vpn  = top->refill_vpn_o;
                r.perm = top->refill_perm_o;
                r.mega = top->refill_mega_o;
                r.inst = top->refill_is_inst_o;
                break;
            }
            if (top->page_fault_o || top->access_fault_o) {
                r.kind  = top->page_fault_o ? Outcome::PageFault : Outcome::AccessFault;
                r.inst  = top->fault_is_inst_o;
                r.store = top->fault_is_store_o;
                break;
            }
            tick();
        }
        for (int t = 0; t < 20 && top->busy_o; t++) tick();
        return r;
    }
};

TEST_F(PtwTopTest, IdleAfterReset) {
    EXPECT_EQ(top->busy_o, 0);
    EXPECT_EQ(top->mem_req_o, 0);
    EXPECT_EQ(top->refill_o, 0);
    EXPECT_EQ(top->page_fault_o, 0);
    EXPECT_EQ(top->access_fault_o, 0);
}

TEST_F(PtwTopTest, FourKiBPagePointerThenLeaf) {
    WalkResult r = run_walk(0x00403, false, false);
    ASSERT_EQ(r.kind, Outcome::Refill);
    EXPECT_EQ(r.ppn,  0x80010u);
    EXPECT_EQ(r.vpn,  0x00403u);
    EXPECT_EQ(r.perm, 0xC7u);
    EXPECT_FALSE(r.mega);
    EXPECT_FALSE(r.inst);
}

TEST_F(PtwTopTest, MegapageLeafAtLevel1) {
    WalkResult r = run_walk(0x00800, true, false);
    ASSERT_EQ(r.kind, Outcome::Refill);
    EXPECT_EQ(r.ppn,  0x80400u);
    EXPECT_EQ(r.perm, 0x4Bu);
    EXPECT_TRUE(r.mega);
    EXPECT_TRUE(r.inst);
}

TEST_F(PtwTopTest, MisalignedMegapagePageFault) {
    WalkResult r = run_walk(0x00C00, false, false);
    EXPECT_EQ(r.kind, Outcome::PageFault);
}

TEST_F(PtwTopTest, InvalidPteStorePageFault) {
    WalkResult r = run_walk(0x01000, false, true);
    ASSERT_EQ(r.kind, Outcome::PageFault);
    EXPECT_FALSE(r.inst);
    EXPECT_TRUE(r.store);
}

TEST_F(PtwTopTest, PointerWithReservedBitPageFault) {
    WalkResult r = run_walk(0x01400, false, false);
    EXPECT_EQ(r.kind, Outcome::PageFault);
}

TEST_F(PtwTopTest, PointerAtLevel0PageFault) {
    WalkResult r = run_walk(0x00404, false, false);
    EXPECT_EQ(r.kind, Outcome::PageFault);
}

TEST_F(PtwTopTest, MemErrorAccessFault) {
    err_addr = 0x080000004ULL;
    WalkResult r = run_walk(0x00403, true, false);
    ASSERT_EQ(r.kind, Outcome::AccessFault);
    EXPECT_TRUE(r.inst);
}

TEST_F(PtwTopTest, FlushInWaitDrainsThenCleanWalk) {
    latency = 5;

    top->req_valid_i    = 1;
    top->req_vpn_i      = 0x00403;
    top->req_is_inst_i  = 0;
    top->req_is_store_i = 0;
    tick();                         // IDLE -> REQ
    top->req_valid_i = 0;
    tick();                         // REQ: accepted -> WAIT
    top->flush_i = 1;
    tick();                         // WAIT -> DRAIN
    top->flush_i = 0;

    for (int t = 0; t < 20; t++) {
        EXPECT_EQ(top->refill_o, 0);
        EXPECT_EQ(top->page_fault_o, 0);
        EXPECT_EQ(top->access_fault_o, 0);
        tick();
    }
    EXPECT_EQ(top->busy_o, 0);

    latency = 0;
    WalkResult r = run_walk(0x00403, false, false);
    ASSERT_EQ(r.kind, Outcome::Refill);
    EXPECT_EQ(r.ppn, 0x80010u);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}