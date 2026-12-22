# Custom WRDS queries

The imports cover the common datasets. For anything else, run your own SQL on the same connection
with [LibPQ.jl](https://github.com/iamed2/LibPQ.jl), which `FinanceRoutines.jl` already uses, and
turn the result into a `DataFrame`. This page collects examples; open an
[issue](https://github.com/LouLouLibs/FinanceRoutines.jl/issues) to add one. The code needs a WRDS
account and is not run when this site is built.

The examples start from this preamble. They use [DataPipes.jl](https://github.com/JuliaAPlavin/DataPipes.jl)
and [BazerData.jl](https://github.com/LouLouLibs/BazerData.jl) (for `tabulate`). DataPipes.jl is not
a dependency of the package, and BazerData.jl is one but is not re-exported: add both to the active
Julia environment.

```julia
using FinanceRoutines
using DataFrames, DataPipes, Dates
import LibPQ

using BazerData
wrds_conn = open_wrds_pg();
```

## Table and column metadata

The `information_schema` lists the columns of every table:

```julia
postgre_query_columns = """
    SELECT *
        FROM information_schema.columns
    WHERE table_schema = 'crsp'
      AND table_name   = 'stksecurityinfohist';
"""
secinfo_columns = @p LibPQ.execute(wrds_conn, postgre_query_columns) |>
    DataFrame |> __.column_name |> sort
```

and the tables of a schema, here CRSP's `meta` tables:

```julia
postgre_query = """
SELECT table_name, table_schema, table_type
    FROM information_schema.tables
    WHERE table_name LIKE 'meta%' AND table_schema = 'crsp'
"""
LibPQ.execute(wrds_conn, postgre_query) |> DataFrame
```

## Monthly returns of companies found by name

Security names live in `crsp.stksecurityinfohist`, one row per period in which a security's
description did not change. A security has several such rows over its life (Apple Computer became
Apple Inc. in 2007), so join on `permno` **and** on the date falling inside the row's validity
interval. Joining on `permno` alone repeats every month once per name the security ever had.

```julia
postgre_query = """
SELECT msf.cusip, msf.permno, msf.mthcaldt, msf.mthprc, msf.mthret,
       msf.mthvol, msf.shrout, msf.siccd, stkinfo.issuernm
FROM crsp.msf_v2 AS msf
INNER JOIN crsp.stksecurityinfohist AS stkinfo
   ON msf.permno = stkinfo.permno
  AND msf.mthcaldt BETWEEN stkinfo.secinfostartdt AND stkinfo.secinfoenddt
WHERE stkinfo.issuernm ~ '^(APPLE|TESLA)'
  AND msf.mthcaldt >= '2010-01-01'
  AND msf.mthcaldt <= '2019-12-31';
"""

df_msf = LibPQ.execute(wrds_conn, postgre_query) |> DataFrame
tabulate(df_msf, [:permno, :issuernm])
```

Each security-month appears once, under the name it had that month. The pattern matches any issuer
whose name starts with APPLE or TESLA, so it also finds unrelated companies (Apple Hospitality
REIT): filter on `permno` once you know the ones you want.

[`import_MSF_v2`](@ref) applies the same date-interval join, and checks that it does not duplicate
any month.
