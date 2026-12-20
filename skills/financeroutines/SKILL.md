---
name: financeroutines
description: Use FinanceRoutines.jl for academic equity data in Julia - download CRSP monthly and daily stock files and Compustat funda from WRDS, adjust delisting returns, link CRSP and Compustat (permno, gvkey), import Fama-French and momentum factors, and compute portfolio returns, rolling betas and event studies. Use when Julia code imports FinanceRoutines, or when a Julia task needs CRSP, Compustat, WRDS or Ken French data.
license: MIT
compatibility: Julia 1.10 or later; FinanceRoutines 0.6.2 or later. CRSP and Compustat need a WRDS account with Duo two-factor authentication.
---

# FinanceRoutines.jl: CRSP, Compustat and factors

For Treasury yield curves and bond yields, see the `financeroutines-yields` skill.

The package is in the LouLouLibs registry, not in General:

```julia
using Pkg
pkg"registry add https://github.com/LouLouLibs/loulouJL.git"
Pkg.add("FinanceRoutines")
```

## Connecting to WRDS

**Every connection can send a Duo push to the user's phone, and repeated failures can lock the account.**

- Tell the user before connecting, and wait for their OK.
- Open one connection and use it for all downloads.
- If a connection fails, stop and report it. Do not retry, and do not connect in a loop or from parallel jobs.
- Save what you download, so that the next run does not need WRDS.

```julia
using FinanceRoutines, DataFrames, Dates

conn = FinanceRoutines.open_wrds_pg(ENV["WRDS_USERNAME"], ENV["WRDS_PWD"])
```

`open_wrds_pg()` without arguments, and the imports without a connection such as `import_MSF_v2()`, ask for the username and password at the keyboard. They do not read environment variables, so do not use them in a script. Never print the password or write it in a file. Run `close(conn)` at the end.

## Main functions

| Task | Call |
|---|---|
| CRSP monthly | `import_MSF_v2(conn; date_range=(Date(2000), Date(2020, 12, 31)))` |
| Delisting-adjusted returns | `build_MSF_v2!(df)` adds `mthret_adj` and `mthret_adj_src` |
| CRSP daily | `import_DSF_v2(conn; date_range=...)` |
| Compustat annual | `build_Funda!(import_Funda(conn; date_range=..., variables=["XRD"]))` |
| CRSP-Compustat links | `import_ccm_link(conn)` |
| Add `gvkey` to CRSP | `add_gvkey_to_msf(links, df_msf)` |
| Add `permno` to Compustat | `add_permno_to_funda(links, df_funda)` |
| Factors (no WRDS needed) | `import_FF3()`, `import_FF5()`, `import_FF_momentum()` |
| Portfolio returns | `calculate_portfolio_returns(df, :ret, :datem; weighting=:equal)` |
| Rolling betas, one stock | `calculate_rolling_betas([ones(n) mktrf], ret_rf; window=60, min_data=36)` |
| Event study (experimental) | `event_study(events, returns; model=:market_model)` |
| Data checks | `diagnose(df)` |

Use the `_v2` functions: they read the current CRSP format (CIZ). `import_MSF`, `build_MSF!` and `import_DSF` read the legacy one (SIZ), with other column names. Always pass `date_range`; the default is the whole history.

| | Monthly `_v2` | Daily `_v2` | Legacy monthly |
|---|---|---|---|
| Date | `mthcaldt`, `datem` | `dlycaldt` | `date`, `datem` |
| Return | `mthret`, `mthret_adj` | `dlyret` | `ret`, `ret_adj` |
| Market cap | `mthcap` | `dlycap` | `mktcap` |
| Lagged market cap | `mthprevcap` | | `l1m_mktcap` |

`datem` is a `MonthlyDate`; join monthly CRSP data with monthly factors on it. Market caps are in thousands of dollars.

## Common mistakes

**Factor units.** Fama-French factors are in percent, CRSP returns are decimals. Divide `mktrf`, `smb`, `hml`, `rf`, `mom`, etc. by 100 before combining them:

```julia
ff = import_FF3()
transform!(ff, [:mktrf, :smb, :hml, :rf] .=> ByRow(x -> x / 100), renamecols=false)
df = leftjoin(df_msf, ff, on=:datem)
df.ret_rf = df.mthret_adj .- df.rf
```

**Delisting returns.** `mthret` leaves out some of them. Call `build_MSF_v2!` before selecting columns (it needs `mthdelflg`), then use `mthret_adj`. By default it imputes -30% for performance-related delistings with no reported return; `missing_delisting_return=nothing` turns that off. Do not add `delret` to `mthret` yourself: for most delistings it is already included. `dlyret` needs no adjustment.

**Value weights.** Use the lagged market cap. The market cap of the same month uses end-of-month information:

```julia
calculate_portfolio_returns(df, :mthret_adj, :datem;
    weighting=:value, weight_col=:mthprevcap, groups=:size_group)
```

The result has one row per date and group, with the return in `port_ret`.

**Look-ahead when merging Compustat.** Do not match returns with the fiscal year of the same calendar year. With Fama-French timing, fiscal years ending in year t go with returns from July of t+1 to June of t+2:

```julia
df_msf = add_gvkey_to_msf(links, df_msf)
transform!(df_funda, :datadate => ByRow(d -> year(d) + 1) => :link_year)
transform!(df_msf, :mthcaldt => ByRow(d -> month(d) >= 7 ? year(d) : year(d) - 1) => :link_year)
df = innerjoin(df_msf, df_funda, on=[:gvkey, :link_year], matchmissing=:notequal)
```

**Links can add rows.** A row that falls in two link windows appears twice. Check `nrow` before and after, and compute market-wide portfolio returns before linking. `add_gvkey_to_msf` keeps unlinked rows by default; `add_permno_to_funda` drops them. Change it with `keep_unmatched`.

**The universe is already filtered.** The CRSP imports keep US common stocks on NYSE, AMEX and NASDAQ that are trading on that date. Do not filter on share or exchange codes again. Use `common_stock_only=false` for ETFs, ADRs, or to follow a position after the stock is suspended. `import_DSF`, the legacy daily file, is the exception: it has no filter.

**`build_Funda!`** adds book equity `be` (negative values become `missing`) and `datey`, the calendar year of `datadate`. It keeps one row per `gvkey` and `datey`, the last one.

**Rolling betas are for one stock.** Sort, then loop over groups. Windows count rows, not months, so gaps make them longer in time. The result has one column per regressor:

```julia
sort!(df, [:permno, :datem])
df.beta = missings(Float64, nrow(df))
for g in groupby(df, :permno)
    g.beta .= calculate_rolling_betas([ones(nrow(g)) g.mktrf], g.ret_rf; window=60, min_data=36)[:, 2]
end
```

**Event studies need the total market return**, in the same units as the stock return: `(mktrf + rf) / 100`, not `mktrf`. The defaults expect columns `permno`, `date`, `ret` and `mkt` in the returns, and `permno` and `event_date` in the events, so rename the CRSP columns or pass `date_col`, `ret_col`, etc. Windows are in trading days. The function is experimental: say so when reporting results.

**Lags.** For lagged variables in these panels, use `tlag` from BazerData.jl within `groupby(df, :permno)`, not a row shift.

## Documentation

Docstrings: `?import_MSF_v2` in the REPL, or `julia --project -e 'using FinanceRoutines; display(@doc import_MSF_v2)'`.
Guides: <https://louloulibs.github.io/FinanceRoutines.jl/>; their source is in `docs/src/` of the installed package, `pkgdir(FinanceRoutines)`. Read `docs/src/demo/crsp_siz_to_ciz.md` before converting code from the legacy CRSP files.
