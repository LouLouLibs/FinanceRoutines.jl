# Treasury yield curve (GSW)

The Federal Reserve Board publishes daily estimates of the Treasury zero-coupon yield curve of
Gürkaynak, Sack and Wright (2007), beginning in June 1961. Each estimate consists of the parameters
of a curve fitted to the prices of Treasury notes and bonds. From these parameters
`FinanceRoutines.jl` computes yields, prices and returns for any maturity and date, as columns of a
`DataFrame`.

```@setup gsw
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

monthyear(d) = Dates.format(d, "u yyyy")
const GSW_SOURCE = "Source: Federal Reserve Board, Gürkaynak–Sack–Wright " *
    "yield curve parameters (feds200628.csv)"

function plot_yields(monthend)
    x = decimal_year.(monthend.date)
    d0, d1 = monthyear(first(monthend.date)), monthyear(last(monthend.date))
    cap = "$(GSW_SOURCE). Month-end observations, $(d0) to $(d1). " *
        "Shaded intervals are NBER recessions."
    figure("gsw_yields"; alt = "Zero-coupon Treasury yields since 1961",
           caption = cap, size = (700, 380)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Zero-coupon Treasury yields",
            subtitle = "Continuously compounded, percent. Each maturity " *
                       "begins at its first publication date.")
        shade_recessions!(ax, mode; from = first(x), to = last(x))
        ys = [monthend[!, Symbol("yield_$(k)y")] for k in (1, 5, 10, 30)]
        for (i, y) in enumerate(ys)
            lines!(ax, x, y; color = colors[i])
        end
        end_labels!(ax, x, ys, ["1 year", "5 years", "10 years", "30 years"],
                    colors)
        year_ticks!(ax, first(x), last(x))
        xlims!(ax, first(x), last(x) + 9); ylims!(ax, 0, nothing)
    end
end

function plot_snapshots(curves)
    cap = "$(GSW_SOURCE). The September 1981 curve ends at 20 years, " *
        "the longest maturity published on that date."
    figure("gsw_snapshots"; alt = "Treasury yield curves on five dates",
           caption = cap, size = (700, 380)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1];
            title = "Treasury zero-coupon yield curves on selected dates",
            subtitle = "Continuously compounded annual yields, percent.",
            xlabel = "Maturity (years)", xticks = [0, 5, 10, 20, 30])
        for (i, (label, c)) in enumerate(curves)
            lines!(ax, c.maturity, c.yield; color = colors[i])
            text!(ax, c.maturity[end], c.yield[end]; text = label,
                color = colors[i], align = (:left, :center), offset = (6, 0),
                fontsize = 12, font = :bold)
        end
        xlims!(ax, 0, 35); ylims!(ax, 0, nothing)
    end
end

function plot_growth(r)
    x = decimal_year.(r.date)
    g1, g10 = r.growth_1y, r.growth_10y
    dollars(v) = "\$" * string(round(v, digits = 1))
    cap = "$(GSW_SOURCE). Returns computed from the fitted zero-coupon " *
        "curve, $(monthyear(first(r.date))) to $(monthyear(last(r.date))). " *
        "Shaded intervals are NBER recessions."
    figure("gsw_growth";
           alt = "Growth of one dollar in 1-year and 10-year zero-coupon bonds",
           caption = cap, size = (700, 380)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1];
            title = "Cumulative returns on constant-maturity Treasury " *
                    "portfolios",
            subtitle = "Initial investment of \$1 at the end of " *
                "$(monthyear(first(r.date))). Monthly rebalancing. " *
                "Logarithmic scale.",
            yscale = log10, yticks = [1, 2, 5, 10, 20, 50],
            ytickformat = v -> "\$" .* tick_number.(v))
        shade_recessions!(ax, mode; from = first(x), to = last(x))
        lines!(ax, x, g1; color = colors[1])
        lines!(ax, x, g10; color = colors[2])
        end_labels!(ax, x, [g1, g10],
            ["1-year  " * dollars(g1[end]), "10-year  " * dollars(g10[end])],
            colors[1:2]; log = true)
        year_ticks!(ax, first(x), last(x))
        xlims!(ax, first(x), last(x) + 9)
    end
end

function plot_drawdown(r)
    x = decimal_year.(r.date)
    dd = 100 .* r.drawdown_10y
    cap = "$(GSW_SOURCE). Month-end observations, " *
        "$(monthyear(first(r.date))) to $(monthyear(last(r.date))). " *
        "Labels mark the two largest drawdowns."
    figure("gsw_drawdown";
           alt = "Drawdowns of the 10-year zero-coupon bond portfolio",
           caption = cap, size = (700, 300)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1];
            title = "Drawdowns of the 10-year Treasury portfolio",
            subtitle = "Percentage decline from the previous peak. " *
                       "Monthly rebalancing.",
            ytickformat = v -> string.(round.(Int, v)) .* "%")
        band!(ax, x, dd, zeros(length(dd)); color = (colors[1], 0.3))
        lines!(ax, x, dd; color = colors[1], linewidth = 1.5)
        for (a, b, side) in ((1977, 1986, :left), (2019, 2100, :right))
            idx = findall(t -> a <= t <= b, x)
            i = idx[argmin(dd[idx])]
            label = string(round(dd[i], digits = 1), "%, ",
                           monthyear(r.date[i]))
            text!(ax, x[i], dd[i]; text = label, align = (side, :top),
                offset = (side == :left ? 6 : -6, 0), color = ink.text,
                fontsize = 12)
        end
        year_ticks!(ax, first(x), last(x))
        xlims!(ax, first(x), last(x) + 1); ylims!(ax, -38, 2)
    end
end
```

## Download the parameters

```@example gsw
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates

published = [:SVENY01, :SVENY05, :SVENY10, :SVENY30]  # the Fed's zero yields
df = import_gsw_parameters(additional_variables = published)
last(select(df, :date, :BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2), 3)
```

Each row is a business day. `BETA0` to `BETA3`, `TAU1` and `TAU2` are the parameters of the
Nelson–Siegel–Svensson curve. Before 1980 the Fed estimates the four-parameter Nelson–Siegel form:
`BETA3` is zero and `TAU2` is missing. Market holidays appear as rows with missing parameters.
`additional_variables` adds other series from the same file; here, the Fed's zero-coupon yields at
1, 5, 10 and 30 years (`SVENY01`, ...).

The file is about 17 MB. To read a saved copy, pass `path`:

```julia
url = "https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv"
download(url, "feds200628.csv")

date_range = (Date("2000-01-01"), Date("2024-12-31"))
df_local = import_gsw_parameters(path = "feds200628.csv",
                                 date_range = date_range,
                                 additional_variables = published)
```


## Yields

`gsw_add_yields!` adds one column per maturity, with continuously compounded yields in percent. The
example below first keeps the last observation of each completed month:

```@example gsw
df.month = MonthlyDate.(df.date)
monthend = combine(groupby(dropmissing(df, :BETA0), :month), last)
filter!(row -> row.month < MonthlyDate(today()), monthend)

gsw_add_yields!(monthend, [1, 5, 10, 30])
select(monthend, :date, :yield_1y, :yield_5y, :yield_10y, :yield_30y) |> last
```

The fitted curve can be evaluated at any maturity on any date. The Fed publishes each maturity
only from the following dates:

| Maturity | First published |
|:---|:---|
| 1 to 7 years | June 14, 1961 |
| 10 years | August 16, 1971 |
| 20 years | July 2, 1981 |
| 30 years | November 25, 1985 |

Before these dates, a computed yield is an extrapolation of the fitted curve. The following code
sets each computed yield to `missing` on dates for which the Fed does not publish that maturity:

```@example gsw
for (k, code) in zip((1, 5, 10, 30), published)
    col = Symbol("yield_$(k)y")
    unpublished = ismissing.(monthend[!, code])
    monthend[!, col] = ifelse.(unpublished, missing, monthend[!, col])
end
nothing # hide
```

Where both are available, the computed yields equal the published yields to the four decimals the
Fed reports.

```@example gsw
plot_yields(monthend) # hide
```


## Yield curves on selected dates

`gsw_curve_snapshot` evaluates the curve of one date at selected maturities:

```@example gsw
dates = [Date(1981, 9, 30), Date(2000, 1, 31), Date(2008, 12, 31),
         Date(2020, 12, 31), last(monthend.date)]
curves = map(dates) do d
    row = monthend[findfirst(==(d), monthend.date), :]
    longest = ismissing(row.SVENY30) ? 20 : 30     # 1981: nothing past 20 years
    maturities = 0.25:0.25:longest
    curve = gsw_curve_snapshot(GSWParameters(row); maturities)
    Dates.format(d, "u yyyy") => curve
end
last(curves)[2] |> c -> c[in.(c.maturity, Ref([1, 2, 5, 10, 30])), :]
```

```@example gsw
plot_snapshots(curves) # hide
```

In September 1981 yields exceed 14% at every maturity and decline beyond two years. At the end of
2008 and of 2020, yields at maturities below one year are below 0.5%.


## Returns

The return on a zero-coupon bond between two dates reflects the change in its price: the bond
ages, and the curve moves. `gsw_add_returns!` computes this return for a constant maturity. The
default is `return_type = :log`; the examples below use simple returns
(`return_type = :arithmetic`). The column names do not distinguish the two conventions.

```@example gsw
r = filter(row -> row.date >= Date(1971, 8, 1), monthend)  # 10y from Aug 1971
gsw_add_returns!(r, 1; frequency = :monthly, return_type = :arithmetic)
gsw_add_returns!(r, 10; frequency = :monthly, return_type = :arithmetic)
select(r, :date, :ret_1y_monthly, :ret_10y_monthly) |> last
```

!!! warning "Resample to month-ends first"
    `frequency = :monthly` measures each row's return from the row about one month earlier. On
    month-end rows this gives month-end to month-end returns. On the daily file it gives a
    *rolling* one-month return every day; these returns overlap and cannot be compounded.

Compounding the monthly returns gives the value of a portfolio that holds a 10-year zero-coupon
bond and replaces it each month with a new 10-year bond (constant maturity). This differs from
holding a single bond to maturity. The index below equals 1 at the end of August 1971, the month
before the first return:

```@example gsw
growth(ret) = cumprod([1.0; 1 .+ ret[2:end]])  # the first row has no return
r.growth_1y = growth(r.ret_1y_monthly)
r.growth_10y = growth(r.ret_10y_monthly)
r.drawdown_10y = r.growth_10y ./ accumulate(max, r.growth_10y) .- 1
select(r, :date, :growth_1y, :growth_10y) |> last
```

```@example gsw
plot_growth(r) # hide
```

The 10-year portfolio ends at a higher value than the 1-year portfolio and fluctuates more. The
following figure reports its decline from the previous peak. The two largest drawdowns, in 1979–81
and 2020–23, have similar depth:

```@example gsw
plot_drawdown(r) # hide
```

For a zero-coupon bond with maturity ``T``, a small change ``\Delta y`` in the continuously
compounded yield produces a proportional price change of approximately ``-T \Delta y``. For a
10-year bond, a one-percentage-point increase in yield therefore implies a price decline of
approximately 10%. The drawdowns above also reflect the passage of time and monthly rebalancing.

`gsw_add_excess_returns!` subtracts a risk-free return: the zero-coupon yield on the date at the
beginning of the holding period, accrued over that period. The default maturity of this yield is
three months (`risk_free_maturity = 0.25`). The fitted curve is less reliable at maturities below
about one year. To use another risk-free rate, subtract it from the output of `gsw_add_returns!`.

```@example gsw
gsw_add_excess_returns!(r, 10; risk_free_maturity = 0.25,
                        frequency = :monthly, return_type = :arithmetic)
round(12 * mean(skipmissing(r.excess_ret_10y_monthly)); digits = 4)
```

The result is the annualized arithmetic mean of monthly excess returns, expressed as a decimal.

Each return runs from a lag observation to the row's date. The lag is the earlier row closest to
one period before: the previous trading day for `:daily` (Monday starts from Friday, holidays are
skipped), about one month earlier for `:monthly`, about one year earlier for `:annual`. The bond
ages by the actual time between the two dates (days / 365.25). Prices use continuous compounding,
``P = e^{-y t}``, consistent with the GSW zero-coupon yields.


## Calculations for individual bonds

The functions that compute these columns also accept a single set of parameters:

```@example gsw
params = GSWParameters(df[end, :])       # the latest curve

(yield_10y = gsw_yield(10, params),                 # percent
 price_10y = gsw_price(10, params),                 # per 1 of face value
 forward_3y_5y = gsw_forward_rate(3, 5, params))    # 2-year rate, 3 years ahead
```

`gsw_return(maturity, params_today, params_before)` and `gsw_excess_return` give the return
between two dates; `gsw_yield_curve` and `gsw_price_curve` evaluate several maturities at once.

`GSWParameters` also accepts the six parameters directly. With `BETA3` and `TAU2` missing, the
curve has the Nelson–Siegel form of the Fed's estimates before 1980:

```@example gsw
GSWParameters(5.0, -2.0, 1.5, missing, 2.5, missing)
```


## Columns added to a DataFrame

| Function | Columns |
|:---|:---|
| `gsw_add_yields!(df, [1, 10])` | `yield_1y`, `yield_10y` |
| `gsw_add_prices!(df, [1, 10])` | `price_1y`, `price_10y` (face value 100 by default) |
| `gsw_add_returns!(df, 10; frequency = :daily)` | `ret_10y_daily` |
| `gsw_add_excess_returns!(df, 10; frequency = :monthly)` | `excess_ret_10y_monthly` |

Rows with missing parameters give missing values. The Fed's missing-value markers (`NA`, -999.99)
become `missing` when the file is read; any other value that is not a number is an error.

Before v0.7 these functions were called `add_yields!`, `add_prices!`, `add_returns!` and
`add_excess_returns!`; the old names still work and print a deprecation warning.


## Source and citation

The parameters come from the Federal Reserve Board,
[feds200628.csv](https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv), described
on the Fed's [nominal yield curve page](https://www.federalreserve.gov/data/nominal-yield-curve.htm).
The Fed may revise past values when it re-estimates the curve; record the download date and keep
the file used for a paper.

- Gürkaynak, R. S., B. Sack and J. H. Wright (2007). "The U.S. Treasury yield curve: 1961 to the
  present." *Journal of Monetary Economics* 54(8), 2291–2304.
- Nelson, C. R. and A. F. Siegel (1987). "Parsimonious modeling of yield curves." *Journal of
  Business* 60(4), 473–489.
- Svensson, L. E. O. (1994). "Estimating and interpreting forward interest rates: Sweden
  1992–1994." NBER Working Paper 4871.
