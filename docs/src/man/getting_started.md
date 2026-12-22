# Getting started

## Install

`FinanceRoutines.jl` is in the [`loulouJL`](https://github.com/LouLouLibs/loulouJL) registry. Add the
registry once, then the package:

```
pkg> registry add https://github.com/LouLouLibs/loulouJL
pkg> add FinanceRoutines
```

Or, without the registry, the development version:

```julia
using Pkg
Pkg.add(url = "https://github.com/LouLouLibs/FinanceRoutines.jl", rev = "main")
```

It needs Julia 1.10 or later.


## Data sources

| Source | Functions | Access |
|:---|:---|:---|
| CRSP stock files | [`import_MSF_v2`](@ref), [`import_DSF_v2`](@ref), [`import_MSF`](@ref), [`import_DSF`](@ref), [`build_MSF_v2!`](@ref) | WRDS account |
| Compustat | [`import_Funda`](@ref), [`build_Funda!`](@ref) | WRDS account |
| CRSP-Compustat link | [`import_ccm_link`](@ref), [`add_permno_to_funda`](@ref), [`add_gvkey_to_msf`](@ref) | WRDS account |
| Fama-French factors | [`import_FF3`](@ref), [`import_FF5`](@ref), [`import_FF_momentum`](@ref) | public |
| Treasury yield curve | [`import_gsw_parameters`](@ref) and the `gsw_*` functions | public |
| Financial Accounts (Z.1) | [`z1_release`](@ref), [`import_Z1`](@ref), [`z1_search`](@ref), [`z1_metadata`](@ref) | public |

The public sources download from Kenneth French's website and the Federal Reserve. WRDS data need a
subscription through your institution.


## Connecting to WRDS

WRDS uses two-factor authentication: every new connection sends a Duo push to your phone. Open one
connection and reuse it for all your queries.

```julia
using FinanceRoutines

wrds_conn = open_wrds_pg()        # asks for your username and password
msf = import_MSF_v2(wrds_conn)
funda = import_Funda(wrds_conn)
```

To avoid typing them, keep the credentials in environment variables (for example in a `.env` file
that is not under version control) and pass them:

```julia
wrds_conn = open_wrds_pg(ENV["WRDS_USERNAME"], ENV["WRDS_PWD"])
```

`with_wrds_connection` opens a connection, runs your code and closes it, even after an error:

```julia
user, password = ENV["WRDS_USERNAME"], ENV["WRDS_PWD"]
msf, funda = with_wrds_connection(; user, password) do conn
    import_MSF_v2(conn), import_Funda(conn)
end
```

Every import also has a form without a connection (`import_MSF_v2(; user, password)`), which opens
and closes one for that call: convenient once, but each call sends a Duo push.

Repeated failed logins can lock your WRDS account, and the package does not retry. If a connection
fails, check the Duo prompt and your credentials before trying again.


## Conventions

**Dates.** The package uses the following date columns. WRDS imports also retain
source-specific date columns.

| Column | Type | Interpretation |
|:---|:---|:---|
| `date` | `Date` | daily factors, Treasury yield curve, legacy CRSP files (SIZ) |
| `mthcaldt`, `dlycaldt` | `Date` | CRSP CIZ monthly and daily observation dates |
| `datem` | `MonthlyDate` | calendar month: CRSP monthly files, monthly factors |
| `dateq` | `QuarterlyDate` | calendar quarter: quarterly Z.1 series |
| `datey` | `Int` | calendar year: annual factors, annual Z.1 series, `build_Funda!` |
| `datadate` | `Date` | Compustat fiscal period end |

`build_Funda!` sets `datey = year(datadate)` and keeps the last observation for each `gvkey` and
`datey`. Use `fyear` for Compustat's fiscal-year designation.

`MonthlyDate` and `QuarterlyDate` come from [PeriodicalDates.jl](https://github.com/matthieugomez/PeriodicalDates.jl).
They let you join monthly data from different sources without worrying about the day of the month.

**Date ranges.** Every `date_range` keyword takes a tuple of two `Date`s. A reversed range is swapped
with a warning.

**Units.** Values are returned in the units of the source, and the guides say which: Fama-French
returns are in percent, GSW yields in percent and returns as decimals, Z.1 levels mostly in
millions of dollars (each series' unit is in `z1_metadata`).

**Missing values** are `missing`. The sources' own markers (`-99.99` in French's files, `-999.99` in
the Fed's, `ND` in Z.1) are converted when the file is read.

**Progress messages.** `import_MSF_v2`, `import_DSF`, `import_DSF_v2` and the build functions
accept `logging_level = :none`, `:info` or `:debug`.

**Working offline.** The public downloads can read a copy on disk instead: `path = "..."` for
`import_FF3`, `import_FF5`, `import_FF_momentum` and `import_gsw_parameters`. For the Z.1
Financial Accounts, pass the path of a saved zip file to `z1_release`; `dir = "..."` keeps a copy
of a downloaded release (see [Z.1 Financial Accounts](z1.md)).

**Packages used in the examples.** The guides load packages such as `DataFrames`, `Dates` and
`PeriodicalDates` directly. Add every package an example loads with `using` to the active
environment, including packages that `FinanceRoutines.jl` itself depends on.


## Citing the data

Cite the data you use, not only this package:

- CRSP and Compustat: as your WRDS subscription requires.
- Fama-French factors: Fama, E. F. and K. R. French (1993, 2015) and the
  [Data Library](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html).
- Treasury yield curve: Gürkaynak, R. S., B. Sack and J. H. Wright (2007), "The U.S. Treasury yield
  curve: 1961 to the present," *Journal of Monetary Economics* 54(8).
- Financial Accounts: Board of Governors of the Federal Reserve System, *Financial Accounts of the
  United States*, release Z.1, with the release date you used.

For replication, record the data provider, file or table name, retrieval or release date, sample
period, and any filters or adjustments applied. Retain the source files when the provider revises
historical observations.


## Other resources

- Ian D. Gow and Tony Ding, [*Empirical Research in Accounting: Tools and Methods*](https://iangow.github.io/far_book/)
- Andrew Y. Chen and Tom Zimmermann, [*Open Source Cross-Sectional Asset Pricing*](https://www.openassetpricing.com/code/)
- Christoph Scheuch, Stefan Voigt and Patrick Weiss, [*Tidy Finance*](https://www.tidy-finance.org/)
