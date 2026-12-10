// Testbench for fpga/programs/uart_loader.s (run by tests/boot/run_uart_loader_tb.sh).
// Plays the PC: bit-bangs records into uart_rx, decodes the answers on uart_tx, and checks
//   banner 'L', ping, a record with a bad crc (expects 'N'), a baud change,
//   a data block in several records, the dtb, the test program, then 'G'.
// Passes when the test program (tests/boot/loader_target.S) sets a0 = 0x600D.
// Usage: Vtop <target.bin> <board.dtb> [fast divisor, default 2] [data bytes, default 3001]
#include "Vtop.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

static Vtop* top;
static uint64_t cycle = 0;

// ---- host side of the uart ----
static int div_ = 7;                    // DLL; one bit = 16 x div cycles
static std::deque<uint8_t> txq;         // bytes to send to the board
static std::deque<uint8_t> rxq;         // bytes the board sent
static int tx_bit = -1, tx_cnt = 0; static uint8_t tx_byte = 0;
static int rx_bit = -1, rx_cnt = 0; static uint8_t rx_byte = 0; static int last_tx = 1;

static void host_tick() {
    int bitlen = 16 * div_;
    // transmit: start bit, 8 data bits LSB first, stop bit, back to back
    if (tx_bit < 0 && !txq.empty()) { tx_byte = txq.front(); txq.pop_front(); tx_bit = 0; tx_cnt = 0; }
    if (tx_bit >= 0) {
        top->uart0_rx = tx_bit == 0 ? 0 : tx_bit <= 8 ? (tx_byte >> (tx_bit - 1)) & 1 : 1;
        if (++tx_cnt == bitlen) { tx_cnt = 0; if (++tx_bit == 10) tx_bit = -1; }
    } else top->uart0_rx = 1;
    // receive: falling edge starts a frame, sample in the middle of each bit
    int t = top->uart0_tx;
    if (rx_bit < 0) {
        if (last_tx && !t) { rx_bit = 0; rx_cnt = bitlen / 2; rx_byte = 0; }
    } else if (--rx_cnt == 0) {
        rx_cnt = bitlen;
        if (rx_bit >= 1 && rx_bit <= 8) rx_byte |= t << (rx_bit - 1);
        if (++rx_bit == 10) { rxq.push_back(rx_byte); rx_bit = -1; }
    }
    last_tx = t;
}

static void tick() {
    top->clk = 1; top->eval();
    top->clk = 0; top->eval();
    host_tick();
    cycle++;
}

static void fail(const char* what) {
    std::printf("FAIL: %s (cycle %llu, a0 = 0x%08X)\n", what, (unsigned long long)cycle, top->a0);
    std::exit(1);
}

// waits for 'K' or 'N' (other bytes ignored)
static char answer(uint64_t limit) {
    for (uint64_t end = cycle + limit; cycle < end; ) {
        tick();
        while (!rxq.empty()) {
            uint8_t c = rxq.front(); rxq.pop_front();
            if (c == 'K' || c == 'N') return c;
        }
    }
    return 0;
}

static uint32_t crc32(const std::vector<uint8_t>& d) {
    uint32_t c = 0xFFFFFFFF;
    for (uint8_t b : d) { c ^= b; for (int i = 0; i < 8; i++) c = (c >> 1) ^ (0xEDB88320 & -(c & 1)); }
    return ~c;
}
static void put32(std::vector<uint8_t>& v, uint32_t x) { for (int i = 0; i < 4; i++) v.push_back(x >> (8 * i)); }

static char record(char cmd, uint32_t addr, const std::vector<uint8_t>& data, bool bad_crc = false) {
    std::vector<uint8_t> p{(uint8_t)cmd};
    put32(p, addr); put32(p, data.size());
    p.insert(p.end(), data.begin(), data.end());
    put32(p, crc32(p) ^ (bad_crc ? 1 : 0));
    txq.insert(txq.end(), p.begin(), p.end());
    return answer((uint64_t)p.size() * 160 * div_ + 200000);
}

static void load(const char* name, uint32_t addr, const std::vector<uint8_t>& d, size_t chunk) {
    uint64_t c0 = cycle;
    for (size_t off = 0; off < d.size(); off += chunk) {
        std::vector<uint8_t> part(d.begin() + off, d.begin() + std::min(d.size(), off + chunk));
        if (record('L', addr + off, part) != 'K') fail(name);
    }
    double s = (cycle - c0) / 12.5e6;
    std::printf("  %-7s %6zu B at 0x%08X: %8llu cycles, %.0f B/s at 12.5 MHz\n", name, d.size(), addr,
                (unsigned long long)(cycle - c0), d.size() / s);
}

static std::vector<uint8_t> readfile(const char* f) {
    std::ifstream in(f, std::ios::binary);
    if (!in) { std::printf("can't read %s\n", f); std::exit(2); }
    return {std::istreambuf_iterator<char>(in), {}};
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 3) { std::printf("usage: %s target.bin board.dtb [divisor] [bytes]\n", argv[0]); return 2; }
    auto target = readfile(argv[1]), dtb = readfile(argv[2]);
    int fast = argc > 3 ? std::atoi(argv[3]) : 2;
    size_t n = argc > 4 ? std::atoi(argv[4]) : 3001;

    top = new Vtop;
    top->uart0_rx = 1; top->uart1_rx = 1; top->trigger = 0;
    top->rst = 1; tick(); tick(); top->rst = 0;

    // 1. banner and ping at 111600 baud
    while (rxq.empty() && cycle < 50000) tick();
    if (rxq.empty() || rxq.front() != 'L') fail("no 'L' banner");
    rxq.clear();
    txq.push_back('P');
    if (answer(20000) != 'K') fail("ping");
    std::printf("  banner and ping ok\n");

    // 2. bad crc -> 'N', and nothing written
    if (record('L', 0x100, {1, 2, 3, 4, 5, 6, 7, 8}, true) != 'N') fail("bad crc not refused");
    std::printf("  bad crc refused\n");

    // 3. faster baud: the 'K' comes at the old rate
    if (record('B', fast, {}) != 'K') fail("baud change");
    for (int i = 0; i < 2000; i++) tick();    // the loader switches after the 'K's stop bit
    div_ = fast;
    txq.push_back('P');
    if (answer(20000) != 'K') fail("ping after baud change");
    std::printf("  divisor %d: %d baud\n", fast, 12500000 / (16 * fast));

    // 4. data block (odd length, several records), its length and sum, the dtb and the program
    std::vector<uint8_t> data(n);
    uint32_t sum = 0, x = 12345;
    for (auto& b : data) { x = x * 1103515245 + 12345; b = x >> 16; sum += b; }
    std::vector<uint8_t> params; put32(params, n); put32(params, sum);
    load("data", 0x80000000, data, 1024);
    load("params", 0x80300000, params, 1024);
    load("dtb", 0x83F00000, dtb, 4096);
    load("target", 0x80400000, target, 4096);

    // 5. go
    if (record('G', 0x80400000, {}) != 'K') fail("go");
    for (uint64_t end = cycle + 2000000; cycle < end && top->a0 != 0x600D && (top->a0 >> 4) != 0xBAD; ) tick();
    if (top->a0 != 0x600D) fail("test program didn't reach a0 = 0x600D");
    std::printf("PASS: a0 = 0x600D after %llu cycles\n", (unsigned long long)cycle);
    top->final();
    delete top;
    return 0;
}
