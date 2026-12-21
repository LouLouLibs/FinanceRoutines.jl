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
committed_figure("crsp_universe", "../assets"; alt = "Number of US common stocks and their total market value in CRSP since 1926") # hide
```


## Opening a WRDS connection

Every connection sends a Duo push, so open one and reuse it (see
[Getting started](getting_started.md) for credentials and `with_wrds_connection`):

```julia
using FinanceRoutines, DataFrames, Dates

wrds_conn = open_wrds_pg()
date_init = Date("2010-01-01")
```


## Download the monthly stock file from CRSP

Import the monthly stock file
```julia
df_msf = import_MSF_v2(wrds_conn; date_range = (date_init, Dates.today())); 
select!(df_msf, :permno, :mthcaldt=>:date, :datem, :mthret=>:ret, :mthcap)
```

If you are using the old SIZ MSF files
```julia
# Import the monthly stock file
date_range = (Date("1980-01-01"), Dates.today())
df_msf = import_MSF(wrds_conn; date_range);
df_msf = build_MSF!(df_msf);    # Run common processing
# keep only what we need from the MSF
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

`G` months are rare but severe: the delisting return sits in `crsp.stkdelists` and is simply
excluded from the compounded series. Over 1990 onwards there are 60 such months under the standard
filters, and their average delisting return is -57.5% against an average reported `mthret` of
-17.1%. One example is permno 87232 in January 2001, where `mthret` reports +100% and the delisting
return is -68.4%.

`build_MSF_v2!` adds `mthret_adj` and a provenance column:

```julia
df_msf = import_MSF_v2(wrds_conn; date_range = (date_init, Dates.today()))
build_MSF_v2!(df_msf; logging_level = :info)
```

| `mthret_adj_src` | treatment | n (1990+) |
|:---|:---|---:|
| `:crsp` | `mthret` as reported | 2,139,121 |
| `:delret` | a known `delret` compounded in | 60 |
| `:imputed` | -0.30 compounded in, following Shumway (1997) | 685 |
| `:partial` | `mthret` kept; delisting return incomplete | 114 |
| `:unavailable` | `mthret` kept; no delisting return exists | 111 |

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
the header `hsiccd` can reflect later changes. Keep `trim_cols=false` to inspect the
delisting fields. When `dlamt` is nonzero and `dlpdt <= dlstdt`, monthly `dlret`
can represent a partial-month trading return. Check those observations before
applying a separate delisting loss. The package keeps its usual compounding rule.

Numeric columns come back as `Float64` (Postgres `NUMERIC` is no longer read as `Decimal`), so the
`clean_cols` option of the build functions is only needed for data downloaded with older versions.

The [SIZ to CIZ guide](../demo/crsp_siz_to_ciz.md) compares this with the legacy files and shows how
to reproduce the old conventions.

## Download the annual compustat funda file from WRDS

```julia
df_funda = import_Funda(wrds_conn; date_range = (date_init, Dates.today())); 
build_Funda!(df_funda);
```

## Merge both files CRSP MSF and Compustat Funda

```julia
df_linktable = import_ccm_link(wrds_conn)
df_msf = add_gvkey_to_msf(df_linktable, df_msf)  # add gvkey to the stock file
# merge without look-ahead (Fama-French timing): accounting data for the fiscal
# year ending in calendar year t go with returns from July of t+1 to June of t+2
transform!(df_funda, :datadate => ByRow(d -> year(d) + 1) => :link_year)
stock_date = :mthcaldt in propertynames(df_msf) ? :mthcaldt : :date
link_year(d) = month(d) >= 7 ? year(d) : year(d) - 1
transform!(df_msf, stock_date => ByRow(link_year) => :link_year)
df_ccm = innerjoin(df_msf, df_funda; on = [:gvkey, :link_year],
                   matchmissing = :notequal)
```

