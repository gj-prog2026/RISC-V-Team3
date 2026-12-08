#include <gtest/gtest.h>
#include <memory>
#include <unordered_map>
#include <vector>
#include <cstdint>
#include "verilated.h"
#include "Vmmu_top.h"

static constexpr uint8_t PRIV_U = 0, PRIV_S = 1, PRIV_M = 3;

struct Acc {
    bool     done  = false;
    bool     fault = false;
    uint32_t cause = 0;
    uint32_t tval  = 0;
    uint64_t pa    = 0;
};

class MmuTopTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vmmu_top>         top;

    std::unordered_map<uint64_t, uint32_t> mem;
    std::vector<uint64_t> read_log;
    uint64_t err_addr = ~0ULL;
    int      latency  = 0;
    bool     pending  = false;
    int      cnt      = 0;
    uint64_t paddr    = 0;
    bool     rvalid   = false;
    bool     rerr     = false;
    uint32_t rdata    = 0;

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        top = std::make_unique<Vmmu_top>(ctx.get());

        top->clk            = 0;
        top->rst            = 1;
        top->satp_mode_i    = 1;
        top->satp_ppn_i     = 0x80000;
        top->priv_i         = PRIV_S;
        top->mprv_i         = 0;
        top->mpp_i          = PRIV_U;
        top->sum_i          = 0;
        top->mxr_i          = 0;
        top->sfence_i       = 0;
        top->kill_i         = 0;
        top->if_req_i       = 0;
        top->if_va_i        = 0;
        top->mem_req_i      = 0;
        top->mem_va_i       = 0;
        top->mem_is_store_i = 0;

        mem[0x080000004ULL] = 0x20000401;
        mem[0x080000008ULL] = 0x2010004B;
        mem[0x08000000CULL] = 0x2010044B;
        mem[0x080000014ULL] = 0x20000441;

        mem[0x08000100CULL] = 0x200040C7;
        mem[0x080001010ULL] = 0x20000801;
        mem[0x080001018ULL] = 0x200080D7;
        mem[0x08000101CULL] = 0x2000C043;
        mem[0x080001020ULL] = 0x20010087;
        mem[0x080001024ULL] = 0xC00140C7;
        mem[0x080001028ULL] = 0x2001804B;

        drive_mem();
        for (int i = 0; i < 3; i++) tick();
        top->rst = 0;
        tick();
        read_log.clear();
    }

    void TearDown() override { top->final(); }

    uint32_t read_mem(uint64_t a) {
        auto it = mem.find(a);
        return it == mem.end() ? 0 : it->second;
    }

    void drive_mem() {
        top->ptw_mem_ready_i  = !pending;
        top->ptw_mem_rvalid_i = rvalid;
        top->ptw_mem_err_i    = rerr;
        top->ptw_mem_rdata_i  = rdata;
    }

    void tick() {
        drive_mem();
        top->clk = 0;
        top->eval();

        bool     accept = top->ptw_mem_req_o && !pending;
        uint64_t a      = top->ptw_mem_addr_o;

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
            read_log.push_back(a);
        }
        rvalid = n_rvalid;
        rerr   = n_err;
        rdata  = n_data;

        drive_mem();
        top->eval();
    }

    void settle() {
        for (int i = 0; i < 3; i++) tick();
    }

    Acc data_access(uint32_t va, bool store) {
        top->mem_req_i      = 1;
        top->mem_va_i       = va;
        top->mem_is_store_i = store;
        top->eval();
        Acc r;
        for (int t = 0; t < 200; t++) {
            if (top->mem_fault_o) {
                r.done = true; r.fault = true;
                r.cause = top->mem_cause_o; r.tval = top->mem_tval_o;
                break;
            }
            if (!top->mem_stall_o) {
                r.done = true; r.pa = top->mem_pa_o;
                break;
            }
            tick();
        }
        top->mem_req_i = 0;
        top->eval();
        settle();
        return r;
    }

    Acc fetch(uint32_t va) {
        top->if_req_i = 1;
        top->if_va_i  = va;
        top->eval();
        Acc r;
        for (int t = 0; t < 200; t++) {
            if (top->if_fault_o) {
                r.done = true; r.fault = true;
                r.cause = top->if_cause_o; r.tval = top->if_tval_o;
                break;
            }
            if (!top->if_stall_o) {
                r.done = true; r.pa = top->if_pa_o;
                break;
            }
            tick();
        }
        top->if_req_i = 0;
        top->eval();
        settle();
        return r;
    }

    void pulse_sfence() { top->sfence_i = 1; tick(); top->sfence_i = 0; top->eval(); }
    void pulse_kill()   { top->kill_i   = 1; tick(); top->kill_i   = 0; top->eval(); }
};

TEST_F(MmuTopTest, BareModeBypass) {
    top->satp_mode_i = 0;
    Acc r = data_access(0x12345678, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x012345678ULL);
    EXPECT_TRUE(read_log.empty());
}

TEST_F(MmuTopTest, MModeBypass) {
    top->priv_i = PRIV_M;
    Acc r = fetch(0x00403ABC);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x000403ABCULL);
    EXPECT_TRUE(read_log.empty());
}

TEST_F(MmuTopTest, LoadWalksThenHits) {
    Acc r = data_access(0x00403ABC, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080010ABCULL);
    EXPECT_EQ(read_log.size(), 2u);

    r = data_access(0x00403004, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080010004ULL);
    EXPECT_EQ(read_log.size(), 2u);
}

TEST_F(MmuTopTest, MegapageLoad) {
    Acc r = data_access(0x00805ABC, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080405ABCULL);
    EXPECT_EQ(read_log.size(), 1u);
}

TEST_F(MmuTopTest, FetchFromExecutablePage) {
    Acc r = fetch(0x0040A010);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080060010ULL);
}

TEST_F(MmuTopTest, FetchFromNonExecutablePageFaults12) {
    Acc r = fetch(0x00403000);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 12u);
    EXPECT_EQ(r.tval, 0x00403000u);
}

TEST_F(MmuTopTest, StoreToReadOnlyFaults15) {
    Acc r = data_access(0x00407010, true);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 15u);
    EXPECT_EQ(r.tval, 0x00407010u);
}

TEST_F(MmuTopTest, SupervisorUserPageNeedsSum) {
    Acc r = data_access(0x00406000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 13u);

    top->sum_i = 1;
    r = data_access(0x00406000, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080020000ULL);
}

TEST_F(MmuTopTest, UserModeKernelPageFaults) {
    top->priv_i = PRIV_U;
    Acc r = data_access(0x00403000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 13u);
}

TEST_F(MmuTopTest, AccessedBitClearFaultsSvade) {
    Acc r = data_access(0x00408000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 13u);
}

TEST_F(MmuTopTest, InvalidPteLoadAndStoreCauses) {
    Acc r = data_access(0x01000000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 13u);
    EXPECT_EQ(r.tval, 0x01000000u);

    r = data_access(0x01000000, true);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 15u);
}

TEST_F(MmuTopTest, MisalignedMegapageFaults) {
    Acc r = data_access(0x00C00000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 13u);
}

TEST_F(MmuTopTest, PhysicalAddressAbove32BitsAccessFault5) {
    Acc r = data_access(0x00409000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 5u);
}

TEST_F(MmuTopTest, WalkReadErrorAccessFaults) {
    err_addr = 0x080000004ULL;
    Acc r = data_access(0x00403000, false);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 5u);

    r = fetch(0x0040A000);
    ASSERT_TRUE(r.fault);
    EXPECT_EQ(r.cause, 1u);
}

TEST_F(MmuTopTest, MprvTranslatesDataNotFetch) {
    top->priv_i = PRIV_M;
    top->mprv_i = 1;
    top->mpp_i  = PRIV_S;

    Acc r = data_access(0x00403ABC, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080010ABCULL);

    r = fetch(0x00403ABC);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x000403ABCULL);
}

TEST_F(MmuTopTest, SfenceClearsTlbKillDoesNot) {
    data_access(0x00403000, false);
    EXPECT_EQ(read_log.size(), 2u);

    pulse_kill();
    data_access(0x00403000, false);
    EXPECT_EQ(read_log.size(), 2u);

    pulse_sfence();
    data_access(0x00403000, false);
    EXPECT_EQ(read_log.size(), 4u);
}

TEST_F(MmuTopTest, KillMidWalkThenRetrySucceeds) {
    latency = 5;
    top->mem_req_i      = 1;
    top->mem_va_i       = 0x00403000;
    top->mem_is_store_i = 0;
    tick();
    tick();
    top->mem_req_i = 0;
    pulse_kill();
    for (int i = 0; i < 20; i++) {
        EXPECT_EQ(top->mem_fault_o, 0);
        tick();
    }
    latency = 0;
    Acc r = data_access(0x00403ABC, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080010ABCULL);
}

TEST_F(MmuTopTest, DataMissWalkedBeforeFetchMiss) {
    top->if_req_i       = 1;
    top->if_va_i        = 0x0040A010;
    top->mem_req_i      = 1;
    top->mem_va_i       = 0x00805ABC;
    top->mem_is_store_i = 0;
    top->eval();

    for (int t = 0; t < 200 && (top->if_stall_o || top->mem_stall_o); t++) tick();

    ASSERT_FALSE(read_log.empty());
    EXPECT_EQ(read_log[0], 0x080000008ULL);
    EXPECT_EQ(top->mem_pa_o, 0x080405ABCULL);
    EXPECT_EQ(top->if_pa_o,  0x080060010ULL);
    top->if_req_i  = 0;
    top->mem_req_i = 0;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}