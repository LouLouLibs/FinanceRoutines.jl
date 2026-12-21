# CRSP and Compustat

The WRDS imports read CRSP and Compustat from the WRDS Postgres server and return them as
`DataFrame`s, with the conventions of the rest of the package: a `datem` column for monthly data,
decimal returns, `missing` for missing values. They need a WRDS subscription; the code on this page
is not run when this site is built.

```@setup wrds
using FinanceRoutines
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))
```

```@example wrds
committed_figure("crsp_universe", "../assets"; alt = "Number of US common stocks and their total market value in CRSP since 1926", caption = "Source: CRSP monthly stock file (CIZ, <code>crsp.msf_v2</code>), through WRDS. Securities (permnos) that pass the default filters of <code>import_MSF_v2</code>, listed in the SIZ to CIZ guide; market value is the sum of <code>mthcap</code>. Made with <code>docs/scripts/wrds_figure.jl</code>; the date it was made is in the figure. Shaded intervals indicate NBER recessions.") # hide
```


## WRDS connection

Every connection sends a Duo push, so open one and reuse it (see
[Getting started](getting_started.md) for credentials and `with_wrds_connection`):

```julia
using FinanceRoutines, DataFrames, Dates

wrds_conn = open_wrds_pg()
date_init = Date("2010-01-01")
```


## CRSP monthly stock file

The CIZ monthly stock file:

```julia
df_msf = import_MSF_v2(wrds_conn; date_range = (date_init, Dates.today()))
select!(df_msf, :permno, :mthcaldt => :date, :datem, :mthret => :ret, :mthcap)
```

The legacy SIZ monthly stock file:

```julia
date_range = (Date("1980-01-01"), Dates.today())
df_msf = import_MSF(wrds_conn; date_range)
build_MSF!(df_msf)    # market caps and delisting-adjusted returns
select!(df_msf, :permno, :date, :datem, :ret, :mktcap)
```


## Delisting returns

`import_MSF_v2` returns CRSP's `mthret` unmodified. In the CIZ format CRSP folds the delisting
return into that series for most delisting months, but `mthdelflg` records two exceptions:

| `mthdelflg` | CRSP description | Delisting return in `mthret`? |
|:---|:---|:---|
| `A` | Amount - Return Included | yes |
| `P` | Price - Return Included | yes |
| `V` | Value Partial - Return Included | partially |
| `G` | Gap - Return Excluded | **no**, though the value is known |
| `M` | Missing - Return Excluded | no, and the value is unavailable |
| `N` | Not Applicable | security was active |

For observations with `mthdelflg == "G"`, CRSP reports a delisting return in `crsp.stkdelists`
but excludes it from `mthret`. `build_MSF_v2!` compounds the two returns when `delret` is
available. In the CIZ monthly stock file from January 1990, under the default filters of
`import_MSF_v2` (WRDS data retrieved in August 2026), there are 60 such security-months; their
average delisting return is -57.5%, against an average reported `mthret` of -17.1%. For permno
87232 in January 2001, for example, `mthret` is +100% and the delisting return is -68.4%.

`build_MSF_v2!` adds `mthret_adj` and a provenance column:

```julia
df_msf = import_MSF_v2(wrds_conn; date_range = (date_init, Dates.today()))
build_MSF_v2!(df_msf; logging_level = :info)
```

| `mthret_adj_src` | treatment | security-months, 1990 on |
|:---|:---|---:|
| `:crsp` | `mthret` as reported | 2,139,121 |
| `:delret` | a known `delret` compounded in | 60 |
| `:imputed` | -0.30 compounded in, following Shumway (1997) | 685 |
| `:partial` | `mthret` kept; delisting return incomplete | 114 |
| `:unavailable` | `mthret` kept; no delisting return exists | 111 |

The counts use the same sample as above: the CIZ monthly stock file from January 1990, default
filters of `import_MSF_v2`, WRDS data retrieved in August 2026. The imputed value applies to
performance-related delistings with no delisting return (`mthdelflg == "M"`). The value -0.30
follows Shumway, T. (1997), "The Delisting Bias in CRSP Data," *Journal of Finance* 52(1),
327–340, who estimates delisting returns of about -30% for performance-related delistings on the
NYSE and AMEX.

A G valuation can arrive after month-end. Treat the adjustment as an ex-post return
and check when the valuation became available before using it as a signal.
Use `mthret` directly for CRSP's reported series. To disable imputation while keeping
known G adjustments, use the following call.

```julia
build_MSF_v2!(df_msf; missing_delisting_return = nothing)
```

`import_DSF_v2` exposes `dlydelflg` and `dlyretmissflg` for the daily file. No adjustment is needed
there: CIZ emits the delisting return as an ordinary `dlyret` observation on the delisting date.

Both CIZ imports keep US common stocks listed on the NYSE, AMEX or NASDAQ and actively trading;
pass `common_stock_only = false` for every security (ETFs, ADRs, ...). The daily file is downloaded
in permno ranges of about `rows_per_chunk` rows (5 million by default) and returned sorted by
`permno` and `dlycaldt`.

The default trading-status filter applies on the observation date. It can drop a
holding that was eligible at formation and subsequently suspended. To follow existing
positions, use `common_stock_only=false` and apply eligibility at formation.

For legacy data, request `variables=["siccd", "dlstdt", "dlpdt", "dlamt"]` in
`import_MSF`. Use the date-matched `siccd` for historical classifications because
the header `hsiccd` can reflect later changes. Keep `trim_cols = false` (the default) in
`build_MSF!` to inspect the delisting fields. When `dlamt` is nonzero and `dlpdt <= dlstdt`, monthly `dlret`
can represent a partial-month trading return. Check those observations before
applying a separate delisting loss. The package keeps its usual compounding rule.

The WRDS reader converts PostgreSQL `NUMERIC` values to `Float64`. Integer-valued columns, such as
identifiers and codes, are then converted to `Int`. The `clean_cols` option of the build functions
is only needed for data downloaded with versions of the package that read `NUMERIC` as `Decimal`.

The [SIZ to CIZ guide](../demo/crsp_siz_to_ciz.md) compares this with the legacy files and shows how
to reproduce the old conventions.

## Compustat annual fundamentals

`import_Funda` reads `comp.funda` with the standard selection of industrial-format
(`INDFMT = 'INDL'`), standardized (`DATAFMT = 'STD'`), consolidated (`CONSOL = 'C'`) statements of
the domestic population (`POPSRC = 'D'`). By default it also keeps only rows reported in US
dollars or with a missing currency code (`filter_variables = Dict(:CURCD => "USD")`; pass
`nothing` to remove this filter). `date_range` applies to `datadate`.

`build_Funda!` adds book equity, `be`: stockholders' equity (`seq`; otherwise `ceq + pstk`;
otherwise `at - lt`), plus deferred taxes and investment tax credit (`txditc`; otherwise
`txdb + itcb`; otherwise zero), minus preferred stock (redemption value `pstkrv`; otherwise
liquidating value `pstkl`; otherwise par value `pstk`; otherwise zero). Negative book equity is set
to `missing`. It then sets `datey = year(datadate)` and keeps the last observation for each `gvkey`
and `datey`; Compustat's fiscal year is in `fyear`.

```julia
df_funda = import_Funda(wrds_conn; date_range = (date_init, Dates.today()))
build_Funda!(df_funda)
```

## Linking CRSP and Compustat

`import_ccm_link` reads `crsp.ccmxpf_lnkhist` and keeps link types `LU`, `LC` and `LS` with primary
link markers `P` and `C`; a missing link end date is set to the current date. `add_gvkey_to_msf`
assigns the link that is valid on each observation date. An observation whose date falls in several
link windows appears once per link, and an observation without a valid link is kept with
`gvkey = missing`. The inner join below drops those observations, and Compustat records with no
matching security-month.

```julia
df_linktable = import_ccm_link(wrds_conn)
df_msf = add_gvkey_to_msf(df_linktable, df_msf)  # add gvkey to the stock file
# Assign fiscal periods ending in calendar year t to returns
# from July of t+1 through June of t+2.
transform!(df_funda, :datadate => ByRow(d -> year(d) + 1) => :link_year)
stock_date = :mthcaldt in propertynames(df_msf) ? :mthcaldt : :date
link_year(d) = month(d) >= 7 ? year(d) : year(d) - 1
transform!(df_msf, stock_date => ByRow(link_year) => :link_year)
df_ccm = innerjoin(df_msf, df_funda; on = [:gvkey, :link_year],
                   matchmissing = :notequal)
```

This timing follows Fama and French (1993). It does not establish when each accounting
observation became publicly available.
