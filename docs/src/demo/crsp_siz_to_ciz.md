# Transitioning to the new CRSP file format

CRSP is changing the way they disseminate price data.
This is mostly relevant for the daily and monthly stock price data.

General information and code examples are available on [WRDS Website](https://wrds-www.wharton.upenn.edu/pages/support/manuals-and-overviews/crsp/stocks-and-indices/crsp-stock-and-indexes-version-2/).
I try to provide a short guide about how I went about converting some of the most basic crsp filters to the new format.
Note that the legacy files are named `SIZ` (CRSP 1.0) and the new file format is `CIZ` (CRSP 2.0). 

WRDS has excellent guides, and what follows is mainly for my reference and how we would do this simply in julia.
[crsp-ciz-faq](https://wrds-www.wharton.upenn.edu/pages/support/manuals-and-overviews/crsp/stocks-and-indices/crsp-stock-and-indexes-version-2/crsp-ciz-faq/)

## Getting mapping tables from old to new formats
First, I am going to reference the main mapping and metadata tables that allow to quickly convert old code into modern one.
These tables are available from the WRDS postgres server

```julia
using FinanceRoutines
using DataPipes, DataFrames, DataFramesMeta
import LibPQ: LibPQ.execute, LibPQ.Connection # to connect directly to the server
import Tables: columntable

wrds_conn = FinanceRoutines.open_wrds_pg(); # open a wrds connection with credentials
see(df) = show(df, allcols=true, allrows=true, truncate=0) # to view df without column truncation
```

```julia
const get_postgres_table = FinanceRoutines._get_postgres_table
# main table for converting columns
siz_to_ciz = get_postgres_table("crsp", "metasiztociz"; wrds_conn=wrds_conn) |> DataFrame 
# flag information
flag_info = get_postgres_table("crsp", "metaFlagInfo"; wrds_conn=wrds_conn) |> DataFrame 
flag_coverage = get_postgres_table("crsp", "metaFlagCoverage"; wrds_conn=wrds_conn) |> DataFrame 
item_info = get_postgres_table("crsp", "metaItemInfo"; wrds_conn=wrds_conn) |> DataFrame 

stock_names = get_postgres_table("crsp", "stocknames"; wrds_conn=wrds_conn) |> DataFrame 
stock_info_hist = get_postgres_table("crsp", "StkSecurityInfoHist"; wrds_conn=wrds_conn) |> DataFrame 
```

## Datasets

I do not fully understand the difference between `stkmthsecuritydata` and `msf_v2` dataset (first is underlying data, second is somehow merged)

In one of the transition slides, there is a dataset mapping from `SIZ` to `CIZ` and the final datasets `DSF_V2` and `MSF_V2`. 

| Old File Format: MSF 1.0 or **SIZ** | New File Format: MSF 2.0 **CIZ** | **WRDS**         |
|-------------------------------------|----------------------------------|------------------|
| `DSF`                               | `stkDlySecurityData`             | `DSF_V2`         |
| `MSF`                               | `stkMthSecurityData`             | `MSF_V2`         |
| ` `                                 |                                  |                  |
| `StockNames`                        | `stkSecurityInfoHist`            | `StockNames_V2`  |
| `DSE`                               | `stkDelists`                     |                  |
| `MSE`                               | `stkDistributions`               |                  |
| ` `                                 |                                  |                  |
| `DSI`                               | `indDlySeriesData`(`_ind`)       |                  |
| `MSI`                               | `indMthSeriesData`(`_ind`)       |                  |
|-------------------------------------|----------------------------------|------------------|




### Main Stock Files

```julia
postgre_query = """
SELECT *
    FROM crsp.msf_v2
    WHERE mthcaldt >= '2000-01-01' AND mthcaldt <= '2002-01-01'
"""
msf_v2 = execute(wrds_conn, postgre_query) |> columntable |> DataFrame

postgre_query = """
SELECT *
    FROM crsp.stkmthsecuritydata
    WHERE mthcaldt >= '2000-01-01' AND mthcaldt <= '2002-01-01'
"""
stkmthsecuritydata = execute(wrds_conn, postgre_query) |> columntable |> DataFrame
setdiff(names(msf_v2), names(stkmthsecuritydata))
```

### Information on Stocks

```julia
postgre_query = "SELECT * FROM crsp.stkSecurityInfoHist"
stksecurityinfohist = execute(wrds_conn, postgre_query) |> columntable |> DataFrame
postgre_query = "SELECT * FROM crsp.stocknames_v2"
stocknames_v2 = execute(wrds_conn, postgre_query) |> columntable |> DataFrame

names(stksecurityinfohist)
names(stocknames_v2)
```

### Index Files

```julia
indmthseriesdata = execute(wrds_conn, "SELECT * FROM crsp.indmthseriesdata") |> DataFrame

# more information on indices
indseriesinfohdr = execute(wrds_conn, "SELECT * FROM crsp.IndSeriesInfoHdr") |> DataFrame |> see
indfamilyinfohdr = execute(wrds_conn, "SELECT * FROM crsp.IndFamilyInfoHdr") |> DataFrame |> see
stkindmembership = execute(wrds_conn, "SELECT * FROM crsp.stkindmembership_ind") |> DataFrame |> see
```





## Standard Filters

### CRSP Share Codes Filters
It is standard to impose in the legacy file that the share codes is either `10` or `11`. 
For transparency, CRSP replaced the variable `SHRCD` with multiple flags that convey the information more clearly. 

First we are going to want to see the mapping in the metadata mapping table:
```julia
@rsubset(siz_to_ciz, :sizitemname == "SHRCD")
# see how the split is down precisely
unique(@rsubset(siz_to_ciz, :sizitemname == "SHRCD"), :cizitemname)
```
We have five different flags that correspond to the legacy share codes. 
How to map specifically the share code: recall that the first digit `1` translates to "ordinary common shares" and the second digit `0` or `1` translates to securities which "have not been further defined" or "need not be further defined" respectively.

The new flags are `ShareType`, `SecurityType`, `SecuritySubType`, `USIncFlg`, and `IssuerType`.
We can look at `ShareType` in the `metaFlagInfo` table:
```julia
@rsubset(flag_info, contains(:flagtypedesc, r"share.*type"i))
```
We can view how they map 
```julia
@p outerjoin(
    unique(select(stock_names, :permno, :shrcd)),
    unique(select(stock_info_hist, :permno, :sharetype, :securitytype, :securitysubtype, :usincflg, :issuertype)),
    on = :permno) |>
    @rsubset(__, :shrcd ∈ [10, 11]) |>
    groupby(__, [:shrcd, :sharetype, :securitytype, :securitysubtype, :usincflg, :issuertype]) |>
    combine(__, nrow)
```
The mapping at this point is less than obvious, so we gather some more information on the meaning of the relevant flags:
```julia
import Unicode
function get_info_flag(flag_name::String) 
    innerjoin(flag_info,
        select(unique(
            @rsubset(flag_coverage, Unicode.normalize(:itemname, casefold=true)==Unicode.normalize(flag_name, casefold=true)), 
            :flagvalue), :flagkey),
        on = :flagkey)
end

get_info_flag("ShareType") |> see
get_info_flag("SecurityType") |> see
get_info_flag("SecuritySubType") |> see
get_info_flag("USIncFlg") |> see
get_info_flag("IssuerType") |> see
```

To which it appears more clear that the proper mapping will be
```julia
stock_info_hist_subset = @rsubset(stock_info_hist, 
    :sharetype ∈ ["NS", "N/A"], :securitytype=="EQTY", :securitysubtype=="COM", :issuertype ∈ ["ACOR", "CORP"], :usincflg=="Y")
@p outerjoin(
    unique(select(stock_names, :permno, :shrcd)),
    unique(select(stock_info_hist_subset, :permno, :sharetype, :securitytype, :securitysubtype, :usincflg, :issuertype)),
    on = :permno) |>
    groupby(__, [:shrcd, :sharetype, :securitytype, :securitysubtype, :usincflg, :issuertype]) |>
    combine(__, nrow)
```
There still seems to be some discrepancy in the mapping.
If we do not want to worry, we simply use the [CRSP cross reference guide](https://www.crsp.org/wp-content/uploads/guides/CRSP_Cross_Reference_Guide_1.0_to_2.0.pdf) which leads us to this [mapping table](https://www.crsp.org/wp-content/uploads/ShareCode.html).


### Exchange Filters
The legacy filters set the exchange code variable to `1`, `2`, or `3` (respectively for NYSE, ASE, or Nasdaq).
There is almost a direct mapping for exchange filters, though it also relies on two flag variables `conditionaltype` and `TradingStatusFlg` to account for halted or suspended trading (which were previously `-1` and `-2`).
Thus new version of the filter would read:
```julia
stock_info_hist_subset = @rsubset(stock_info_hist, :primaryexch ∈ ["N", "A", "Q"])
unique(innerjoin(stock_names, select(stock_info_hist_subset, :permno, :primaryexch), on = :permno), [:exchcd, :primaryexch])
```

To remove halted trading we can filter the additional flags:
```julia
stock_info_hist_subset = @rsubset(stock_info_hist, 
    :primaryexch ∈ ["N", "A", "Q"], :conditionaltype == "RW", :tradingstatusflg == "A")
get_info_flag("conditionaltype") |> see
get_info_flag("TradingStatusFlg") |> see
```







## Delisting returns

This is the part of the migration most likely to change your results silently, because the two
formats store, name, and *define* the delisting return differently.

| | SIZ (CRSP 1.0) | CIZ (CRSP 2.0) |
|:---|:---|:---|
| Monthly table | `crsp.msf` | `crsp.msf_v2` |
| Delisting data | separate `crsp.msedelist` | folded into the main series, plus `crsp.stkdelists` |
| Delisting return field | `dlret` | `delret` |
| **What that field means** | **return from the last price in `ret` to the delisting value** | **within-month event return** |
| Return in the delisting month | `ret` often missing | `mthret` always present |
| How to combine | compound: `(1 + coalesce(ret, 0)) * (1 + dlret) - 1` | already combined for `A`/`P`; compound for `G` |
| Delisting code | one numeric `dlstcd` (100-591) | `delactiontype`, `delreasontype`, `delstatustype`, `delpaymenttype` |
| Completeness flags | none | `mthdelflg`, `mthretflg` |
| Return methodology | month-to-month, dividends reinvested at month end | compounded daily, dividends reinvested at ex-date |
| Package entry point | `import_MSF` + `build_MSF!` → `ret_adj` | `import_MSF_v2` + `build_MSF_v2!` → `mthret_adj` |

The field-meaning row is the trap. Because CIZ `delret` is an event return, it **compounds** with
`mthret` rather than replacing it. Checked against CRSP on months where the delisting return *is*
included, the compounded value reproduces `mthret` exactly for 98.7% of `A` months and 99.1% of `P`
months, against 4.8% and 8.4% for replacement.

SIZ `dlret` also compounds: it starts where `ret` ends. When the stock traded during the delisting
month, `ret` runs to the last trade and `dlret` from there to the delisting value; when it did not,
`ret` is missing and `dlret` covers the whole month, so compounding with `coalesce(ret, 0)` gives
`dlret` itself. On 2000-2001, compounded SIZ returns reproduce the CIZ `mthret_adj` on 188 of 212
delisting months, against 6 for replacing `ret` with `dlret` (the convention `build_MSF!` used
before v0.6).

### Worked example: Lehman Brothers, September 2008

| | source | value |
|:---|:---|---:|
| SIZ monthly return | `crsp.msf.ret` | missing |
| SIZ monthly delisting return | `crsp.msedelist.dlret` | -0.996768 |
| SIZ daily delisting return | `crsp.dsedelist.dlret` | -0.600000 |
| CIZ monthly return | `crsp.msf_v2.mthret` | -0.996768 |

Lehman did not trade in September in the monthly file (`ret` is missing), so the SIZ *monthly*
`dlret` covers the whole month and agrees with the CIZ `mthret`.
The SIZ *daily* `dlret` is the event return, which is what CIZ `delret` corresponds to. Across all
matched months, SIZ `msedelist.dlret` matches CIZ `mthret` 85.5% (`A`) and 94.0% (`P`) of the time,
but matches CIZ `stkdelists.delret` only 25.4% of the time. They are different quantities.

### Matching the legacy results

```julia
const dr = (Date("2000-01-01"), Date("2002-01-01"))

df_siz = import_MSF(wrds_conn; date_range = dr)
build_MSF!(df_siz)                     # adds :ret_adj

df_ciz = import_MSF_v2(wrds_conn; date_range = dr)
build_MSF_v2!(df_ciz; verbose = true)  # adds :mthret_adj and :mthret_adj_src
```

Both functions keep the trading return when the delisting return is unavailable and the delisting
is not performance-related. That bucket contains mergers (`MER/UNAV`, SIZ codes 2xx) and
exchange-venue changes (`GDR/MVPAC`, SIZ 3xx) where a `-1.0` return would invent a total loss.
Before v0.6, `build_MSF!` assigned `-1.0` there; one line reproduces that convention on the CIZ
side if you need it:

```julia
df_ciz.mthret_adj[df_ciz.mthret_adj_src .== :unavailable] .= -1.0
```

Use only what CRSP reports, with no imputation:

```julia
build_MSF_v2!(df_ciz; missing_delisting_return = nothing)
```

Or substitute a different value from the literature:

```julia
build_MSF_v2!(df_ciz; missing_delisting_return = -0.55)
```

Audit where the two versions disagree:

```julia
cmp = innerjoin(
    select(df_siz, :permno, :datem, :ret_adj),
    select(df_ciz, :permno, :datem, :mthret_adj, :mthret_adj_src),
    on = [:permno, :datem])

combine(groupby(cmp, :mthret_adj_src),
    nrow => :n,
    [:ret_adj, :mthret_adj] =>
        ((a, b) -> mean(abs.(skipmissing(a .- b)))) => :mean_abs_diff)
```

The two versions are **not** expected to agree exactly even outside delisting months. CIZ compounds
daily returns with dividends reinvested at the ex-date, while SIZ uses a month-to-month holding
period with month-end reinvestment. CRSP's own comparison over 1926-2024 puts the median absolute
difference at 0.00% across 5.15 million observations, and exactly 0.00% on non-distribution months
without trading gaps, but a 25.92% mean on the 3,648 months flagged `mthretflg == "GP"`. Small
differences are CRSP's, not the package's.

### Performance-related delistings in CIZ terms

The legacy SIZ set `dlstcd ∈ {500, 520, 551-574, 580, 584}` that `build_MSF!` uses corresponds
exactly to:

```julia
delactiontype == "GDR" && delreasontype ∈
    ("UNAV", "MVOT", "SHLD", "LP", "INSC", "INSF",
     "CORQ", "DERE", "BKPY", "DELQ", "FING")
```

This must be matched as a pair. `GDR/UNAV` is `dlstcd` 500 and is performance-related, but
`MER/UNAV` (14,496 mergers), `GLI/UNAV` (2,682 liquidations) and `GEX/UNAV` (1,067 exchange moves)
are not. Matching on the reason alone would misclassify 18,245 events.

The correspondence was derived by joining `crsp.stkdelists` to the legacy `crsp.msedelist` on
`(permno, dlstdt)`: every `dlstcd` maps to a `(delactiontype, delreasontype)` pair with 0% or 100%
purity.
