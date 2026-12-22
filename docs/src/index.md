# FinanceRoutines.jl

`FinanceRoutines.jl` provides Julia functions for importing financial data and computing returns,
factor exposures and bond yields. Each import returns a `DataFrame` with documented columns and
units, dates as `Date`, `MonthlyDate`, `QuarterlyDate` or an `Int` year, and `missing` for missing
values. The data guides describe the available series, date conventions, units and access
requirements.

## Data

| Data | Provider | Access | Guide |
|:---|:---|:---|:---|
| Fama–French three and five factors, momentum | Kenneth French's Data Library | public | [Fama-French factors](man/fama_french.md) |
| Zero-coupon Treasury yield curve (Gürkaynak, Sack and Wright, 2007) | Federal Reserve Board | public | [Treasury yield curve](man/yield_curve_gsw.md) |
| Financial Accounts of the United States (Z.1) | Federal Reserve Board | public | [Financial Accounts](man/z1.md) |
| CRSP monthly and daily stock files, CIZ and legacy SIZ formats | CRSP, through WRDS | subscription | [CRSP and Compustat](man/wrds_guide.md) |
| Compustat annual fundamentals, CRSP–Compustat link | S&P Global, through WRDS | subscription | [CRSP and Compustat](man/wrds_guide.md) |

## Analytics

- [Rolling betas](demo/beta.md): rolling-window regressions
- [Portfolio returns](man/portfolios.md): equal- and value-weighted, by group
- [Event studies](man/event_study.md): cumulative and buy-and-hold abnormal returns (experimental)
- [Data diagnostics](man/diagnostics.md): missing values, duplicate keys, implausible values
- [Bond yields](man/bond_pricing.md): yield to maturity of a coupon bond, including Excel's `YIELD`

## Example

```julia
using FinanceRoutines

ff = import_FF3()                          # Fama-French factors, monthly
gsw = import_gsw_parameters()              # Treasury curve parameters, daily
gsw_add_yields!(gsw, [1, 10])              # adds yield_1y and yield_10y
z1 = import_Z1(:household_balance_sheet)   # Financial Accounts, quarterly
```

## Install

The package is in the [`loulouJL`](https://github.com/LouLouLibs/loulouJL) registry and needs Julia
1.10 or later:

```
pkg> registry add https://github.com/LouLouLibs/loulouJL
pkg> add FinanceRoutines
```

See [Getting started](man/getting_started.md) for WRDS authentication, data conventions and
citation guidance.

Report bugs on [GitHub](https://github.com/LouLouLibs/FinanceRoutines.jl/issues).
