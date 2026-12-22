# From SIZ to CIZ

CRSP has replaced its legacy stock files, `SIZ` (CRSP 1.0), with a new format, `CIZ` (CRSP 2.0).
The new files rename tables and variables, split the share code into several flags, and define the
delisting return differently.

`FinanceRoutines.jl` reads both: [`import_MSF`](@ref) and [`build_MSF!`](@ref) for SIZ,
[`import_MSF_v2`](@ref) and [`build_MSF_v2!`](@ref) for CIZ. This page shows how the usual SIZ
filters translate to CIZ, and how the two versions of a return compare. WRDS has its own
[guide](https://wrds-www.wharton.upenn.edu/pages/support/manuals-and-overviews/crsp/stocks-and-indices/crsp-stock-and-indexes-version-2/)
and [FAQ](https://wrds-www.wharton.upenn.edu/pages/support/manuals-and-overviews/crsp/stocks-and-indices/crsp-stock-and-indexes-version-2/crsp-ciz-faq/).
The code needs a WRDS account and is not run when this site is built. It uses
[DataPipes.jl](https://github.com/JuliaAPlavin/DataPipes.jl) and
[DataFramesMeta.jl](https://github.com/JuliaData/DataFramesMeta.jl), which are not dependencies of
the package: add them to your own environment.

## Mapping tables

CRSP publishes tables that map the old items to the new ones, and describe each flag:

```julia
using FinanceRoutines
using DataPipes, DataFrames, DataFramesMeta, Dates
import LibPQ: LibPQ.execute, LibPQ.Connection # to query the server directly
import Tables: columntable

wrds_conn = open_wrds_pg(); # open a wrds connection with credentials
# to view df without column truncation
see(df) = (show(df, allcols=true, allrows=true, truncate=0); println())
```

```julia
function read_crsp(conn, sql)
    result = execute(conn, sql)
    try
        return DataFrame(columntable(result))
    finally
        close(result)
    end
end

siz_to_ciz = read_crsp(wrds_conn, "SELECT * FROM crsp.metasiztociz")
flag_info = read_crsp(wrds_conn, "SELECT * FROM crsp.metaflaginfo")
flag_coverage = read_crsp(wrds_conn, "SELECT * FROM crsp.metaflagcoverage")
item_info = read_crsp(wrds_conn, "SELECT * FROM crsp.metaiteminfo")
stock_names = read_crsp(wrds_conn, "SELECT * FROM crsp.stocknames")
stock_info_hist = read_crsp(wrds_conn, "SELECT * FROM crsp.stksecurityinfohist")
```

## Datasets

CRSP's tables and their WRDS versions (`msf_v2` and `dsf_v2` add security information to
`stkmthsecuritydata` and `stkdlysecuritydata`; compare their columns below):

| SIZ (CRSP 1.0)                      | CIZ (CRSP 2.0)                   | WRDS             |
|:------------------------------------|:---------------------------------|:-----------------|
| `DSF`                               | `stkDlySecurityData`             | `DSF_V2`         |
| `MSF`                               | `stkMthSecurityData`             | `MSF_V2`         |
| `StockNames`                        | `stkSecurityInfoHist`            | `StockNames_V2`  |
| `DSE`                               | `stkDelists`                     |                  |
| `MSE`                               | `stkDistributions`               |                  |
| `DSI`                               | `indDlySeriesData`(`_ind`)       |                  |
| `MSI`                               | `indMthSeriesData`(`_ind`)       |                  |

### Main stock files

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
stkmthsecuritydata = execute(wrds_conn, postgre_query) |>
    columntable |> DataFrame
setdiff(names(msf_v2), names(stkmthsecuritydata))
```

### Security information

```julia
postgre_query = "SELECT * FROM crsp.stkSecurityInfoHist"
stksecurityinfohist = execute(wrds_conn, postgre_query) |>
    columntable |> DataFrame
postgre_query = "SELECT * FROM crsp.stocknames_v2"
stocknames_v2 = execute(wrds_conn, postgre_query) |> columntable |> DataFrame

names(stksecurityinfohist)
names(stocknames_v2)
```

### Index files

```julia
indmthseriesdata = execute(wrds_conn,
    "SELECT * FROM crsp.indmthseriesdata") |> DataFrame

# more information on indices
# stkindmembership_ind needs access to the crsp_a_indexes schema
for table in ("IndSeriesInfoHdr", "IndFamilyInfoHdr", "stkindmembership_ind")
    execute(wrds_conn, "SELECT * FROM crsp.$table") |> DataFrame |> see
end
```

## Standard filters

The legacy monthly stock file is usually restricted to share codes (`shrcd`) 10 and 11 and exchange
codes (`exchcd`) 1, 2 and 3; `import_MSF` applies these restrictions. The default CIZ imports
(`import_MSF_v2` and `import_DSF_v2` with `common_stock_only = true`) apply the following
restrictions:

| Variable | Accepted values |
|:---|:---|
| `sharetype` | `NS` |
| `securitytype` | `EQTY` |
| `securitysubtype` | `COM` |
| `usincflg` | `Y` |
| `issuertype` | `ACOR`, `CORP` |
| `primaryexch` | `N`, `A`, `Q` |
| `conditionaltype` | `RW` |
| `tradingstatusflg` | `A` |

The first five variables replace the share code. `primaryexch` replaces the exchange code, and
`conditionaltype` and `tradingstatusflg` exclude halted and suspended trading, which the legacy
exchange codes -2 and -1 recorded. These restrictions define the package's CIZ sample. The code
below inspects the CRSP tables behind them.

### Share codes

In the legacy share code, the first digit `1` denotes ordinary common shares; the second digit,
`0` or `1`, denotes securities that "have not been further defined" or "need not be further
defined". CRSP's mapping table splits the share code into five flags: `ShareType`, `SecurityType`,
`SecuritySubType`, `USIncFlg` and `IssuerType`.

```julia
@rsubset(siz_to_ciz, :sizitemname == "SHRCD")
unique(@rsubset(siz_to_ciz, :sizitemname == "SHRCD"), :cizitemname)
```
```
5×14 DataFrame
 Row │ sizfilename  sizcolposition  sizcolmapseq  sizitemname  sizitemdesc                        cizfilenam ⋯
     │ String?      Int16?          Int16?        String?      String?                            String?    ⋯
─────┼────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ SFZ_AGG_ANN              27             1  SHRCD        Share Type (Com, ADRs, SBIs, etc…  StkAnnSecu ⋯
   2 │ SFZ_AGG_ANN              27             2  SHRCD        Security Type (Fund, Equity, Uni…  StkAnnSecu
   3 │ SFZ_AGG_ANN              27             3  SHRCD        Security Sub-Type (Com, ETN, ETF…  StkAnnSecu
   4 │ SFZ_AGG_ANN              27             4  SHRCD        US Incorporation Flag (Y/N/X)      StkAnnSecu
   5 │ SFZ_AGG_ANN              27             5  SHRCD        Issuer Type (Corp, LTD, REIT, et…  StkAnnSecu ⋯
                                                                                             9 columns omitted
```

The values of `ShareType`, from the `metaFlagInfo` table:

```julia
@rsubset(flag_info, contains(:flagtypedesc, r"share.*type"i))
```
```
9×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc              flagdesc                         flagdef               ⋯
     │ String?   String?    String?                   String?                          String?               ⋯
─────┼────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ S4        AD         Share Type                American Depositary Receipt      AD     American Depos ⋯
   2 │ S4        CE         Share Type                Certificate                      CE     Certificate
   3 │ S4        N/A        Share Type                Not Applicable                   N/A    Not Applicable
   4 │ S4        NS         Share Type                No special share type specified  NS     No special sha
   5 │ S4        SB         Share Type                Shares of Beneficial Interest    SB     Shares of Bene ⋯
   6 │ S4        UG         Share Type                Units General                    UG     Units General
   7 │ SD        EVS        Share Change Source Type  Split/Dividend Event             EVS  Split/Dividend E
   8 │ SD        NC         Share Change Source Type  Name Change                      NC   Name Change
   9 │ SD        OBS        Share Change Source Type  Observation From Source          OBS  Observation From ⋯
                                                                                             3 columns omitted
```

Cross-tabulation of the legacy share codes 10 and 11 with the five flags:

```julia
flags = [:sharetype, :securitytype, :securitysubtype, :usincflg, :issuertype]
@p outerjoin(
    unique(select(stock_names, :permno, :shrcd)),
    unique(select(stock_info_hist, :permno, flags...)),
    on = :permno) |>
    @rsubset(__, :shrcd ∈ [10, 11]) |>
    groupby(__, [:shrcd; flags]) |>
    combine(__, nrow) |>
    sort(__, :nrow, rev = true)
```
```
31×7 DataFrame
 Row │ shrcd   sharetype  securitytype  securitysubtype  usincflg  issuertype  nrow
     │ Int16?  String?    String?       String?          String?   String?     Int64
─────┼───────────────────────────────────────────────────────────────────────────────
   1 │     11  NS         EQTY          COM              Y         CORP        18428
   2 │     11  N/A        N/A           UNK              N         CORP        14636
   3 │     10  NS         EQTY          COM              Y         ACOR         8708
   4 │     10  N/A        N/A           UNK              N         ACOR         8316
   5 │     10  NS         EQTY          COM              Y         CORP          376
   6 │     11  NS         EQTY          COM              Y         ACOR          375
   7 │     10  N/A        N/A           UNK              N         CORP          337
   8 │     11  NS         EQTY          COM              N         CORP          280
  ⋮  │   ⋮         ⋮           ⋮               ⋮            ⋮          ⋮         ⋮
  25 │     11  SB         EQTY          COM              Y         ACOR            3
  26 │     11  CE         EQTY          COM              Y         CORP            2
  27 │     11  N/A        N/A           UNK              Y         REIT            2
  28 │     11  SB         EQTY          COM              N         CORP            1
  29 │     10  NS         EQTY          COM              N         CORP            1
  30 │     11  SB         FUND          CEF              Y         ACOR            1
  31 │     10  UG         EQTY          COM              Y         CORP            1
                                                                      16 rows omitted
```

The comparisons in this section join the two tables on `permno` alone, so they can pair a share
code and a flag combination from different periods of the same security (see
[Custom WRDS queries](wrds_advanced.md)); part of the discrepancies they show may come from the
join rather than from the classifications.

The values of each flag:

```julia
import Unicode
casefold(s) = Unicode.normalize(s, casefold=true)
function get_info_flag(flag_name::String)
    innerjoin(flag_info,
        select(unique(
            @rsubset(flag_coverage, casefold(:itemname) == casefold(flag_name)),
            :flagvalue), :flagkey),
        on = :flagkey)
end

get_info_flag("ShareType") |> see
get_info_flag("SecurityType") |> see
get_info_flag("SecuritySubType") |> see
get_info_flag("USIncFlg") |> see
get_info_flag("IssuerType") |> see
```
```
6×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc  flagdesc                         flagdef                                 flagcoverageflg  flagkey
     │ String?   String?    String?       String?                          String?                                 String?          Int32?
─────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ S4        AD         Share Type    American Depositary Receipt      AD     American Depositary Receipt      Y                3030001
   2 │ S4        CE         Share Type    Certificate                      CE     Certificate                      Y                3030009
   3 │ S4        N/A        Share Type    Not Applicable                   N/A    Not Applicable                   Y                3030025
   4 │ S4        NS         Share Type    No special share type specified  NS     No special share type specified  Y                3030029
   5 │ S4        SB         Share Type    Shares of Beneficial Interest    SB     Shares of Beneficial Interest    Y                3030049
   6 │ S4        UG         Share Type    Units General                    UG     Units General                    Y                3030057
4×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc   flagdesc        flagdef                flagcoverageflg  flagkey
     │ String?   String?    String?        String?         String?                String?          Int32?
─────┼─────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ S3        DERV       Security Type  Derivative      DERV   Derivative      Y                2990005
   2 │ S3        EQTY       Security Type  Equity          EQTY   Equity          Y                2990009
   3 │ S3        FUND       Security Type  Fund            FUND   Fund            Y                2990013
   4 │ S3        N/A        Security Type  Not Applicable  N/A    Not Applicable  Y                2990017
5×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc       flagdesc                flagdef                        flagcoverageflg  flagkey
     │ String?   String?    String?            String?                 String?                        String?          Int32?
─────┼─────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ S2        ATR        Security Sub-Type  Americus Trust          ATR    Americus Trust          Y                2950001
   2 │ S2        CEF        Security Sub-Type  Closed End Fund         CEF    Closed End Fund         Y                2950005
   3 │ S2        COM        Security Sub-Type  Common                  COM    Common                  Y                2950017
   4 │ S2        ETF        Security Sub-Type  Exchange Traded Fund    ETF    Exchange Traded Fund    Y                2950025
   5 │ S2        UNK        Security Sub-Type  Unknown or Unspecified  UNK    Unknown or Unspecified  Y                2950061
2×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc             flagdesc  flagdef                                                              flagcoverageflg  flagkey
     │ String?   String?    String?                  String?   String?                                                              String?          Int32?
─────┼───────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ YX        N          Yes No Unavailable Flag  No        No - The flag is false - See Item Info file for more details on use  Y                3430001
   2 │ YX        Y          Yes No Unavailable Flag  Yes       Yes- The flag is true - See Item Info file for more details on use   Y                3430009
3×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc  flagdesc             flagdef                     flagcoverageflg  flagkey
     │ String?   String?    String?       String?              String?                     String?          Int32?
─────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ IT        ACOR       Issuer Type   Assumed Corporation  ACOR   Assumed Corporation  Y                2430001
   2 │ IT        CORP       Issuer Type   Corporation          CORP   Corporation          Y                2430005
   3 │ IT        REIT       Issuer Type   REIT                 REIT   REIT                 Y                2430037
```

The same cross-tabulation, restricted to the flag values of common shares:

```julia
stock_info_hist_subset = @rsubset(stock_info_hist,
    :sharetype ∈ ["NS", "N/A"], :securitytype == "EQTY",
    :securitysubtype == "COM", :issuertype ∈ ["ACOR", "CORP"], :usincflg == "Y")
@p outerjoin(
    unique(select(stock_names, :permno, :shrcd)),
    unique(select(stock_info_hist_subset, :permno, flags...)),
    on = :permno) |>
    groupby(__, [:shrcd; flags]) |>
    combine(__, nrow) |>
    sort(__, :nrow, rev = true)
```
```
48×7 DataFrame
 Row │ shrcd   sharetype  securitytype  securitysubtype  usincflg  issuertype  nrow
     │ Int16?  String?    String?       String?          String?   String?     Int64
─────┼───────────────────────────────────────────────────────────────────────────────
   1 │     11  NS         EQTY          COM              Y         CORP        18428
   2 │     10  NS         EQTY          COM              Y         ACOR         8708
   3 │     73  missing    missing       missing          missing   missing      5688
   4 │     12  missing    missing       missing          missing   missing      2595
   5 │     31  missing    missing       missing          missing   missing      1279
   6 │     14  missing    missing       missing          missing   missing       729
   7 │     44  missing    missing       missing          missing   missing       579
   8 │     18  missing    missing       missing          missing   missing       453
  ⋮  │   ⋮         ⋮           ⋮               ⋮            ⋮          ⋮         ⋮
  42 │     81  NS         EQTY          COM              Y         CORP            2
  43 │     42  NS         EQTY          COM              Y         CORP            1
  44 │     12  NS         EQTY          COM              Y         ACOR            1
  45 │     44  NS         EQTY          COM              Y         CORP            1
  46 │     71  NS         EQTY          COM              Y         ACOR            1
  47 │     20  missing    missing       missing          missing   missing         1
  48 │     81  missing    missing       missing          missing   missing         1
                                                                      33 rows omitted
```

CRSP's [cross reference guide](https://www.crsp.org/wp-content/uploads/guides/CRSP_Cross_Reference_Guide_1.0_to_2.0.pdf)
and its [share code mapping table](https://www.crsp.org/wp-content/uploads/ShareCode.html) give
the correspondence. The package's default filter is stricter than the one above: it keeps
`sharetype == "NS"` only, and adds the exchange and trading-status conditions.

### Exchanges

The legacy filter keeps exchange codes 1, 2 and 3 (NYSE, AMEX and Nasdaq). In CIZ, the primary
exchange `primaryexch` takes the values `N`, `A` and `Q`:

```julia
stock_info_hist_subset = @rsubset(stock_info_hist,
    :primaryexch ∈ ["N", "A", "Q"])
@p innerjoin(stock_names, select(stock_info_hist_subset, :permno, :primaryexch),
             on = :permno) |>
    unique(__, [:exchcd, :primaryexch]) |>
    select(__, :exchcd, :primaryexch) |>
    sort(__, [:exchcd, :primaryexch])
```
```
49×2 DataFrame
 Row │ exchcd  primaryexch
     │ Int16?  String?
─────┼─────────────────────
   1 │     -2  A
   2 │     -2  N
   3 │     -2  Q
   4 │     -1  A
   5 │     -1  N
   6 │     -1  Q
   7 │      0  A
   8 │      0  N
  ⋮  │   ⋮          ⋮
  43 │     31  Q
  44 │     32  A
  45 │     32  N
  46 │     32  Q
  47 │     33  A
  48 │     33  N
  49 │     33  Q
            34 rows omitted
```

Halted and suspended trading are excluded with `conditionaltype` and `tradingstatusflg`:

```julia
stock_info_hist_subset = @rsubset(stock_info_hist,
    :primaryexch ∈ ["N", "A", "Q"], :conditionaltype == "RW",
    :tradingstatusflg == "A")
get_info_flag("conditionaltype") |> see
get_info_flag("TradingStatusFlg") |> see
```
```
5×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc      flagdesc                 flagdef                         flagcoverageflg  flagkey
     │ String?   String?    String?           String?                  String?                         String?          Int32?
─────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ CT        N/A        Conditional Type  Not Applicable           N/A    Not Applicable           Y                1670013
   2 │ CT        NT         Conditional Type  Not Tracked              NT     Not Tracked              Y                1670021
   3 │ CT        NW         Conditional Type  Non-Leading When Issued  NW     Non-Leading When Issued  Y                1670025
   4 │ CT        RW         Conditional Type  Regular Way              RW     Regular Way              Y                1670029
   5 │ CT        WI         Conditional Type  When Issued              WI     When Issued              Y                1670031
5×7 DataFrame
 Row │ flagtype  flagvalue  flagtypedesc    flagdesc                flagdef                        flagcoverageflg  flagkey
     │ String?   String?    String?         String?                 String?                        String?          Int32?
─────┼──────────────────────────────────────────────────────────────────────────────────────────────────────────────────────
   1 │ TS        A          Trading Status  Active                  A      Active                  Y                3230005
   2 │ TS        D          Trading Status  Delisted                D      Delisted                Y                3230009
   3 │ TS        H          Trading Status  Halted                  H      Halted                  Y                3230013
   4 │ TS        S          Trading Status  Suspended               S      Suspended               Y                3230029
   5 │ TS        X          Trading Status  Unknown or Unavailable  X      Unknown or Unavailable  Y                3230033
```

## Delisting returns

The two formats store, name and *define* the delisting return differently. Code ported from SIZ
to CIZ by renaming columns can therefore change results without an error.

| | SIZ (CRSP 1.0) | CIZ (CRSP 2.0) |
|:---|:---|:---|
| Monthly table | `crsp.msf` | `crsp.msf_v2` |
| Delisting data | separate `crsp.msedelist` | folded into the main series, plus `crsp.stkdelists` |
| Delisting return field | `dlret` | `delret` |
| **What that field means** | delisting return or partial-month trading return | **within-month event return** |
| Return in the delisting month | `ret` often missing | `mthret` can be missing |
| How to combine | compound: `(1 + coalesce(ret, 0)) * (1 + dlret) - 1` | already combined for `A`/`P`; compound for `G` |
| Delisting code | one numeric `dlstcd` (100-591) | `delactiontype`, `delreasontype`, `delstatustype`, `delpaymenttype` |
| Completeness flags | none | `mthdelflg`, `mthretflg` |
| Return methodology | month-to-month, dividends reinvested at month end | compounded daily, dividends reinvested at ex-date |
| Package entry point | `import_MSF` + `build_MSF!` → `ret_adj` | `import_MSF_v2` + `build_MSF_v2!` → `mthret_adj` |

In CIZ, leave `A` and `P` months alone because CRSP has included the event return.
For `G` months, `build_MSF_v2!` compounds the known event return into `mthret`.
That valuation can arrive after month-end.

In SIZ, `build_MSF!` compounds reported `dlret` with `ret`, treating missing `ret`
as zero. Monthly `dlret` can itself be a partial-month trading return. To check for
this case, request `variables=["dlstdt", "dlpdt", "dlamt"]` and inspect nonzero
`dlamt` with `dlpdt <= dlstdt`. See the [CRSP data descriptions, p. 32](https://wrds-www.wharton.upenn.edu/documents/396/CRSP_US_Stock_Indices_Data_Descriptions.pdf#page=32).

On 2000-2001 (validated in December 2026), compounded SIZ returns reproduce the CIZ `mthret_adj`
on 188 of 212 delisting months, against 6 for replacing `ret` with `dlret` (the convention
`build_MSF!` used before v0.6).

### Worked example: Lehman Brothers, September 2008

Values as presented in a WRDS webinar on the CIZ format; the delisting date is 2008-09-17.

| | source | value |
|:---|:---|---:|
| SIZ monthly return | `crsp.msf.ret` | missing |
| SIZ monthly delisting return | `crsp.msedelist.dlret` | -0.996768 |
| SIZ daily delisting return | `crsp.dsedelist.dlret` | -0.600000 |
| CIZ monthly return | `crsp.msf_v2.mthret` | -0.996768 |

With `ret` missing, the package uses SIZ monthly `dlret` alone. In this example it
agrees with CIZ `mthret`. A missing monthly return does not establish whether the stock traded.
The SIZ *daily* `dlret` is the event return, which is what CIZ `delret` corresponds to. Across all
delisting months matched between the two formats (WRDS data retrieved in August 2026), SIZ
`msedelist.dlret` equals CIZ `mthret` in 85.5% of 17,666 `A` months and 94.0% of 7,362 `P` months,
but equals CIZ `stkdelists.delret` in only 25.4% of 25,736 months. They are different quantities.

### Matching the legacy results

```julia
dr = (Date("2000-01-01"), Date("2002-01-01"))

df_siz = import_MSF(wrds_conn; date_range = dr)
build_MSF!(df_siz)                     # adds :ret_adj

df_ciz = import_MSF_v2(wrds_conn; date_range = dr)
build_MSF_v2!(df_ciz; logging_level = :info)  # adds mthret_adj, mthret_adj_src
combine(groupby(df_ciz, :mthret_adj_src), nrow)
```
```
5×2 DataFrame
 Row │ mthret_adj_src  nrow
     │ Symbol          Int64
─────┼────────────────────────
   1 │ crsp            151315
   2 │ imputed            130
   3 │ unavailable         14
   4 │ delret               5
   5 │ partial              3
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

The default, -0.30, follows Shumway, T. (1997), "The Delisting Bias in CRSP Data," *Journal of
Finance* 52(1), 327–340. Another value can be substituted, for example -0.55, the estimate of
Shumway, T. and V. A. Warther (1999), "The Delisting Bias in CRSP's Nasdaq Data and Its
Implications for the Size Effect," *Journal of Finance* 54(6), 2361–2379, for Nasdaq stocks:

```julia
build_MSF_v2!(df_ciz; missing_delisting_return = -0.55)
```

Differences between the two versions, by treatment of the delisting return:

```julia
using Statistics
cmp = innerjoin(
    select(df_siz, :permno, :datem, :ret_adj),
    select(df_ciz, :permno, :datem, :mthret_adj, :mthret_adj_src),
    on = [:permno, :datem])

combine(groupby(cmp, :mthret_adj_src),
    nrow => :n,
    [:ret_adj, :mthret_adj] =>
        ((a, b) -> mean(abs.(skipmissing(a .- b)))) => :mean_abs_diff)
```
```
3×3 DataFrame
 Row │ mthret_adj_src  n       mean_abs_diff
     │ Symbol          Int64   Float64
─────┼───────────────────────────────────────
   1 │ crsp            149964    0.000165528
   2 │ imputed              7    0.243834
   3 │ unavailable          1    0.222666
```

The two versions are **not** expected to agree exactly even outside delisting months. CIZ compounds
daily returns with dividends reinvested at the ex-date, while SIZ uses a month-to-month holding
period with month-end reinvestment. CRSP's comparison over 1926-2024, presented in a WRDS webinar
on the CIZ format, puts the median absolute difference at 0.00% across 5.15 million observations, and exactly 0.00% on non-distribution months
without trading gaps, but a 25.92% mean on the 3,648 months flagged `mthretflg == "GP"`. Small
differences arise from CRSP's methodology, not from the package.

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
are not. Matching on the reason alone would misclassify 18,245 events (event counts in
`crsp.stkdelists`, WRDS data retrieved in August 2026).

The correspondence was derived by joining `crsp.stkdelists` to the legacy `crsp.msedelist` on
`(permno, dlstdt)`: every `dlstcd` maps to a `(delactiontype, delreasontype)` pair with 0% or 100%
purity.
