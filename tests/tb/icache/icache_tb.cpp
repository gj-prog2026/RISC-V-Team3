// Unit tests for the i-cache: rtl/Cache/icache/icache.sv + rtl/Cache/directmap/data_cache.sv
//
// The testbench plays the memory side (mem_arbiter + sdram_ctrl) with a configurable latency
// and checks the handshake every cycle:
//   - once MemReq goes high, it must stay high until MemReady (the arbiter locks onto it)
//   - MemAddr must not change while the request is waiting
// If MemReq drops early, the model behaves like an sdram_ctrl that had not accepted the
// request yet: nobody ever answers. That is the fence.i deadlock found on 7 Dec 2026.
//
// Run: ./tests/tb/icache/run_icache_tb.sh
// Test another version: ICACHE=/path/to/icache.sv ./tests/tb/icache/run_icache_tb.sh
#include "gtest/gtest.h"
#include "Vicache.h"
#include "verilated.h"
#include <cstdint>

static uint32_t word_at(uint32_t a) { return (a * 2654435761u) ^ 0x5A5A5A5Au; }

static const uint32_t A   = 0x80001000;     // cacheable addresses (set = A[7:2])
static const uint32_t ROM = 0xBFC00010;     // boot rom: never cached

struct Sample { bool miss, req, flush_done; uint32_t instr, addr; };

class ICacheTest : public ::testing::Test {
protected:
    Vicache* top = nullptr;

    // memory model
    int      latency  = 1;      // MemReady comes this many cycles after MemReq is first seen
    bool     pending  = false;
    uint32_t req_addr = 0;
    int      wait     = 0;
    int      requests = 0;      // memory requests started
    long     cyc      = 0;

    void SetUp() override { top = new Vicache; reset(); }
    void TearDown() override { top->final(); delete top; }

    void reset() {
        top->clk = 0; top->rst = 1; top->PC = ROM; top->Flush = 0;   // rom: idle after reset
        top->MemReady = 0; top->MemRData = 0;
        pending = false;
        for (int i = 0; i < 3; i++) tick();
        top->rst = 0;
        tick();
        requests = 0;
    }

    // one clock cycle: settle, let the memory answer, sample the outputs, rising edge
    Sample tick() {
        top->clk = 0;
        top->MemReady = 0;
        top->eval();

        bool ready = false;
        if (top->rst) {
            pending = false;                        // reset: the memory forgets everything too
        } else if (pending) {
            if (!top->MemReq) {
                ADD_FAILURE() << "cycle " << cyc << ": MemReq dropped before MemReady (request for 0x"
                              << std::hex << req_addr << " abandoned, the arbiter would stay locked)";
                pending = false;                    // nobody will ever answer it
            } else {
                if (top->MemAddr != req_addr)
                    ADD_FAILURE() << "cycle " << cyc << ": MemAddr changed while waiting: 0x" << std::hex
                                  << req_addr << " -> 0x" << top->MemAddr;
                if (--wait <= 0) ready = true;
            }
        } else if (top->MemReq) {
            pending = true; req_addr = top->MemAddr; wait = latency; requests++;
        }

        if (ready) {
            top->MemReady = 1;
            top->MemRData = word_at(req_addr);
            top->eval();
        }
        Sample s;
        s.miss       = top->Miss;
        s.req        = top->MemReq;
        s.flush_done = top->FlushDone;
        s.instr      = top->Instr;
        s.addr       = top->MemAddr;

        top->clk = 1;
        top->eval();
        if (ready) pending = false;
        cyc++;
        return s;
    }

    // present pc until the i-cache delivers an instruction; returns false if it never does
    bool fetch(uint32_t pc, uint32_t& instr, int& cycles, int limit = 200) {
        top->PC = pc;
        for (cycles = 1; cycles <= limit; cycles++) {
            Sample s = tick();
            if (!s.miss) { instr = s.instr; return true; }
        }
        ADD_FAILURE() << "fetch of 0x" << std::hex << pc << " never finished (stuck)";
        return false;
    }

    // hold Flush until FlushDone, like fence.i waiting in Execute; returns false if it never finishes
    bool flush(int& cycles, int limit = 200) {
        top->Flush = 1;
        for (cycles = 1; cycles <= limit; cycles++) {
            Sample s = tick();
            if (s.flush_done && pending)
                ADD_FAILURE() << "cycle " << cyc << ": FlushDone while a fill is still waiting";
            if (s.flush_done) { top->Flush = 0; tick(); return true; }
        }
        top->Flush = 0;
        ADD_FAILURE() << "flush never finished (FlushDone stuck at 0: deadlock)";
        return false;
    }
};

// ---------------- normal fetching ----------------

TEST_F(ICacheTest, ColdMissReadsMemory) {
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(instr, word_at(A));
    EXPECT_EQ(requests, 1);
}

TEST_F(ICacheTest, SecondFetchHits) {
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    requests = 0;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(instr, word_at(A));
    EXPECT_EQ(requests, 0) << "a hit must not go to memory";
    EXPECT_EQ(cycles, 1)   << "a hit must deliver in the same cycle";
}

TEST_F(ICacheTest, EveryNewWordIsAMiss) {        // one word per line
    uint32_t instr; int cycles;
    for (uint32_t pc = A; pc < A + 32; pc += 4) {
        ASSERT_TRUE(fetch(pc, instr, cycles));
        EXPECT_EQ(instr, word_at(pc));
    }
    EXPECT_EQ(requests, 8);
}

TEST_F(ICacheTest, SameSetEvicts) {               // 64 lines x 4 bytes: A and A+256 share a set
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    ASSERT_TRUE(fetch(A + 256, instr, cycles));
    EXPECT_EQ(instr, word_at(A + 256));
    requests = 0;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(instr, word_at(A));
    EXPECT_EQ(requests, 1) << "A should have been evicted by A+256";
}

TEST_F(ICacheTest, BootRomIsNotCached) {
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(ROM, instr, cycles));
    EXPECT_EQ(cycles, 1);
    EXPECT_EQ(requests, 0) << "the boot rom must never be fetched through memory";
}

TEST_F(ICacheTest, CorrectDataForAnyLatency) {
    for (int lat = 1; lat <= 12; lat++) {
        latency = lat;
        reset();
        uint32_t instr; int cycles;
        for (uint32_t pc = A; pc < A + 16; pc += 4) {
            ASSERT_TRUE(fetch(pc, instr, cycles)) << "latency " << lat;
            EXPECT_EQ(instr, word_at(pc)) << "latency " << lat;
        }
    }
}

TEST_F(ICacheTest, PcRedirectDuringFillKeepsAddress) {   // a taken branch while a miss is waiting
    latency = 6;
    for (int d = 0; d <= 8; d++) {                         // redirect d cycles after the miss starts
        reset();
        top->PC = A;
        for (int i = 0; i < d; i++) tick();
        top->PC = A + 0x40;                                 // MemAddr must stay put while waiting (checked in tick)
        uint32_t instr; int cycles;
        ASSERT_TRUE(fetch(A + 0x40, instr, cycles)) << "redirect after " << d;
        EXPECT_EQ(instr, word_at(A + 0x40)) << "redirect after " << d;
    }
}

// ---------------- fence.i (Flush) ----------------

TEST_F(ICacheTest, FlushWhenIdleInvalidates) {
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    ASSERT_TRUE(flush(cycles));
    EXPECT_LE(cycles, 3) << "an idle flush should finish within a couple of cycles";
    requests = 0;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(requests, 1) << "the line should have been invalidated";
    EXPECT_EQ(instr, word_at(A));
}

// The 7 Dec 2026 deadlock: fence.i reached Execute while the i-cache was waiting for a fill.
// Sweep when the flush arrives relative to the miss, with a slow memory like the SDRAM.
TEST_F(ICacheTest, FlushDuringFillDoesNotAbandonRequest) {
    latency = 8;
    for (int d = 0; d <= latency + 3; d++) {
        reset();
        top->PC = A;                                       // start a miss on A
        for (int i = 0; i < d; i++) tick();
        int cycles;
        ASSERT_TRUE(flush(cycles)) << "flush " << d << " cycles after the miss started";
        ASSERT_FALSE(pending) << "flush finished with a fill still waiting (d = " << d << ")";

        // after the flush the cache must be empty, even if the fill completed during it
        requests = 0;
        uint32_t instr;
        ASSERT_TRUE(fetch(A, instr, cycles)) << "d = " << d;
        EXPECT_EQ(requests, 1) << "A must miss after fence.i (d = " << d << ")";
        EXPECT_EQ(instr, word_at(A)) << "d = " << d;
    }
}

TEST_F(ICacheTest, BackToBackFlushes) {
    latency = 5;
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    for (int i = 0; i < 3; i++) ASSERT_TRUE(flush(cycles)) << "flush " << i;
    requests = 0;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(requests, 1);
    EXPECT_EQ(instr, word_at(A));
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}