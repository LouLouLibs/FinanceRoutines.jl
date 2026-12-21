# FinanceRoutines

| **Documentation**                                                               | **Build Status**                                                                                | **Code Coverage**                                                                                |
|:-------------------------------------------------------------------------------:|:-----------------------------------------------------------------------------------------------:|:------------------------------------------------------------------------------------------------:|
| [![][docs-stable-img]][docs-stable-url] [![][docs-latest-img]][docs-latest-url] | [![CI Testing](https://github.com/louloulibs/FinanceRoutines.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/louloulibs/FinanceRoutines.jl/actions/workflows/CI.yml?query=branch%3Amain) | [![codecov](https://codecov.io/gh/louloulibs/FinanceRoutines.jl/graph/badge.svg?token=A6IYNO17NK)](https://codecov.io/gh/louloulibs/FinanceRoutines.jl)


`FinanceRoutines.jl` is a package that contains useful functions to download and process academic financial data.

The package provides functions to:

  - Import CRSP and Compustat from the WRDS Postgres server
  - Import Fama-French 3-factor, 5-factor, and momentum series from Ken French's website
  - Import GSW yield curves from the [Federal Reserve](https://www.federalreserve.gov/pubs/feds/2006/200628/200628abs.html) and compute bond returns
  - Import the Federal Reserve's [Z.1 Financial Accounts](https://www.federalreserve.gov/releases/z1/) (flow of funds): sector balance sheets, flows and holdings, by release
  - Estimate rolling betas for stocks
  - Calculate equal-weighted and value-weighted portfolio returns
  - Run event studies (CARs, BHARs) with standard abnormal return models
  - Run data quality diagnostics on financial DataFrames

## Installation

`FinanceRoutines.jl` is a registered package. 
You can install from the my julia registry [`loulouJL`](https://github.com/LouLouLibs/loulouJL) via the julia package manager:
```julia
> using Pkg, LocalRegistry
> pkg"registry add https://github.com/LouLouLibs/loulouJL.git"
> Pkg.add("FinanceRoutines")
```

If you don't want to add a new registry, you can install it directly from github:
```julia
> import Pkg; Pkg.add("https://github.com/louloulibs/FinanceRoutines.jl#main")
```


## Examples

### Import data from WRDS

First import the monthly stock file and the compustat funda file
```julia
using FinanceRoutines
using DataFrames, Dates

# Set up a wrds connection (requires your WRDS credentials)
wrds_conn = FinanceRoutines.open_wrds_pg()
```

Then we can import the monthly stock file. 
The new version of `FinanceRoutines.jl` supports pulling from the new `CIZ` file format.
```julia
df_msf_v2 = import_MSF_v2(wrds_conn) # CHECK YOUR TWO STEP AUTHENTICATOR
# 3871129×18 DataFrame
#  Row │ permno  mthcaldt    datem      mthret     mthretx    shrout  mthprc    mthcap    mthprevcap  mthdelflg  mthretflg  siccd   naics    delret    delactiontype  delreasontype  delstatustype  delretmisstype
#      │ Int64   Date        MonthlyD…  Float64?   Float64?   Int64?  Float64?  Float64?  Float64?    String?    String?    Int64?  String?  Float64?  String?        String?        String?        String?
# ─────┼───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
#    1 │  10000  1986-01-31  1986-01     0.707317   0.707317    3680    4.375      16100        9430  N          NS           3990  missing   missing  missing        missing        missing        missing
#    2 │  10000  1986-02-28  1986-02    -0.257143  -0.257143    3680    3.25       11960       16100  N          CR           3990  missing   missing  missing        missing        missing        missing
#    3 │  10000  1986-03-31  1986-03     0.365385   0.365385    3680    4.4375     16330       11960  N          CR           3990  missing   missing  missing        missing        missing        missing
#    4 │  10000  1986-04-30  1986-04    -0.098592  -0.098592    3793    4          15172       16330  N          CR           3990  missing   missing  missing        missing        missing        missing
```

Delisting returns are handled explicitly. CRSP's CIZ format folds them into `mthret` for most
delisting months, but not all — `mthdelflg` records the exceptions. `build_MSF_v2!` adds an adjusted
return along with a column saying how each value was produced:

```julia
build_MSF_v2!(df_msf_v2; logging_level = :info)
# mthret_adj      delisting-adjusted return (mthret itself is left untouched)
# mthret_adj_src  :crsp | :delret | :imputed | :partial | :unavailable
```

See the [SIZ to CIZ guide](https://eloualiche.github.io/FinanceRoutines.jl/stable/demo/crsp_siz_to_ciz/)
for the comparison with the legacy files and for recipes that reproduce the old behaviour.

On the other side, the package also allows pulling from the compustat funda file:
```julia
df_funda = import_Funda(wrds_conn);
build_Funda!(df_funda)
```

Last there are functions to get the link table and merge crsp with compustat:
```julia
# Merge both files
df_linktable = FinanceRoutines.import_ccm_link(wrds_conn)
# add gvkey to the monthly stock file (keeps unlinked CRSP rows; keep_unmatched=false drops them)
df_msf = add_gvkey_to_msf(df_linktable,
    select(df_msf_v2, :permno, :mthcaldt, :datem, :mthret, :mthprevcap))
# merge without look-ahead (Fama-French timing): accounting data for the fiscal year ending in
# calendar year t is matched to returns from July of t+1 to June of t+2
transform!(df_funda, :datadate => ByRow(d -> year(d) + 1) => :link_year)
transform!(df_msf, :mthcaldt => ByRow(d -> month(d) >= 7 ? year(d) : year(d) - 1) => :link_year)
df_ccm = innerjoin(df_msf, df_funda, on = [:gvkey, :link_year], matchmissing=:notequal)

# or go the other way: add permno to the Compustat file (all funda columns are kept)
df_funda_permno = add_permno_to_funda(df_linktable, df_funda)
```
`link_MSF` and `link_Funda` still work but are deprecated.

### Import Fama-French factors

Download directly from Ken French's website. Supports 3-factor, 5-factor, and momentum at daily/monthly/annual frequency.

```julia
# 3-factor model
df_FF3 = import_FF3()
df_FF3_daily = import_FF3(frequency=:daily)

# 5-factor model (adds profitability RMW and investment CMA)
df_FF5 = import_FF5()

# Momentum factor
df_mom = import_FF_momentum()
```

### Estimate treasury bond returns

The function downloads yield curves from the [NY Fed GSW](https://www.federalreserve.gov/pubs/feds/2006/200628/200628abs.html) and estimate returns based on the curves

```julia
df_GSW = import_gsw_parameters(date_range=(Date("1960-01-01"), Dates.today()) )
FinanceRoutines.add_yields!(df_GSW, [1, 10]) # maturities is in years
# or compute the yields yourself using functions
transform!(df_GSW, 
    AsTable(:) => ByRow(row -> 
        begin 
            gsw_params = GSWParameters(row)
            ismissing(gsw_params) ? missing : gsw_yield(5, gsw_params)
        end) => :yield_5y,
    )
```

See the [doc](https://louloulibs.github.io/FinanceRoutines.jl/) and tests for more options.
 

### Federal Reserve Financial Accounts (Z.1, flow of funds)

Open a release once, find series, and import them with their descriptions and units.
Pin a release date or keep the zip to reproduce results: every release revises history.

```julia
z1 = z1_release()                                       # current release; or z1_release(Date(2026, 9, 11); dir="data/z1")
z1_search(z1, "corporate equities"; prefix="LM")        # find series codes
df = import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"]; format=:wide)
hh = import_Z1(z1, :household_balance_sheet)            # curated sets: see z1_curated_sets()
z1_metadata(z1)                                         # descriptions, units, tables
```

Values are as published: mostly millions of dollars, some percentages, `FA` flows at annual rates.
See the [Z.1 guide](https://louloulibs.github.io/FinanceRoutines.jl/dev/man/z1/).


### Portfolio returns

```julia
# Use the adjusted CIZ returns created above, before any potentially one-to-many links.
df_ew = calculate_portfolio_returns(df_msf_v2, :mthret_adj, :datem; weighting=:equal)

# Weight each return by the previous month's market capitalization.
df_vw = calculate_portfolio_returns(df_msf_v2, :mthret_adj, :datem;
    weighting=:value, weight_col=:mthprevcap)
```

### Data diagnostics

```julia
report = diagnose(df_msf)    # detects legacy (date, ret, prc) or CIZ (mthcaldt, mthret, mthprc) names
report[:missing_rates]      # fraction missing per column
report[:duplicate_keys]     # duplicate (permno, date) pairs
report[:suspicious_values]  # returns below -100% / above +100%, negative prices
report[:columns_checked]    # which columns were used
```

### Event studies (experimental)

> **Note:** `event_study` is experimental and has not been extensively validated against established implementations. Use with caution and verify results independently.

```julia
events = DataFrame(permno=[10001, 10002], event_date=[Date("2010-06-15"), Date("2011-03-21")])

# daily returns plus the total market return (FF factors are excess returns, in percent)
df_dsf_v2 = import_DSF_v2(wrds_conn; date_range=(Date(2009, 1, 1), Date(2011, 6, 30)))
ff = import_FF3(frequency=:daily)
transform!(ff, [:mktrf, :rf] => ((m, rf) -> (m .+ rf) ./ 100) => :mkt)
df = leftjoin(select(df_dsf_v2, :permno, :dlycaldt => :date, :dlyret => :ret),
              select(ff, :date, :mkt), on=:date)

# Market-adjusted CARs and BHARs (default; windows are in trading days)
results = event_study(events, df)

# Market model with custom windows
results = event_study(events, df;
    event_window=(-5, 5), estimation_window=(-252, -21),
    model=:market_model)
```

### Common operations in asset pricing

Look in the documentation for a guide on how to estimate betas: over the whole sample and using rolling regressions.
The package exports `calculate_rolling_betas`.


## Coding agents

Two [Agent Skills](https://agentskills.io) teach coding agents how to use this package:

- [`skills/financeroutines`](skills/financeroutines/SKILL.md): WRDS, CRSP, Compustat, factors, portfolios, betas and event studies
- [`skills/financeroutines-yields`](skills/financeroutines-yields/SKILL.md): Treasury yield curves and bond yields
- [`skills/financeroutines-z1`](skills/financeroutines-z1/SKILL.md): the Federal Reserve's Z.1 Financial Accounts (flow of funds)

Copy the folders to where your agent looks for skills, for example `~/.claude/skills/`.


## Other references to work with financial data

The package the closest to this one is

- [WrdsMerger.jl](https://github.com/junder873/WRDSMerger.jl); WrdsMerger is probably in a more stable state than this package.
- [WRDS.jl](https://github.com/elenev/WRDS.jl); WRDS specific wrappers to interact with the Postgres database.

Other packages or sources of code I have used to process the WRDS data

- [WRDS demo on momentum](https://wrds-www.wharton.upenn.edu/documents/1442/wrds_momentum_demo.html) (python)
- Tidy Finance [Book](https://www.tidy-finance.org) and [repo](https://github.com/tidy-finance/website) (R)
- French data [package](https://nareal.github.io/frenchdata/articles/basic_usage.html) (R)
- Ian Gow's Empirical Research in Accounting [Book](https://iangow.github.io/far_book/) (R)
- Replication [Open Source AP](https://github.com/OpenSourceAP/CrossSection/tree/master) (stata)




[docs-stable-img]: https://img.shields.io/badge/docs-stable-blue.svg
[docs-stable-url]: https://louloulibs.github.io/FinanceRoutines.jl/
[docs-latest-img]: https://img.shields.io/badge/docs-latest-blue.svg
[docs-latest-url]: https://louloulibs.github.io/FinanceRoutines.jl/
 
