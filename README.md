<div align="center">

<h1>FinanceRoutines.jl</h1>
<p>Download and organize data for empirical finance research in Julia: CRSP, Compustat, Fama-French factors, the Treasury yield curve and the Federal Reserve's Financial Accounts.</p>

[![CI](https://github.com/LouLouLibs/FinanceRoutines.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/LouLouLibs/FinanceRoutines.jl/actions/workflows/CI.yml)
[![codecov](https://codecov.io/gh/LouLouLibs/FinanceRoutines.jl/graph/badge.svg?token=A6IYNO17NK)](https://codecov.io/gh/LouLouLibs/FinanceRoutines.jl)
[![Docs](https://img.shields.io/badge/docs-stable-blue.svg)](https://louloulibs.github.io/FinanceRoutines.jl/stable/)
[![Julia 1.10+](https://img.shields.io/badge/Julia-1.10+-9558B2?logo=julia&logoColor=white)](https://julialang.org)
[![Registry: loulouJL](https://img.shields.io/badge/registry-loulouJL-4063d8)](https://github.com/LouLouLibs/loulouJL)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<img src="docs/images/import_ff3.svg" alt="import_FF3() returns the monthly Fama-French factors as a DataFrame, from July 1926" width="70%" />

</div>

***

[**WRDS**](#crsp-and-compustat) · [**Fama-French**](#fama-french-factors) · [**Yield curve**](#treasury-yield-curve) · [**Z.1**](#financial-accounts-z1) · [**Analytics**](#analytics) · [**Install**](#installation) · [**Docs**](https://louloulibs.github.io/FinanceRoutines.jl/stable/)

***

| Source | Functions | Access |
|---|---|---|
| [CRSP](#crsp-and-compustat) stock files (CIZ and legacy SIZ), delisting returns | `import_MSF_v2`, `import_DSF_v2`, `build_MSF_v2!` | WRDS account |
| [Compustat](#crsp-and-compustat) annual fundamentals, CRSP-Compustat link | `import_Funda`, `build_Funda!`, `import_ccm_link`, `add_gvkey_to_msf` | WRDS account |
| [Fama-French](#fama-french-factors) 3 and 5 factors, momentum | `import_FF3`, `import_FF5`, `import_FF_momentum` | public |
| [Treasury yield curve](#treasury-yield-curve) (Gürkaynak, Sack and Wright) | `import_gsw_parameters`, `gsw_add_yields!`, `gsw_add_returns!` | public |
| [Financial Accounts](#financial-accounts-z1) of the United States (Z.1) | `z1_release`, `import_Z1`, `z1_search` | public |
| [Analytics](#analytics) | `calculate_rolling_betas`, `calculate_portfolio_returns`, `event_study`, `diagnose`, `bond_yield` | |

Every import returns a `DataFrame` with documented columns, dates as `Date`, `MonthlyDate`,
`QuarterlyDate` or an `Int` year, and `missing` for missing values. The public sources also read a
file you downloaded before (`path=` for Fama-French and the yield curve, the zip's path for Z.1), to
work offline or pin a vintage.

## Installation

`FinanceRoutines.jl` is in the [`loulouJL`](https://github.com/LouLouLibs/loulouJL) registry:

```julia
pkg> registry add https://github.com/LouLouLibs/loulouJL
pkg> add FinanceRoutines

# or the development version, without adding the registry
julia> using Pkg; Pkg.add(url="https://github.com/LouLouLibs/FinanceRoutines.jl", rev="main")
```

It needs Julia 1.10 or later.

## Usage

### CRSP and Compustat

The WRDS imports need a WRDS account; each connection sends a Duo push. Open one connection and reuse
it:

```julia
using FinanceRoutines, DataFrames, Dates

wrds_conn = open_wrds_pg()            # asks for your username and password

msf = import_MSF_v2(wrds_conn)        # monthly stock file, CIZ format, US common stocks
build_MSF_v2!(msf)                    # adds mthret_adj, the delisting-adjusted return
```

Delisting returns are handled explicitly. CRSP's CIZ format folds them into `mthret` for most
delisting months, but not all; `build_MSF_v2!` adds `mthret_adj` and `mthret_adj_src`, which says how
each value was produced (`:crsp`, `:delret`, `:imputed`, `:partial` or `:unavailable`). The
[SIZ to CIZ guide](https://louloulibs.github.io/FinanceRoutines.jl/stable/demo/crsp_siz_to_ciz)
compares them with the legacy files.

Compustat and the link between the two:

```julia
funda = import_Funda(wrds_conn)
build_Funda!(funda)                   # book equity; last row per gvkey and calendar year

link = import_ccm_link(wrds_conn)
msf = add_gvkey_to_msf(link, select(msf, :permno, :mthcaldt, :datem, :mthret_adj, :mthprevcap))
funda = add_permno_to_funda(link, funda)
```

Or without managing the connection: `msf = with_wrds_connection(import_MSF_v2)`.

### Fama-French factors

From Kenneth French's data library, in percent as published:

```julia
ff3 = import_FF3()                          # monthly; also frequency = :daily or :annual
ff5 = import_FF5()                          # adds profitability (rmw) and investment (cma)
mom = import_FF_momentum()
```

### Treasury yield curve

The Fed's zero-coupon curve (Gürkaynak, Sack and Wright, 2007), daily since 1961. Yields, prices
and returns for any maturity are computed from the curve's parameters:

```julia
gsw = import_gsw_parameters()
gsw_add_yields!(gsw, [1, 5, 10, 30])        # yield_1y, ..., in percent
gsw_add_returns!(gsw, 10; frequency = :daily)
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/gsw_yields_dark.svg">
  <img src="docs/images/gsw_yields_light.svg" alt="Zero-coupon Treasury yields at 1, 5, 10 and 30 years since 1961" width="85%">
</picture>

More in the [yield curve guide](https://louloulibs.github.io/FinanceRoutines.jl/stable/man/yield_curve_gsw):
the curve on one date, returns, drawdowns.

### Financial Accounts (Z.1)

The Fed's Financial Accounts of the United States (the flow of funds): sector balance sheets, flows
and holdings. Open a release once, find series, import them with their descriptions and units:

```julia
z1 = z1_release()                                   # current release; or z1_release(Date(2026, 9, 11))
z1_search(z1, "corporate equities"; prefix = "LM")
df = import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"]; format = :wide)
hh = import_Z1(z1, :household_balance_sheet)        # curated sets: z1_curated_sets()
```

Every release revises history: pin the release date, or keep the zip (`dir=`), to reproduce results.
More in the [Z.1 guide](https://louloulibs.github.io/FinanceRoutines.jl/stable/man/z1).

### Analytics

```julia
# rolling regressions: 60-month betas, intercept in the first column
β = calculate_rolling_betas([ones(n) mktrf], ret_rf; window = 60, min_data = 36)

# equal- or value-weighted portfolio returns (weights: last month's market cap)
vw = calculate_portfolio_returns(msf, :mthret_adj, :datem; weighting = :value, weight_col = :mthprevcap)

# missing values, duplicate keys and suspicious values in a CRSP-style panel
report = diagnose(msf)
```

`event_study` computes CARs and BHARs (it is experimental: check its results), and `bond_yield`
solves for the yield of a coupon bond. The
[documentation](https://louloulibs.github.io/FinanceRoutines.jl/stable/) has a guide for each.

## Coding agents

Three [Agent Skills](https://agentskills.io) teach coding agents how to use this package:

- [`skills/financeroutines`](skills/financeroutines/SKILL.md): WRDS, CRSP, Compustat, factors, portfolios, betas and event studies
- [`skills/financeroutines-yields`](skills/financeroutines-yields/SKILL.md): Treasury yield curves and bond yields
- [`skills/financeroutines-z1`](skills/financeroutines-z1/SKILL.md): the Federal Reserve's Z.1 Financial Accounts

Copy the folders to where your agent looks for skills, for example `~/.claude/skills/`.

## Other resources

Julia packages for the same data:

- [WRDSMerger.jl](https://github.com/junder873/WRDSMerger.jl): CRSP, Compustat and their links
- [WRDS.jl](https://github.com/elenev/WRDS.jl): wrappers for the WRDS Postgres database

Code I have used to process WRDS data:

- [WRDS demo on momentum](https://wrds-www.wharton.upenn.edu/documents/1442/wrds_momentum_demo.html) (Python)
- Tidy Finance [book](https://www.tidy-finance.org) and [repository](https://github.com/tidy-finance/website) (R)
- [frenchdata](https://nareal.github.io/frenchdata/articles/basic_usage.html) (R)
- Ian Gow's [Empirical Research in Accounting](https://iangow.github.io/far_book/) (R)
- [Open Source Asset Pricing](https://github.com/OpenSourceAP/CrossSection/tree/master) (Stata)

Missing a dataset? [Suggestions](https://github.com/LouLouLibs/FinanceRoutines.jl/issues) are welcome.

## Other packages

- [BazerData.jl](https://github.com/LouLouLibs/BazerData.jl): Stata-style tools for DataFrames (tabulate, xtile, winsorize, panels)
- [BazerUtils.jl](https://github.com/LouLouLibs/BazerUtils.jl): logging and other utilities
- [TigerFetch.jl](https://github.com/LouLouLibs/TigerFetch.jl): download shapefiles from the US Census

## License

[MIT](LICENSE)
