---
name: financeroutines-yields
description: Use FinanceRoutines.jl for US Treasury yield curves and bond math in Julia - download the Gurkaynak-Sack-Wright (GSW) curve parameters from the Federal Reserve, compute zero-coupon yields, prices, forward rates, bond returns and excess returns, and solve for the yield to maturity of a coupon bond like Excel's YIELD. Use when Julia code calls import_gsw_parameters, gsw_* functions or bond_yield, or when a Julia task needs Treasury zero-coupon yields or bond returns.
license: MIT
compatibility: Julia 1.10 or later; FinanceRoutines 0.6.2 or later. Needs internet access to download the curve, but no account.
---

# FinanceRoutines.jl: yield curves and bonds

For CRSP, Compustat and factors, see the `financeroutines` skill.

The package is in the LouLouLibs registry, not in General:

```julia
using Pkg
pkg"registry add https://github.com/LouLouLibs/loulouJL.git"
Pkg.add("FinanceRoutines")
```

## Whole history

```julia
using FinanceRoutines, DataFrames, Dates

df = import_gsw_parameters(date_range=(Date(1990), Date(2020, 12, 31)))
FinanceRoutines.add_yields!(df, [1, 2, 5, 10])       # yield_1y, yield_2y, ...
FinanceRoutines.add_prices!(df, 10)                  # price_10y
FinanceRoutines.add_returns!(df, 10)                 # ret_10y_daily
FinanceRoutines.add_excess_returns!(df, 10)          # excess_ret_10y_daily
```

The `add_*!` functions change `df` and are not exported, so write `FinanceRoutines.` in front. The download has one row per day, with columns `date`, `BETA0` to `BETA3`, `TAU1` and `TAU2`. Save it rather than downloading it in every run.

## One date

```julia
p = GSWParameters(df[end, :])
gsw_yield(10, p)                                     # 10-year zero-coupon yield
gsw_price(10, p)                                     # price of a zero, face value 1
gsw_forward_rate(2, 3, p)                            # from year 2 to year 3
gsw_yield_curve([0.25, 1, 5, 10, 30], p)
```

`GSWParameters` returns `missing` when a row has no curve, so check `ismissing(p)` in a loop. The `add_*!` functions do this by themselves.

## Coupon bonds

```julia
FinanceRoutines.bond_yield(950, 1000, 0.05, 3.5, 2)  # price, face value, coupon rate, years, coupons a year
FinanceRoutines.bond_yield_excel(Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 100; frequency=2, basis=0)
```

`bond_yield_excel` takes the same arguments as Excel's `YIELD`, per 100 of face value. Prices are clean, without accrued interest.

## Common mistakes

**Units differ.**

| Function | Unit |
|---|---|
| `gsw_yield`, `gsw_forward_rate`, `yield_*` columns | percent (`4.5`) |
| `gsw_return`, `gsw_excess_return`, `ret_*` and `excess_ret_*` columns | decimal (`0.045`) |
| `bond_yield`, `bond_yield_excel`, and their coupon rates | decimal (`0.045`) |

**Face value differs.** It is 1 in `gsw_price` and 100 in `add_prices!`. Set `face_value` to be sure.

**Compounding.** GSW yields are continuously compounded zero-coupon yields: the price is `exp(-y / 100 * maturity)`. They are not par yields or the constant-maturity yields on FRED. `bond_yield` is compounded `frequency` times a year.

**Returns are log returns by default.** Use `return_type=:arithmetic` before averaging across assets or combining them with CRSP returns. The column name is the same for both types.

**Monthly returns on daily rows overlap.** With `frequency=:monthly` on daily data, each row holds the return over the past month. For one return a month, first keep the last day of each month that has a curve:

```julia
dropmissing!(df, [:BETA0, :BETA1, :BETA2, :TAU1])
sort!(df, :date)
monthly = combine(groupby(transform(df, :date => ByRow(yearmonth) => :ym), :ym), last)
FinanceRoutines.add_returns!(monthly, 10, frequency=:monthly, return_type=:arithmetic)   # ret_10y_monthly
```

**`BETA3` and `TAU2` are missing in the early years.** This is intended: the curve then has three factors, and all functions handle it. Do not drop those rows.

**Short and long maturities.** The fit is less reliable below about one year, and the default risk-free rate for excess returns is the 3-month GSW yield. Consider subtracting a bill rate from `gsw_return` instead. Early curves are extrapolated at long maturities, because the Treasury had not issued bonds that long.

## Documentation

Docstrings: `?gsw_return` in the REPL, or `julia --project -e 'using FinanceRoutines; display(@doc gsw_return)'`.
Guide: <https://louloulibs.github.io/FinanceRoutines.jl/>; its source is `docs/src/man/yield_curve_gsw.md` in the installed package, `pkgdir(FinanceRoutines)`.
