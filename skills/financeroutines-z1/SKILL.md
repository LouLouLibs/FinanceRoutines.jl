---
name: financeroutines-z1
description: Use FinanceRoutines.jl for the Federal Reserve's Z.1 Financial Accounts of the United States (flow of funds) in Julia - download a release (current or archived), search series by description, and import sector balance sheets, flows and holdings (household net worth, corporate equities by holder, nonfinancial corporate balance sheet) as tidy DataFrames with units and descriptions. Use when Julia code calls z1_release, import_Z1, z1_search or z1_metadata, or when a Julia task needs flow of funds or Financial Accounts data.
license: MIT
compatibility: Julia 1.10 or later; FinanceRoutines 0.7.0 or later. Needs internet access to download a release (about 8 MB), but no account.
---

# FinanceRoutines.jl: Z.1 Financial Accounts (flow of funds)

For CRSP, Compustat and factors, see the `financeroutines` skill; for yield curves, `financeroutines-yields`.

The package is in the LouLouLibs registry, not in General:

```julia
using Pkg
pkg"registry add https://github.com/LouLouLibs/loulouJL.git"
Pkg.add("FinanceRoutines")
```

## Workflow

```julia
using FinanceRoutines, DataFrames, Dates

z1 = z1_release()                                   # current release; read once, reuse
z1_search(z1, "households and nonprofit organizations; net worth")   # find codes
z1_search(z1, "corporate equities"; prefix="LM", frequency=:quarterly)
meta = z1_metadata(z1)                              # one row per code: description, units, tables

df = import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"])          # long
w  = import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"]; format=:wide)
hh = import_Z1(z1, :household_balance_sheet; format=:wide)   # curated set; z1_curated_sets() lists them
a  = import_Z1(z1, "FU103164105.A")                          # annual: datey::Int
```

Long output: `series` (full code with `.Q`/`.A`), `name`, `dateq::QuarterlyDate` (or `datey::Int`), `value::Union{Missing,Float64}`. Wide output: the date column, then one column per series in request order.

## Reproducibility

Every release revises history. Save the release, or pin it, and record which one you used:

```julia
z1 = z1_release(Date(2026, 9, 11); dir="data/z1")   # archived release, saved as data/z1/z1_20260911.zip
z1 = z1_release("data/z1/z1_20260911.zip")          # offline, same vintage
z1 = z1_release(; dir="data/z1")                    # current release, saved as data/z1/z1_<quarter>.zip
DataFrames.metadata(df)                             # source, release, reference_quarter
```

Download once per session: open one `Z1Release` and pass it to every call, rather than calling `import_Z1(series)` repeatedly (each such call downloads the release again).

## Common mistakes

**Units differ, and the prefix does not tell you.** Most series are millions of dollars, but some are percentages, including some `FL` series (`FL152090006`, net worth as a percent of disposable income). Read `unit`, `scale`, `measure` and `units` in `z1_metadata(z1)` before combining series.

**`FA` vs `FU` flows.** `FA` is a seasonally adjusted annual rate (about four times a quarter's flow); `FU` is the unadjusted quarterly amount. Do not mix them, and do not sum `FA` values over quarters to get a year.

**Levels vs flows.** `FL`/`LM` are end-of-period amounts outstanding; `FU`/`FA` are transactions during the period; `FR` are revaluations. The change in a level is not the flow.

**One frequency per call.** Mixing `.A` and `.Q` codes raises an error. Read them in separate calls. A code with no suffix is read quarterly unless `frequency=:annual`.

**Households include nonprofits.** Sector `15` is households *and* nonprofit organizations.

**Codes change between releases.** An unknown code raises an error: search with `z1_search`, and check the description of any code taken from an older paper or release. Older releases lack some codes; with curated sets pass `allow_missing=true`.

**Early quarterly data are annual.** From 1945 to 1951 only fourth quarters exist; every quarter from 1952.

**Revised history.** A release holds revised data, not what was known at the time. For forecasting, use the release that was current at each date.

**-999 is a value.** `ND` is the only missing marker; do not treat -999 or -9999 as missing.

## Documentation

Docstrings: `?import_Z1` in the REPL. Guide: <https://louloulibs.github.io/FinanceRoutines.jl/>; its source is `docs/src/man/z1.md` in the installed package, `pkgdir(FinanceRoutines)`.
