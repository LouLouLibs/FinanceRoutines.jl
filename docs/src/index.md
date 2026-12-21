```@raw html
---
layout: home

hero:
  name: FinanceRoutines.jl
  text: Academic finance data, organized
  tagline: CRSP, Compustat, Fama-French factors, the Treasury yield curve and the Fed's Financial Accounts, as tidy DataFrames in Julia.
  actions:
    - theme: brand
      text: Get started
      link: /man/getting_started
    - theme: alt
      text: Reference
      link: /lib/public
    - theme: alt
      text: GitHub
      link: https://github.com/LouLouLibs/FinanceRoutines.jl

features:
  - title: CRSP and Compustat
    details: Monthly and daily stock files in the new CIZ format and the legacy SIZ one, delisting returns handled explicitly, Compustat fundamentals and the CRSP-Compustat link, from the WRDS server.
    link: /man/wrds_guide
  - title: Fama-French factors
    details: The three- and five-factor models and momentum from Kenneth French's library, daily, monthly or annual, with dates you can join on.
    link: /man/fama_french
  - title: Treasury yield curve
    details: The Fed's Gürkaynak-Sack-Wright curve since 1961. Yields, prices and returns of zero-coupon bonds at any maturity.
    link: /man/yield_curve_gsw
  - title: Financial Accounts (Z.1)
    details: Sector balance sheets and holdings from the Fed's flow of funds, by series code, with units, descriptions and pinned releases.
    link: /man/z1
  - title: Analytics
    details: Rolling betas, portfolio returns, event studies, data diagnostics and bond yields.
    link: /demo/beta
---
```

## What it looks like

```julia
using FinanceRoutines

ff = import_FF3()                                   # Fama-French factors, monthly
gsw = import_gsw_parameters()                       # the Treasury curve, daily
gsw_add_yields!(gsw, [1, 10])                       # adds yield_1y, yield_10y
z1 = import_Z1(:household_balance_sheet)            # Financial Accounts, quarterly
msf = with_wrds_connection(import_MSF_v2)           # CRSP monthly (WRDS account)
```

Each call returns a `DataFrame` with documented columns, dates as `Date`, `MonthlyDate` or
`QuarterlyDate`, and `missing` for missing values. The guides show each source on real data, with
figures built when this site is built.

```@raw html
<figure class="fr-figure">
  <img class="fr-light" src="./man/gsw_yields_light.svg" alt="Zero-coupon Treasury yields since 1961">
  <img class="fr-dark" src="./man/gsw_yields_dark.svg" alt="Zero-coupon Treasury yields since 1961">
  <figcaption>Treasury yields since 1961, from the <a href="./man/yield_curve_gsw">yield curve guide</a>.</figcaption>
</figure>
```

## Install

`FinanceRoutines.jl` is in the [`loulouJL`](https://github.com/LouLouLibs/loulouJL) registry:

```
pkg> registry add https://github.com/LouLouLibs/loulouJL
pkg> add FinanceRoutines
```

Questions and bugs: [GitHub issues](https://github.com/LouLouLibs/FinanceRoutines.jl/issues).
