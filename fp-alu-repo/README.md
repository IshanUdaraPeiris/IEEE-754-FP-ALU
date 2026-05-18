# 🔢 32-Bit Floating Point Arithmetic Unit (FP ALU)

> A fully configurable IEEE 754-2008 compliant Single-Precision Floating Point Arithmetic Unit implemented in Verilog/SystemVerilog, targeting FPGA hardware (Altera DE2 board).

---

## 📌 Project Overview

This project implements a **32-bit Single-Precision Floating Point ALU** supporting all four fundamental arithmetic operations:

| Operation | Module | Latency |
|-----------|--------|---------|
| Addition  | `fp_adder` | 1 cycle (combinational + 1 register) |
| Subtraction | `fp_adder` (sign-flip) | 1 cycle |
| Multiplication | `fp_multiplier` | 3 cycles (FSM) |
| Division | `fp_divider` | ~26 cycles (iterative) |

The design follows the **IEEE 754-2008** standard for single-precision (32-bit) floating point arithmetic, handling:
- Normal and subnormal (denormal) numbers
- Signed zeros
- Infinity (±∞)
- Not-a-Number (NaN / qNaN)
- Overflow and underflow detection

---

## 📐 IEEE 754 Single-Precision Format

```
 31  30      23  22                    0
  ┌───┬────────┬────────────────────────┐
  │ S │  Exp   │       Fraction         │
  │ 1 │  8 b   │         23 b           │
  └───┴────────┴────────────────────────┘

  Value = (-1)^S × 2^(Exp-127) × 1.Fraction
```

| Field | Bits | Description |
|-------|------|-------------|
| Sign (S) | [31] | 0 = positive, 1 = negative |
| Exponent | [30:23] | Biased by 127 |
| Fraction | [22:0] | Implicit leading 1 for normal numbers |

---

## 🗂️ Repository Structure

```
fp-alu/
├── rtl/                        # Synthesizable RTL source files
│   ├── fp_adder.v              # FP Adder/Subtractor
│   ├── fp_multiplier.v         # FP Multiplier (FSM-based)
│   ├── fp_divider.v            # FP Divider (iterative, 24-cycle)
│   ├── fp_alu.v                # Top-level ALU dispatcher
│   ├── fp_alu_top.v            # FPGA top-level (DE2 board I/O)
│   └── HexDriver.v             # 7-Segment display driver
├── tb/                         # Testbench files
│   └── fp_alu_tb.v             # Self-checking testbench
├── sim/                        # Simulation outputs
│   └── fp_alu_tb.vcd           # Waveform dump (generated)
├── docs/                       # Documentation and diagrams
│   └── architecture.md         # Detailed architecture notes
└── README.md
```

---

## 🏗️ Architecture

```
                        ┌─────────────────────────────────┐
                        │           fp_alu_top             │
                        │  (FPGA I/O: SW, KEY, HEX, LEDR) │
                        └────────────────┬────────────────┘
                                         │
                        ┌────────────────▼────────────────┐
                        │             fp_alu               │
                        │  ┌─────────────────────────┐    │
                        │  │   Operation Dispatcher   │    │
                        │  │  ADD/SUB → fp_adder      │    │
                        │  │  MUL     → fp_multiplier │    │
                        │  │  DIV     → fp_divider    │    │
                        │  └─────────────────────────┘    │
                        └─────────────────────────────────┘
                               │           │          │
               ┌───────────────┘    ┌──────┘    ┌────┘
               ▼                    ▼           ▼
        ┌─────────────┐   ┌──────────────┐  ┌──────────────┐
        │  fp_adder   │   │fp_multiplier │  │  fp_divider  │
        │             │   │              │  │              │
        │ • Align exp │   │ • 24×24 mult │  │ • 24-bit     │
        │ • Add/sub   │   │ • Normalize  │  │   restoring  │
        │   mantissas │   │ • Pack result│  │   division   │
        │ • Normalize │   │              │  │ • Normalize  │
        └─────────────┘   └──────────────┘  └──────────────┘
```

---

## 🔧 Module Descriptions

### `fp_adder` — Addition / Subtraction

The adder implements the standard 5-step FP addition algorithm:

1. **Extract** sign, exponent, and mantissa from both operands
2. **Detect** special cases (NaN, Inf, Zero, Denormals)
3. **Align** mantissas by right-shifting the operand with smaller exponent
4. **Add or Subtract** aligned mantissas (subtraction uses two's complement)
5. **Normalize** the result: find the leading 1, shift, adjust exponent

Subtraction is performed by the **same adder** — the `fp_alu` dispatcher flips bit [31] of operand B before passing it to `fp_adder`.

```
Key signals:
  mant_a_full[26:0]  — extended mantissa with hidden bit + 2 guard bits
  exp_diff[7:0]      — exponent difference for alignment shift
  mant_sum[26:0]     — result mantissa before normalization
  shift_count[4:0]   — left-shift amount for normalization
```

---

### `fp_multiplier` — Multiplication (FSM)

Uses a 3-state FSM:

```
  IDLE ──start──► MULTIPLY ──► NORMALIZE ──► DONE_STATE
    ▲                                              │
    └──────────────(!start)────────────────────────┘
```

- **MULTIPLY**: Computes `mant_a × mant_b` (24×24 = 48-bit product), sums exponents as `exp_a + exp_b − 127`
- **NORMALIZE**: Shifts product so the hidden bit lands at bit 46, adjusts exponent; handles subnormals, overflow, underflow

---

### `fp_divider` — Division (Iterative, 24-Cycle)

Uses a 4-state FSM with a non-restoring **bit-serial division** algorithm:

```
  IDLE ──start──► COMPUTE (24 cycles) ──► NORMALIZE ──► DONE_STATE
```

- In **COMPUTE**, each cycle extracts one quotient bit by comparing the upper 24 bits of the extended dividend to the divisor
- After 24 cycles the quotient is a 24-bit normalized mantissa
- **NORMALIZE** packs the result and checks for overflow/underflow

---

### `fp_alu_top` — FPGA Top-Level (Altera DE2)

A 7-state UI state machine maps the DE2 board I/O:

| State | Description |
|-------|-------------|
| `IDLE` | Initialize |
| `LOAD_A` | Enter lower 16 bits of operand A via SW[15:0] + KEY[1] |
| `DISPLAY_A` | Show operand A on HEX displays, confirm with KEY[3] |
| `LOAD_B` | Enter operand B the same way |
| `DISPLAY_B` | Show operand B, press KEY[3] to compute |
| `COMPUTING` | Wait for `alu_done` |
| `SHOW_RESULT` | Display result; change SW[17:16] to switch operation live |

**Switch mapping:**

| Switch | Function |
|--------|----------|
| SW[17:16] = 00 | ADD |
| SW[17:16] = 01 | SUB |
| SW[17:16] = 10 | MUL |
| SW[17:16] = 11 | DIV |
| KEY[0] | Active-low reset |
| KEY[1] | Load lower 16 bits |
| KEY[2] | Load upper 16 bits + advance state |
| KEY[3] | Confirm / compute |

---

## ⚠️ Special Case Handling

| Condition | Result |
|-----------|--------|
| NaN input | `0x7FC00000` (quiet NaN) |
| ∞ + ∞ (same sign) | ±∞ |
| ∞ + ∞ (opposite sign) | NaN |
| ∞ × 0 | NaN |
| 0 / 0 | NaN |
| x / 0 | ±∞ (overflow flag) |
| Overflow | ±∞ (overflow flag set) |
| Underflow | ±0 (underflow flag set) |
| Denormal input | Handled with implicit 0 in bit 24 |

---

## 🧪 Testbench

The testbench (`fp_alu_tb.v`) runs 6 arithmetic tests with IEEE 754 encoded operands and prints results in both hex and real-valued format:

```
Test 1: 2.34 + 4.17
  Operand A: 0x4015C28F (2.340000)
  Operand B: 0x408570A4 (4.170000)
  Result:    0x40D051EC (6.510000)
  Expected:  ~6.51

Test 2: 2.34 + (-4.17)
  Result:    0xBFEA3D71 (-1.830000)
  Expected:  ~-1.83

Test 3: 2.34 - 4.17      → ~-1.83
Test 4: 4.17 - 2.34      → ~1.83
Test 5: 2.34 × 4.17      → ~9.7578
Test 6: 2.34 / 4.17      → ~0.5612
```

### Running the Simulation

With **ModelSim / QuestaSim**:
```bash
vlog rtl/*.v tb/fp_alu_tb.v
vsim -c fp_alu_tb -do "run -all; quit"
```

With **Icarus Verilog**:
```bash
iverilog -o sim/fp_alu_sim rtl/*.v tb/fp_alu_tb.v
vvp sim/fp_alu_sim
gtkwave sim/fp_alu_tb.vcd
```

---

## 🎯 Key Design Decisions

- **Subtraction via sign-flip**: Rather than a separate subtractor, `fp_alu` inverts bit [31] of operand B and routes it through `fp_adder`. Clean and area-efficient.
- **Guard bits in adder**: Two guard bits (GRS) appended to the mantissa improve rounding accuracy during normalization.
- **Pre-alignment in divider**: The dividend is pre-shifted left by 1 when `mant_a < mant_b`, guaranteeing the quotient starts normalized — reducing the post-division normalization to at most a 1-bit adjustment.
- **Combinational wires in multiplier**: Exponent addition and mantissa multiplication are computed as combinational wires (`exp_sum_w`, `mant_product_w`) and latched in the MULTIPLY state, keeping the FSM clean.
- **Debounced operation switching**: The `fp_alu_top` includes a 10-cycle debounce counter when the user changes the operation switch in SHOW_RESULT state, preventing spurious re-computations.

---

## 📋 Compliance Notes

This implementation targets **IEEE 754-2008** for Single Precision (binary32):

- ✅ Normal numbers
- ✅ Subnormal (denormal) numbers
- ✅ Signed zero (±0)
- ✅ Signed infinity (±∞)
- ✅ Quiet NaN (qNaN) propagation
- ✅ Overflow → ±∞
- ✅ Underflow → ±0
- ⚠️ Rounding mode: truncation (round-toward-zero); IEEE default round-to-nearest-even not implemented
- ⚠️ Signaling NaN (sNaN) not distinguished from qNaN

---

## 🛠️ Tools & Target Hardware

| Item | Details |
|------|---------|
| Language | Verilog / SystemVerilog |
| Target FPGA | Altera Cyclone II (DE2 board) |
| Synthesis tool | Quartus Prime |
| Simulation | ModelSim / Icarus Verilog |
| Standard | IEEE 754-2008 (Single Precision) |
| Clock | 50 MHz (CLOCK_50) |

---

## 📄 License

MIT License — feel free to use, modify, and distribute with attribution.
