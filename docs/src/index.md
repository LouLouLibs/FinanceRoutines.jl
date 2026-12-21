# FinanceRoutines.jl

`FinanceRoutines.jl` is a Julia package that downloads and organizes data used in empirical finance
research. Each import returns a `DataFrame` with documented columns, units and dates (`Date`,
`MonthlyDate` or `QuarterlyDate`), and `missing` for missing values.

## Data

| Data | Provider | Access | Guide |
|:---|:---|:---|:---|
| CRSP monthly and daily stock files, CIZ and legacy SIZ formats | CRSP, through WRDS | subscription | [CRSP and Compustat](man/wrds_guide.md) |
| Compustat annual fundamentals, CRSP-Compustat link | S&P Global, through WRDS | subscription | [CRSP and Compustat](man/wrds_guide.md) |
| Fama-French three and five factors, momentum | Kenneth French's Data Library | public | [Fama-French factors](man/fama_french.md) |
| Zero-coupon Treasury yield curve (Gürkaynak, Sack and Wright, 2007) | Federal Reserve Board | public | [Treasury yield curve](man/yield_curve_gsw.md) |
| Financial Accounts of the United States (Z.1) | Federal Reserve Board | public | [Financial Accounts](man/z1.md) |

## Tools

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
msf = with_wrds_connection(import_MSF_v2)  # CRSP monthly stocks (WRDS account)
```

## Install

The package is in the [`loulouJL`](https://github.com/LouLouLibs/loulouJL) registry and needs Julia
1.10 or later:

```
pkg> registry add https://github.com/LouLouLibs/loulouJL
pkg> add FinanceRoutines
```

See [Getting started](man/getting_started.md) for WRDS credentials and the conventions used
throughout.

## Citation

Cite the original data sources; the references are in
[Getting started](man/getting_started.md#Citing-the-data) and at the end of each guide. Report bugs on
[GitHub](https://github.com/LouLouLibs/FinanceRoutines.jl/issues).
