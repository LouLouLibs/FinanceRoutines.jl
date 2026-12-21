# Data diagnostics

[`diagnose`](@ref) reports missing values, duplicate keys and selected outliers in a panel: the
share of missing values in each column, duplicate (identifier, date) rows, impossible or extreme
returns, and negative prices. It returns a `Dict` and does not modify the data.

```@setup diag
using FinanceRoutines, DataFrames, Dates, PeriodicalDates
```

## Example panel

The simulated panel contains three securities observed over four months:

```@example diag
using FinanceRoutines, DataFrames, Dates, PeriodicalDates

df = DataFrame(
    permno = [fill(10001, 4); fill(10002, 4); fill(10003, 5)],
    datem  = MonthlyDate(2024, 1) .+
             Month.([0, 1, 2, 3,  0, 1, 2, 3,  0, 1, 2, 2, 3]),
    ret    = [0.02, -0.01, missing, 0.01,  0.05, 25.0, -0.02, 0.04,
              -0.03, 0.08, -1.5, -1.5, 0.10],
    prc    = [41.2, 40.8, missing, 41.2,  12.5, 15.0, 14.7, -15.1,
              8.0, 8.6, 3.1, 3.1, 3.4],
)
```

- 10001 has no return or price in March.
- 10002 has a return of 25.0 in February: 2,500%, most likely a percent typed as a decimal.
- 10002 has a negative price in April. CRSP stores the bid/ask midpoint as a negative price when a
  stock did not trade, so this is a convention, not an error; take `abs` before using it.
- 10003 has its March row twice, with a return of −150%, which is impossible.


## Run the checks

`diagnose` looks for the identifier in `permno` and detects the date, return and price columns by
name. The date column here, `datem`, is not detected:

```@example diag
report = diagnose(df)
report[:columns_checked]
```

Without a date column there is no duplicate check, and the report has no `:duplicate_keys` entry:

```@example diag
haskey(report, :duplicate_keys)
```

Pass the date column by name:

```@example diag
report = diagnose(df; date_col = :datem)
report[:duplicate_keys]
```

One extra row repeats a (permno, date) pair already seen. The suspicious values:

```@example diag
report[:suspicious_values]
```

The −150% return is counted twice because the duplicate row repeats it. The share of missing values
per column:

```@example diag
report[:missing_rates]
```

`diagnose` counts problems but does not say where they are. To find the rows:

```@example diag
# every copy of a repeated key
dups = nonunique(df, [:permno, :datem]; keep = :noduplicates)
extreme = .!ismissing.(df.ret) .& (abs.(df.ret) .> 1)
df[dups .| extreme, :]
```


## What the report contains

| Key | Value |
|:---|:---|
| `:nrow`, `:ncol` | size of the data |
| `:missing_rates` | `Dict` from each column name to its share of `missing` values (0 to 1) |
| `:duplicate_keys` | number of rows whose (identifier, date) pair appeared in an earlier row; only present when both columns are found |
| `:suspicious_values` | `Vector{String}`: counts of returns below −100%, returns above +100%, and negative prices; empty when nothing is found |
| `:columns_checked` | `Dict` with the column used for `:id`, `:date`, `:ret` and `:price`, or `nothing` for a check that was skipped |

Only `missing` counts as missing: `NaN` does not.


## Choosing the columns

Each column keyword takes a name, `:auto` or `nothing`:

| Keyword | Default | `:auto` detects |
|:---|:---|:---|
| `id_col` | `:permno` | `permno`, `gvkey` |
| `date_col` | `:auto` | `date`, `mthcaldt`, `dlycaldt`, `datadate` |
| `ret_col` | `:auto` | `ret`, `mthret`, `dlyret` |
| `price_col` | `:auto` | `prc`, `mthprc`, `dlyprc` |

`nothing` skips the check. A name that is not a column of the data prints a warning and skips the
check. This matters for Compustat data: the default `id_col` is `:permno`, not `:auto`, so pass
`id_col = :gvkey` (or `:auto`), or the duplicate check is skipped with a warning. `datadate` is
detected:

```@example diag
funda = DataFrame(gvkey = ["001004", "001004", "001045"],
                  datadate = Date.(2023, [5, 5, 12], [31, 31, 31]),
                  at = [2771.0, 2771.0, missing])
report = diagnose(funda; id_col = :gvkey)
(report[:duplicate_keys], report[:missing_rates][:at])
```

The return check assumes decimal returns. On returns in percent, such as the Fama-French factors,
every month above 1% counts as "above +100%".


## On CRSP

This needs a WRDS account (see [Getting started](getting_started.md)), so the code below is not
run when this site is built. The CIZ column names are detected:

```julia
using FinanceRoutines, Dates

wrds_conn = open_wrds_pg()
date_range = (Date("2020-01-01"), Date("2022-12-31"))
msf = import_MSF_v2(wrds_conn; date_range)
report = diagnose(msf)            # permno, mthcaldt, mthret, mthprc
report[:suspicious_values]
```
