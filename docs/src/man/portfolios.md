# Portfolio returns

[`calculate_portfolio_returns`](@ref) turns a panel of stock returns into one portfolio return per
date, equal- or value-weighted, optionally within groups such as size or industry. It returns a
`DataFrame` with the date column, the group columns and `port_ret`.

```@setup port
using FinanceRoutines, DataFrames, Dates, PeriodicalDates
```

## Example panel

Four stocks over four months. Returns are decimals; `mktcap` is the market value at the end of each
month (any unit, only the ratios matter). Stock 10003 has no return in March.

```@example port
using FinanceRoutines, DataFrames, Dates, PeriodicalDates

df = DataFrame(
    permno = repeat([10001, 10002, 10003, 10004], inner = 4),
    datem  = repeat(MonthlyDate(2024, 1) .+ Month.(0:3), outer = 4),
    ret    = [ 0.02, -0.01,  0.03,    0.01,
               0.05,  0.00, -0.02,    0.04,
              -0.03,  0.08,  missing, 0.10,
               0.01,  0.12, -0.05,    0.06],
    mktcap = [900.0, 890, 917, 926,  600, 600, 588, 612,
              50, 54, 54, 59,  40, 45, 43, 45],
)
first(df, 5)
```

A value-weighted return for month ``t`` should weight each stock by its market value at the *start*
of the month, that is, at the end of month ``t-1``. Weighting by the same month's `mktcap` uses the
month's own price change: stocks that went up get more weight, and the portfolio return is biased
upward. Lag the market cap within each stock first:

```@example port
sort!(df, [:permno, :datem])
lag(m) = [missing; m[1:end-1]]
transform!(groupby(df, :permno), :mktcap => lag => :lag_mktcap)
first(df, 5)
```

This shifts by one row, so it is a one-month lag only if each stock has no gaps in its months.
With gaps, join on `datem + Month(1)` instead.


## Equal and value weights

`weighting = :equal` averages the returns available on each date:

```@example port
calculate_portfolio_returns(df, :ret, :datem; weighting = :equal)
```

In March the average is over three stocks: a `missing` return (or `NaN`, `Inf`) drops out of the
average rather than counting as zero.

`weighting = :value` is the default, and it needs `weight_col`. Without it the function throws an
`ArgumentError`:

```@example port
calculate_portfolio_returns(df, :ret, :datem;
                            weighting = :value, weight_col = :lag_mktcap)
```

January is `missing`: no stock has a lagged market cap in the first month of the sample. A stock
also drops out when its weight is `missing`, zero or negative, so a newly listed stock enters
value-weighted portfolios in its second month. When no stock on a date has both a finite return and
a positive weight, `port_ret` is `missing`, never `NaN`.


## Returns by portfolio

`groups` takes a column name or a vector of names; the function returns one row per date and group.
Here the two large stocks and the two small ones:

```@example port
df.size = ifelse.(df.permno .<= 10002, "large", "small")
g = calculate_portfolio_returns(df, :ret, :datem;
    weighting = :value, weight_col = :lag_mktcap, groups = :size)
```

The result is long. `unstack` puts each group in its own column:

```@example port
unstack(g, :datem, :size, :port_ret)
```

The groups must be known at the start of the period too. Sort stocks into size groups on the lagged
market cap, not on the current one.


## Value-weighted portfolios from CRSP

This needs a WRDS account (see [Getting started](getting_started.md)), so the code below is not
run when this site is built.

`import_MSF_v2` returns `mthcap`, CRSP's market cap at the end of the month, and `mthprevcap`, its
value at the end of the previous month. `mthprevcap` is the start-of-month weight, with no lag to
compute. [`build_MSF_v2!`](@ref) adds `mthret_adj`, the return with delisting returns included
where CRSP reports or the package imputes one (see [CRSP and Compustat](wrds_guide.md)). The
adjustment can remain incomplete: `mthret_adj_src` marks months with a partial (`:partial`) or
unavailable (`:unavailable`) delisting return.

```julia
using FinanceRoutines, DataFrames, DataFramesMeta, DataPipes, Dates, Statistics

wrds_conn = open_wrds_pg()
date_range = (Date("2000-01-01"), Date("2024-12-31"))
msf = import_MSF_v2(wrds_conn; date_range)
build_MSF_v2!(msf)

# Value-weighted return of the selected CRSP common stocks
vw = calculate_portfolio_returns(msf, :mthret_adj, :datem;
    weighting = :value, weight_col = :mthprevcap)

# size terciles, formed each month on the start-of-month market cap
tercile(c) = (q = quantile(c, [1/3, 2/3]); 1 .+ (c .> q[1]) .+ (c .> q[2]))
size_vw = @p msf |>
    dropmissing(__, :mthprevcap) |>
    groupby(__, :datem) |>
    @transform(__, :size_tercile = tercile(:mthprevcap)) |>
    calculate_portfolio_returns(__, :mthret_adj, :datem;
        weighting = :value, weight_col = :mthprevcap, groups = :size_tercile) |>
    sort(__, [:datem, :size_tercile])  # combine keeps first-appearance order
```

DataFramesMeta (`@transform`) and DataPipes (`@p`) are not dependencies of `FinanceRoutines.jl`:
add them to your own environment to run this code.

The legacy SIZ files work the same way: `build_MSF!` adds `l1m_mktcap`, the market cap one month
earlier, to use as `weight_col`.
