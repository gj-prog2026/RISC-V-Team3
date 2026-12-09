// Unit tests for the i-cache: rtl/Cache/icache/icache.sv + rtl/Cache/icache/icache_lines.sv
// (direct mapped, 16 lines x 4 words; each miss reads the whole 16-byte line as one burst)
//
// The testbench plays the memory side (mem_arbiter + sdram_ctrl) and checks the handshake every cycle:
//   - every request is a burst (MemBurst = 1) for a 16-byte aligned line address
//   - once MemReq goes high, it must stay high until MemReady (the arbiter locks onto it)
//   - MemAddr must not change while the request is waiting
// A burst returns 4 beats: MemRValid pulses with the words at +0, +4, +8, +12, and MemReady
// comes with the 4th. `latency` sets the cycles to the first beat, `gap` the idle cycles
// between beats.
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

static const uint32_t A    = 0x80001000;    // cacheable, line aligned (index = A[7:4])
static const uint32_t ROM  = 0xBFC00010;    // boot rom: never cached
static const uint32_t WAY  = 16 * 16;       // 16 lines x 16 bytes: addresses this far apart share an index

struct Sample { bool miss, req, flush_done; uint32_t instr, addr; };

class ICacheTest : public ::testing::Test {
protected:
    Vicache* top = nullptr;

    // memory model
    int      latency  = 1;      // first beat comes this many cycles after MemReq is first seen
    int      gap      = 0;      // idle cycles between beats
    bool     pending  = false;
    uint32_t req_addr = 0;
    int      wait     = 0;
    int      beat     = 0;      // next beat of the current burst (0..3)
    int      requests = 0;      // memory requests started
    long     cyc      = 0;

    void SetUp() override { top = new Vicache; reset(); }
    void TearDown() override { top->final(); delete top; }

    void reset() {
        top->clk = 0; top->rst = 1; top->PC = ROM; top->Flush = 0;   // rom: idle after reset
        top->MemReady = 0; top->MemRValid = 0; top->MemRData = 0;
        pending = false;
        for (int i = 0; i < 3; i++) tick();
        top->rst = 0;
        tick();
        requests = 0;
    }

    int fill_cycles() const { return latency + 3 * (gap + 1); }    // MemReq seen -> MemReady

    // one clock cycle: settle, let the memory answer, sample the outputs, rising edge
    Sample tick() {
        top->clk = 0;
        top->MemReady = 0;
        top->MemRValid = 0;
        top->MemRData = 0xDEADBEEF;                 // garbage unless a beat is being delivered
        top->eval();

        bool valid = false, ready = false;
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
                if (--wait <= 0) {
                    valid = true;
                    ready = (beat == 3);
                }
            }
        } else if (top->MemReq) {
            if (!top->MemBurst)
                ADD_FAILURE() << "cycle " << cyc << ": request without MemBurst";
            if (top->MemAddr & 0xF)
                ADD_FAILURE() << "cycle " << cyc << ": request address 0x" << std::hex << top->MemAddr
                              << " is not 16-byte aligned";
            pending = true; req_addr = top->MemAddr; wait = latency; beat = 0; requests++;
        }

        if (valid) {
            top->MemRValid = 1;
            top->MemReady  = ready;
            top->MemRData  = word_at(req_addr + 4 * beat);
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
        if (valid) { beat++; wait = gap + 1; }
        if (ready) pending = false;
        cyc++;
        return s;
    }

    // present pc until the i-cache delivers an instruction; returns false if it never does
    bool fetch(uint32_t pc, uint32_t& instr, int& cycles, int limit = 300) {
        top->PC = pc;
        for (cycles = 1; cycles <= limit; cycles++) {
            Sample s = tick();
            if (!s.miss) { instr = s.instr; return true; }
        }
        ADD_FAILURE() << "fetch of 0x" << std::hex << pc << " never finished (stuck)";
        return false;
    }

    // hold Flush until FlushDone, like fence.i waiting in Execute; returns false if it never finishes
    bool flush(int& cycles, int limit = 300) {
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

TEST_F(ICacheTest, SequentialFetchesShareALine) {   // 4 words per line: 8 fetches = 2 lines
    uint32_t instr; int cycles;
    for (uint32_t pc = A; pc < A + 32; pc += 4) {
        ASSERT_TRUE(fetch(pc, instr, cycles));
        EXPECT_EQ(instr, word_at(pc));
    }
    EXPECT_EQ(requests, 2);
}

TEST_F(ICacheTest, SameSetEvicts) {               // 16 lines x 16 bytes: A and A+256 share an index
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    ASSERT_TRUE(fetch(A + WAY, instr, cycles));
    EXPECT_EQ(instr, word_at(A + WAY));
    requests = 0;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(instr, word_at(A));
    EXPECT_EQ(requests, 1) << "A should have been evicted by A+256";
    requests = 0;
    ASSERT_TRUE(fetch(A + 4, instr, cycles));          // the rest of A's line is back too
    EXPECT_EQ(instr, word_at(A + 4));
    EXPECT_EQ(requests, 0);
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
        for (uint32_t pc = A; pc < A + 32; pc += 4) {         // two lines, all 4 words of each
            ASSERT_TRUE(fetch(pc, instr, cycles)) << "latency " << lat;
            EXPECT_EQ(instr, word_at(pc)) << "latency " << lat << " pc 0x" << std::hex << pc;
        }
        EXPECT_EQ(requests, 2) << "latency " << lat;
    }
}

TEST_F(ICacheTest, PcRedirectDuringFillKeepsAddress) {   // a taken branch while a miss is waiting
    latency = 6; gap = 1;
    for (int d = 0; d <= fill_cycles() + 2; d++) {         // redirect d cycles after the miss starts
        reset();
        top->PC = A;
        for (int i = 0; i < d; i++) tick();
        top->PC = A + 0x40;                                 // MemAddr must stay put while waiting (checked in tick)
        uint32_t instr; int cycles;
        ASSERT_TRUE(fetch(A + 0x40, instr, cycles)) << "redirect after " << d;
        EXPECT_EQ(instr, word_at(A + 0x40)) << "redirect after " << d;
    }
}

// ---------------- 4-word lines ----------------

TEST_F(ICacheTest, AllWordsOfLineHitAfterFill) {
    latency = 5;
    uint32_t instr; int cycles;
    ASSERT_TRUE(fetch(A, instr, cycles));
    EXPECT_EQ(requests, 1);
    requests = 0;
    for (uint32_t pc = A; pc < A + 16; pc += 4) {
        ASSERT_TRUE(fetch(pc, instr, cycles));
        EXPECT_EQ(instr, word_at(pc)) << "pc 0x" << std::hex << pc;
        EXPECT_EQ(cycles, 1) << "pc 0x" << std::hex << pc << " should hit";
    }
    EXPECT_EQ(requests, 0) << "the whole line was filled by the first miss";
}

TEST_F(ICacheTest, MissOnLaterWordRequestsAlignedLine) {
    latency = 4;
    for (int w = 1; w <= 3; w++) {
        reset();
        uint32_t pc = A + 0x40 + 4 * w;
        uint32_t instr; int cycles;
        ASSERT_TRUE(fetch(pc, instr, cycles)) << "word " << w;
        EXPECT_EQ(instr, word_at(pc)) << "word " << w;
        EXPECT_EQ(requests, 1) << "word " << w;
        EXPECT_EQ(req_addr, A + 0x40) << "word " << w << ": the request must be for the line";
        requests = 0;
        for (uint32_t p = A + 0x40; p < A + 0x50; p += 4) {   // the whole line is in now
            ASSERT_TRUE(fetch(p, instr, cycles));
            EXPECT_EQ(instr, word_at(p)) << "word " << w << " pc 0x" << std::hex << p;
        }
        EXPECT_EQ(requests, 0) << "word " << w;
    }
}

TEST_F(ICacheTest, GapsBetweenBeatsKeepDataCorrect) {
    for (gap = 0; gap <= 5; gap++)
        for (latency = 1; latency <= 6; latency++) {
            reset();
            uint32_t instr; int cycles;
            for (uint32_t pc = A + 8; pc < A + 40; pc += 4) {    // starts mid-line, crosses lines
                ASSERT_TRUE(fetch(pc, instr, cycles)) << "gap " << gap << " latency " << latency;
                EXPECT_EQ(instr, word_at(pc)) << "gap " << gap << " latency " << latency
                                              << " pc 0x" << std::hex << pc;
            }
            EXPECT_EQ(requests, 3) << "gap " << gap << " latency " << latency;
        }
}

// while a line is filling, its early words are already stored, but it must not hit yet
TEST_F(ICacheTest, NoHitOnHalfFilledLine) {
    latency = 3; gap = 2;
    for (int w = 0; w <= 3; w++) {                      // fetch word w of the line during the fill
        reset();
        top->PC = A;
        for (int i = 0; i < 4 && !pending; i++) tick(); // the miss starts
        ASSERT_TRUE(pending);
        top->PC = A + 4 * w;
        while (pending) {
            int beats_before = beat;
            Sample s = tick();
            if (pending)                                // MemReady not yet seen
                EXPECT_TRUE(s.miss) << "word " << w << " hit after " << beats_before
                                    << " beats of the fill";
        }
        uint32_t instr; int cycles;
        ASSERT_TRUE(fetch(A + 4 * w, instr, cycles));
        EXPECT_EQ(instr, word_at(A + 4 * w)) << "word " << w;
        EXPECT_EQ(requests, 1) << "word " << w << ": same line, no second request";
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
// Sweep when the flush arrives relative to the miss, across the whole 4-beat fill, with a slow
// memory like the SDRAM (with and without gaps between the beats).
TEST_F(ICacheTest, FlushDuringFillDoesNotAbandonRequest) {
  latency = 8;
  for (gap = 0; gap <= 2; gap++)
    for (int d = 0; d <= fill_cycles() + 3; d++) {
        reset();
        top->PC = A;                                       // start a miss on A
        for (int i = 0; i < d; i++) tick();
        int cycles;
        ASSERT_TRUE(flush(cycles)) << "flush " << d << " cycles after the miss started, gap " << gap;
        ASSERT_FALSE(pending) << "flush finished with a fill still waiting (gap = " << gap << ", d = " << d << ")";

        // after the flush the cache must be empty, even if the fill completed during it
        requests = 0;
        uint32_t instr;
        ASSERT_TRUE(fetch(A, instr, cycles)) << "d = " << d;
        EXPECT_EQ(requests, 1) << "A must miss after fence.i (gap = " << gap << ", d = " << d << ")";
        EXPECT_EQ(instr, word_at(A)) << "gap = " << gap << ", d = " << d;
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