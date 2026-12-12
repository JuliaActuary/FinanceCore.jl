# FinanceCore.jl release notes

## v3.3.0

### `irr` skips zero amounts in its Newton iterations

A zero amount adds nothing to the pricing equation, but each Newton iteration still discounted it.
A schedule laid out on a fine grid is mostly zeros (annual payments in monthly slots: 31 of 361
amounts), and `irr` paid an `exp` for each of them on every iteration. Newton's kernel now skips
exact zeros. On 361 monthly slots with 31 payments, `irr(amounts, times)` takes 1.0 μs where it
took 5.2 μs, and with half the slots zero 2.9 μs where it took 5.2 μs. Streams without zeros take
the same time as before, within ±3%.

Results are unchanged: a zero term added nothing to either of Newton's sums, so they are the same
to the bit, and the IRRs compared (dense, sparse, ranges of times, `Cashflow` vectors) are the same
bits as v3.2.0's. Zero amounts that carry ForwardDiff partials still move the root, as before.

With LoopVectorization loaded, a `Vector{Float64}` of amounts with `Float64` times (or a range of
`Int` times) uses the vectorized kernel, which still discounts every slot: there the gain applies
to `Cashflow` vectors and other inputs only.

One stream solves differently: a zero amount far from the other payments, once Newton's rate turns
negative, discounted as `0 * Inf = NaN`, which stopped Newton and sent the stream to the fallback
search. Newton now solves it. `irr(Cashflow.([-100.0, 90.0, 0.0], [0.0, 1.0, 1.0e5]))` is
`Periodic(-0.10000000000000003, 1)`, where the fallback gave `Periodic(-0.10000000000000012, 1)`
(the exact rate is -0.1).

### `pv` converts a plain-number rate once on every collection

`pv(0.04, amounts, times)` converted the number to a `Rate` once when `amounts` was a vector, but
for a generator, a tuple or another iterator it converted it again for every cashflow (through
`discount(0.04, t)`, which builds `Rate(0.04)` and takes its `log1p`). The conversion now happens
once on every path. On 1000 amounts from a generator, `pv(0.04, amounts, times)` takes 2.5 μs where
it took 4.7 μs, the same as `pv(Rate(0.04), amounts, times)`; with a ForwardDiff dual rate it takes
2.6 μs where it took 6.3 μs. Ten amounts in a tuple take 28 ns where they took 46 ns.

Results are unchanged: `discount(0.04, t)` is defined as `discount(Rate(0.04), t)`, so every term
is the same bits. The method `present_value(::Real, ::AbstractVector, times)` is gone; the general
method now does its conversion, for vectors as before.

## v3.1.0

### Roots 3 is allowed, Roots 1 is not

FinanceCore now requires Roots 2 or 3 (`Roots = "2, 3"`, where it was `"1.0.12, 2"`).

- **Roots 3.** FinanceModels already allowed it, so FinanceCore held environments with both
  packages at Roots 2.3.0. There are no code changes: the only use is `Roots.find_zeros` in
  `irr`'s fallback search, and the test suite passes with Roots 3.0.16.
- **Roots 1 is dropped.** Roots 2.0 was released in 2022, and FinanceModels already requires
  Roots 2. An environment that pins Roots 1 stays on FinanceCore 3.0.2.

Code compiled ahead of time (WebAssembly through WasmCodegen.jl, `juliac --trim=safe`) needs
Roots 3 for the root searches in FinanceModels' bootstrap fit: Roots 2's solvers reach `display`
behind a run-time `verbose` keyword, which such a compiler rejects.

## v3.0.2

### `irr` returns the force it solved

`irr` solves for a force of interest and quotes it as an annual effective rate. It built that rate
from the nominal value `expm1(force)`, which recomputed the stored force as `log1p(expm1(force))`.
For a force below about -37 the nominal rate rounds to -1, so the stored force became `-Inf`:
`irr([-100.0, 60.0], [0.0, 0.01])` solves at `log(0.6) / 0.01 ≈ -51.08`, but discounting with the
returned rate gave `Inf`, and the present value of the two payments at their own IRR was `NaN`.

The returned rate now carries the solved force exactly, as `convert(Periodic(1), Continuous(force))`
does, so it reprices the cashflows to zero. `rate(irr(...))` is unchanged (it is still
`expm1(force)`). Discount factors from a returned rate can differ in the last bits, since the
stored force no longer passes through the nominal-rate round trip.

## v3.0.1

### Faster first `irr`

The first `irr` call in a session took 0.77 s on Julia 1.13, nearly all of it compiling the robust
fallback solver (`Roots.find_zeros` and the sorting and filtering around it), although Newton's
method converges for typical cashflows and the fallback never runs. The fallback is now called
through an inference barrier, so it compiles only when Newton fails, and FinanceCore precompiles
`irr`, `present_value`, `discount` and `accumulation` over common rate and cashflow types. The
first `irr` call takes 0.005 s and the first `present_value` 0.008 s (was 0.035 s). Loading
FinanceCore takes the same time, warm calls are unchanged, and results are identical.

## v3.0.0

### Valuation composes

In 2.x, `present_value` valued a collection by passing each element's index as a third positional
argument. FinanceModels read that argument as a valuation time, so `pv(r, [bond])` was not
`pv(r, bond)`, and `pv(r, [a, b])` was not `pv(r, [b, a])`. Now the third argument only gives the
payment times of plain amounts. Contracts carry their own timing, and `present_value` has no
valuation-time argument:

- `present_value(r, amounts, times)` pays each amount at the paired time. A `Cashflow` among the
  amounts is paid at its own time.
- `present_value(r, collection)` pays a number at its key (a vector's index, a `Dict`'s key) and
  values any other element, such as a `Cashflow`, a contract or a nested collection, on its own:
  `present_value(r, element)`. Tuples, `Dict`s and nested collections work.
- `present_value(r, cf::Cashflow)` discounts the amount from the cashflow's time, and
  `present_value(r, Composite(a, b))` is `present_value(r, a) + present_value(r, b)` (without
  FinanceModels, it used to throw a `MethodError`).

So present value is linear over self-timed contracts whose values share a reporting currency:
`pv(r, [c]) === pv(r, c)`, and `pv(r, [a, b]) ≈ pv(r, a) + pv(r, b) ≈ pv(r, [b, a])`. A numeric
vector is an indexed schedule: reordering it moves amounts to other times. Present values of
numeric vectors without times are bitwise unchanged.

`present_value(r, amounts, times)` no longer builds a vector of discounted amounts before summing,
so it does not allocate. Results can differ from 2.8 in the last bits.

Amounts and times pair by position, and different lengths now throw a `DimensionMismatch`,
whatever the collections: vectors (paired from each one's first index, so offset vectors pair too),
tuples, generators, or a single time, which pays a collection of one amount. No amounts are worth
zero whatever the times. 2.x zipped the two, dropping the extra entries: a single time paid only the
first amount. Each collection is also iterated once, so a single-pass iterator of amounts keeps its
first amount, which 2.8 lost to its emptiness check.

### Cashflows add only at equal times

`Cashflow + Cashflow` and `-` accepted times within `isapprox` tolerance, so addition was not
associative: with times `1`, `1 + 1e-8` and `1 + 2e-8`, `(a + b) + c` threw while `a + (b + c)`
was defined. The times must now be exactly equal (`==`). `isapprox` on Cashflows keeps its
tolerance.

The new, unexported `FinanceCore.aggregate(cashflows; key = identity)` combines cashflows by
time: one `Cashflow` per distinct `key(time)`, in ascending order, with the summed amount. It
preserves the total amount (≈) for any `key`, and present value (≈) when `key` leaves times
unchanged, as `identity` does. A `key` that moves times, such as rounding, generally changes
present value.

### Discount fallbacks are defined for constant rates only

`discount(rate, from, to)` and `accumulation(rate, from, to)` are defined for a `Rate` or a number.
The untyped fallback computed `discount(model, to - from)` for any model without its own interval
method, which is wrong unless the rate is constant, and is removed: such a call now throws a
`MethodError`.

`discount(rate, t)` and `accumulation(rate, t)` take a number as `Periodic(rate, 1)`, and no longer
pass any other argument to `Rate`. A model without its own method now gets a `MethodError` from
`discount` or `accumulation`, rather than from inside `Rate`.

### `irr` requires one timepoint per cashflow

`internal_rate_of_return(cashflows, timepoints)` (and `irr`) throws a `DimensionMismatch` unless
both have the same length. 2.x ignored extra timepoints, and failed an `@assert` on too few.

Cashflows and timepoints pair by position, as in `present_value`, so offset vectors pair too. 2.x
indexed the timepoints with the cashflows' indices in its Newton solver, which read out of bounds
when the two had different axes.

### Rate conversion

The three-argument `convert(to, r, from)` hook (which ignored `from`) is replaced by the single
method `convert(to::Frequency, r::Rate)`. Converted rates are identical to before.

`Rate(r::Rate, frequency)` is now the documented conversion, the same as `convert(frequency, r)`
and `frequency(r)`, and `Rate(r::Rate)` returns `r`. The frequency can be a number, as for a numeric
rate: `Rate(r, 2)` and `Rate(r, Inf)`. In 2.x, `Rate(r)` and `Rate(r, Periodic(n))` threw a
`MethodError`, and `Rate(r, Continuous())` nested `r` in a new rate.

A `Rate` now holds a real number: the type is `Rate{N <: Real, T <: Frequency}`, and the numeric
constructors take a `Real` value. In 2.x, `Rate("0.05", Continuous())` built a rate holding a
string; it now throws a `MethodError`.

### Printing

A `Rate` prints its nominal rate with `show`, so the number type survives: `Periodic(0.05f0, 2)`
prints as `Periodic(0.05f0, 2)`, where 2.x printed `Periodic(0.05, 2)`.

### Migration

| Before (2.x) | Now (3.0) |
|---|---|
| `pv(r, [a, b])` of contracts, with the index passed to each as a third argument | Unchanged call: each contract is valued on its own timing, `pv(r, [a, b]) ≈ pv(r, a) + pv(r, b)`. Results change only where they depended on a contract's position |
| `pv(r, cf, t)` with a `Cashflow` (`t` was ignored) | `pv(r, cf)`. To pay the amount at another time: `pv(r, amount(cf), t)` |
| `pv(r, amounts, times)` with more amounts than times, or the reverse (the extra entries were dropped), in any collection | Throws a `DimensionMismatch`. Pass one time per amount |
| `pv(r, amounts, t)` with several amounts and a single time `t` (only the first amount was paid) | Throws a `DimensionMismatch`. To pay them all at `t`: `pv(r, sum(amounts), t)` |
| Valuation as of time `t` (a third argument) | An explicit reduction. For a deterministic rate or curve, apply the interval discount to each cashflow at or after `t`: `sum(cf.amount * discount(r, t, cf.time) for cf in cfs if cf.time >= t; init = 0.0)`, with an `init` of the valuation's type. Do not use `accumulation(r, t) * pv(r, later_cfs)`: with `Continuous(1.0)`, a cashflow at 1000 and `t = 999`, it gives `Inf * 0.0 = NaN` |
| `Cashflow(1.0, 1.0) + Cashflow(1.0, 1.0 + 1e-10)` | Throws an `ArgumentError`. Make the times equal, or combine with `FinanceCore.aggregate(cfs; key = ...)`, knowing that a key that moves times generally changes present value |
| `discount(model, from, to)` or `accumulation(model, from, to)` for a model without its own interval method | Throws a `MethodError`. Define `FinanceCore.discount(m::MyModel, from, to)` (for example `discount(m, to) / discount(m, from)`) and `accumulation` likewise |
| `convert(to, r, from)` | `convert(to, r)` |
| `irr(cashflows, timepoints)` with extra timepoints (they were ignored) | Throws a `DimensionMismatch`. Pass one timepoint per cashflow |
| `Rate(r, Continuous())` with a `Rate` `r` (nested `r` in a new rate) | Converts `r`, like `convert(Continuous(), r)` |
| `Rate(x, f)` with a value `x` that is not a `Real` | Throws a `MethodError` |
