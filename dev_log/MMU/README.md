# MMU

The MMU translates every virtual address the CPU uses (instruction fetches, loads and stores) into a physical address before it reaches memory, and checks that each access is allowed.

Each program has its own virtual address space, and those addresses may very well overlap with other programs' address spaces. Linux keeps the mapping for each program in page tables in memory, and the MMU uses them to translate and protect every access. So, to boot Linux, the CPU needs an MMU.

## Structure

![MMU top-level structure](images/mmu_top_structure.jpeg)

The VPN (virtual page number) in a virtual address is used to navigate the page table, whereas the PPN (physical page number) is the value actually stored in the page table entry (PTE). The PPN replaces the VPN in the physical address; the page offset is copied unchanged.

## Debugging: megapage tests failing in `mmu_top_tb`

### Symptom

Two of the 18 tests failed with the same wrong value:

```
[ RUN      ] MmuTopTest.MegapageLoad
../mmu_top_tb.cpp:222: Failure
Expected equality of these values:
  r.pa
    Which is: 2151701180
  0x080005ABCULL
    Which is: 2147506876
[  FAILED  ] MmuTopTest.MegapageLoad (0 ms)
```

```
[ RUN      ] MmuTopTest.DataMissWalkedBeforeFetchMiss
../mmu_top_tb.cpp:367: Failure
Expected equality of these values:
  top->mem_pa_o
    Which is: 2151701180
  0x080005ABCULL
    Which is: 2147506876
[  FAILED  ] MmuTopTest.DataMissWalkedBeforeFetchMiss (0 ms)
```

- got (hardware): 2151701180 = `0x8040_5ABC`
- expected (testbench): `0x8000_5ABC`
- the two differ only in **bit 22**

All 4 KiB-page tests passed.

### Narrowing it down

Both failing tests load from the same virtual address and fail with the same value, while the other checks in `DataMissWalkedBeforeFetchMiss` (D-before-I walk order, 4 KiB fetch translation) passed. So the shared ingredient, the megapage translation, was the place to look.

**1. The test.** It translates virtual address `0x0080_5ABC`, which is in a 4 MiB megapage:

```cpp
TEST_F(MmuTopTest, MegapageLoad) {
    Acc r = data_access(0x00805ABC, false);
    ASSERT_TRUE(r.done);
    EXPECT_FALSE(r.fault);
    EXPECT_EQ(r.pa, 0x080005ABCULL);       // wrong expected value
    EXPECT_EQ(read_log.size(), 1u);
}
```

**2. The PTE it reads.** VPN[1] = VA[31:22] = `0x002`, so the walker reads root-table entry 2 at `0x8000_0000 + 2 × 4 = 0x8000_0008`. In `SetUp()`:

```cpp
mem[0x080000008ULL] = 0x2010004B;   // 0x2010004B is the PTE
```

Its low bits `0x4B` set V, R, X, A, so it is a leaf at level 1, i.e. a megapage.

**3. The PPN.** Since this is a megapage, I looked at `pte_decode.sv` and the spec again:

```systemverilog
assign ppn_o = pte_i[31:10];    // ppn_o [21:0]
```

![physical address](images/spec_physical_addr_structure.png)

PTE bits [31:20] (PPN[1]) map to bits [33:22] of the physical address. Taking PTE bits [31:20]: `0010_0000_0001` = `0x201`. Its last bit is **1**, and it becomes PA bit 22.

**4. Expected PA by hand.** For a megapage, PA = {PPN[1], VA[21:0]} = {`0x201`, `0x05ABC`} = `0x8040_5ABC`, which is exactly what the hardware produced.

### Root cause

The hardware was correct; there was a mistake in the testbench. The expected value was worked out as if PPN[1] were `0x200`, but `0x80400 >> 10 = 0x201`.

### Fix

Expected PA changed to `0x080405ABCULL` in both tests:

```cpp
EXPECT_EQ(r.pa, 0x080405ABCULL);            // MegapageLoad
EXPECT_EQ(top->mem_pa_o, 0x080405ABCULL);   // DataMissWalkedBeforeFetchMiss
```

All 18 tests pass.
![mmu_top_tb: 18/18 tests passing](stage2_TLB+translate/images/mmu_top_verify_pass.png)
