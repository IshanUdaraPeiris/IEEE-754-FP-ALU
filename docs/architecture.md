# Architecture Notes — FP ALU

## Datapath Overview

### Floating Point Representation

IEEE 754 Single Precision (binary32):

```
Bit 31:    Sign (S)
Bits 30-23: Exponent, biased by 127
Bits 22-0:  Fraction (mantissa without hidden bit)

Value = (-1)^S × 2^(E-127) × 1.F   [normal]
Value = (-1)^S × 2^(-126)  × 0.F   [subnormal, E=0]
```

Special encodings:
- E=0,   F=0   → ±Zero
- E=0,   F≠0   → Subnormal
- E=255, F=0   → ±Infinity
- E=255, F≠0   → NaN (quiet NaN if F[22]=1)

---

## fp_adder Internal Datapath

```
operand_a[31:0]          operand_b[31:0]
      │                        │
  ┌───┴────┐              ┌────┴───┐
  │Extract │              │Extract │
  │S/E/M   │              │S/E/M   │
  └───┬────┘              └────┬───┘
      │                        │
      ▼                        ▼
  Special case detection (NaN/Inf/Zero)
      │
      ▼
  Compare exponents → exp_diff
      │
      ▼
  Shift smaller mantissa right by exp_diff
  (mant_*_full are 27 bits: [hidden][23-bit frac][2 guard bits])
      │
      ▼
  Add or subtract mantissas (27-bit adder)
      │
      ▼
  If result negative → two's complement + flip sign
      │
      ▼
  Normalize: scan for leading 1, shift left by shift_count
  Adjust exponent: exp_result -= shift_count
      │
      ▼
  Check overflow (exp >= 255) / underflow (shift > exp)
      │
      ▼
  Pack: {sign_result, exp_result[7:0], mant_sum[24:2]}
```

### Guard Bits

Two guard bits are appended at bits [1:0] of the extended mantissa. This preserves precision during the right-shift alignment step. The final result is extracted from bits [24:2], effectively implementing round-toward-zero.

---

## fp_multiplier Internal Datapath

```
IDLE state (combinational wires evaluated every cycle):
  exp_sum_w  = exp_a + exp_b - 127           (signed 10-bit)
  mant_product_w = mant_a × mant_b           (24×24 = 48-bit)
  sign_w     = sign_a XOR sign_b

MULTIPLY state (latch the wires):
  exp_result   ← exp_sum_w
  mant_product ← mant_product_w
  sign_result  ← sign_w

NORMALIZE state:
  If mant_product[47]:                       (1x.xxxxx format)
    mant_temp = mant_product >> 1
    adjusted_exp = exp_result + 1
  Else:                                      (01.xxxxx format)
    mant_temp = mant_product
    adjusted_exp = exp_result
  
  Scan for leading 1 starting at mant_temp[45]
  Shift left, decrement exponent
  
  Pack: {sign_result, adjusted_exp[7:0], mant_temp[45:23]}
```

---

## fp_divider Internal Datapath

The divider uses a standard **non-restoring bit-serial** approach:

```
Pre-normalization (IDLE):
  if mant_a < mant_b:
    dividend_ext = {mant_a, 24'b0} << 1
    exp_result   = exp_a - exp_b + 127 - 1
  else:
    dividend_ext = {mant_a, 24'b0}
    exp_result   = exp_a - exp_b + 127

COMPUTE (24 iterations, one per clock):
  for bit = 23 downto 0:
    if dividend_ext[47:24] >= divisor:
      dividend_ext = {(dividend_ext[47:24] - divisor), dividend_ext[23:0]} << 1
      quotient[23-bit] = 1
    else:
      dividend_ext = dividend_ext << 1
      quotient[23-bit] = 0

NORMALIZE:
  quotient[23] = 1  → normal result
  quotient[23] = 0  → shift left 1, exp - 1 (rare with pre-normalization)
```

Division latency: **26 clock cycles** (1 IDLE + 24 COMPUTE + 1 NORMALIZE).

---

## fp_alu Dispatch Logic

```verilog
// SUB is ADD with sign-flipped B
wire [31:0] b_for_add = (op_lat == OP_SUB) ? {~b_lat[31], b_lat[30:0]} : b_lat;

// One-hot fire signals (only active for one cycle — start_pulse)
wire fire_add = launch & do_add;
wire fire_mul = launch & do_mul;
wire fire_div = launch & do_div;
```

The `launch` register is set for exactly one cycle after a valid `start_pulse`, ensuring each submodule receives a single-cycle start stimulus rather than a level-sensitive signal that could re-trigger.

---

## Known Limitations & Future Work

| Limitation | Impact | Potential Fix |
|-----------|--------|---------------|
| Round-toward-zero only | Results may be 1 ULP off from IEEE default | Add GRS bits + round-to-nearest-even logic |
| sNaN not distinguished | sNaN treated as qNaN | Check F[22] bit |
| No FMA (Fused Multiply-Add) | Separate mul+add has 2× rounding error | Implement fused path |
| Division is iterative (26 cycles) | Low throughput for repeated divisions | SRT radix-4 or Newton-Raphson |
| No pipeline | One operation at a time | Add pipeline registers between stages |
