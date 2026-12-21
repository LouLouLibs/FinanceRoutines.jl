# Treasury yield curve (GSW)

Every day since June 1961, Federal Reserve Board staff fit a smooth zero-coupon yield curve to the
prices of Treasury notes and bonds: the Gürkaynak, Sack and Wright (2007) curve. The Fed publishes
the six parameters of each day's curve. From them `FinanceRoutines.jl` computes yields, prices and
returns for any maturity and any date, as columns of a `DataFrame`.

```@setup gsw
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

function plot_yields(monthend)
    x = decimal_year.(monthend.date)
    figure("gsw_yields"; alt = "Zero-coupon Treasury yields since 1961", size = (700, 380)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Zero-coupon Treasury yields, month-end",
            subtitle = "Percent. Each maturity starts when the Fed publishes it. Recessions shaded.")
        shade_recessions!(ax, mode; from = first(x), to = last(x))
        ys = [monthend[!, Symbol("yield_$(k)y")] for k in (1, 5, 10, 30)]
        for (i, y) in enumerate(ys); lines!(ax, x, y; color = colors[i]); end
        end_labels!(ax, x, ys, ["1 year", "5 years", "10 years", "30 years"], colors)
        year_ticks!(ax, first(x), last(x)); xlims!(ax, first(x), last(x) + 6); ylims!(ax, 0, nothing)
    end
end

function plot_snapshots(curves)
    figure("gsw_snapshots"; alt = "Treasury yield curves on five dates", size = (700, 380)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "The shape of the curve",
            subtitle = "Zero-coupon yields by maturity, percent. 1981 stops at 20 years, the longest maturity published then.",
            xlabel = "Maturity (years)", xticks = [0, 5, 10, 20, 30])
        for (i, (label, c)) in enumerate(curves)
            lines!(ax, c.maturity, c.yield; color = colors[i])
            text!(ax, c.maturity[end], c.yield[end]; text = label, color = colors[i],
                align = (:left, :center), offset = (6, 0), fontsize = 12, font = :bold)
        end
        xlims!(ax, 0, 35); ylims!(ax, 0, nothing)
    end
end

function plot_growth(r)
    x = decimal_year.(r.date)
    g1, g10 = r.growth_1y, r.growth_10y
    figure("gsw_growth"; alt = "Growth of one dollar in 1-year and 10-year zero-coupon bonds", size = (700, 380)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Growth of \$1: 1-year vs 10-year Treasury zeros",
            subtitle = "Constant maturity, rebalanced monthly, from August 1971. Log scale.",
            yscale = log10, yticks = [1, 2, 5, 10, 20, 50], ytickformat = v -> "\$" .* tick_number.(v))
        shade_recessions!(ax, mode; from = first(x), to = last(x))
        lines!(ax, x, g1; color = colors[1]); lines!(ax, x, g10; color = colors[2])
        end_labels!(ax, x, [g1, g10], ["1-year  \$" * string(round(g1[end], digits = 1)),
            "10-year  \$" * string(round(g10[end], digits = 1))], colors[1:2]; log = true)
        year_ticks!(ax, first(x), last(x)); xlims!(ax, first(x), last(x) + 9)
    end
end

function plot_drawdown(r)
    x = decimal_year.(r.date)
    dd = 100 .* r.drawdown_10y
    figure("gsw_drawdown"; alt = "Drawdowns of the 10-year zero-coupon bond", size = (700, 300)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Two great bond drawdowns",
            subtitle = "10-year zero, rebalanced monthly: loss from its previous peak, percent",
            ytickformat = v -> string.(round.(Int, v)) .* "%")
        band!(ax, x, dd, zeros(length(dd)); color = (colors[1], 0.3))
        lines!(ax, x, dd; color = colors[1], linewidth = 1.5)
        for (a, b, side) in ((1977, 1986, :left), (2019, 2100, :right))
            idx = findall(t -> a <= t <= b, x); i = idx[argmin(dd[idx])]
            text!(ax, x[i], dd[i]; text = string(round(dd[i], digits = 1), "%, ", Dates.format(r.date[i], "u yyyy")),
                align = (side, :top), offset = (side == :left ? 6 : -6, 0), color = ink.text, fontsize = 12)
        end
        year_ticks!(ax, first(x), last(x)); xlims!(ax, first(x), last(x) + 1); ylims!(ax, -38, 2)
    end
end
```

## Download the parameters

```@example gsw
published = [:SVENY01, :SVENY05, :SVENY10, :SVENY30]     # the Fed's own zero yields
df = import_gsw_parameters(additional_variables = published)
last(df, 3)
```

Each row is a trading day. `BETA0` to `BETA3`, `TAU1` and `TAU2` are the parameters of the
Nelson-Siegel-Svensson curve. The other columns are any of the Fed's own series you ask for with
`additional_variables`; here, its published zero yields at 1, 5, 10 and 30 years (`SVENY01`, ...).

The file is about 17 MB and is updated every business day. To download it once and read it from disk
afterwards, pass `path`:

```julia
url = "https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv"
download(url, "feds200628.csv")

df = import_gsw_parameters(path = "feds200628.csv",
                           date_range = (Date("2000-01-01"), Date("2024-12-31")))
```


## Yields

`gsw_add_yields!` adds one column per maturity, in percent, continuously compounded. Here we keep
the last trading day of each completed month first:

```@example gsw
df.month = MonthlyDate.(df.date)
monthend = combine(groupby(dropmissing(df, :BETA0), :month), last)
filter!(row -> row.month < MonthlyDate(today()), monthend)

gsw_add_yields!(monthend, [1, 5, 10, 30])
select(monthend, :date, :yield_1y, :yield_5y, :yield_10y, :yield_30y) |> last
```

The curve is a formula, so it gives a number for any maturity on any date. The Fed only publishes
maturities its data could support at the time:

| Maturity | First published |
|:---|:---|
| 1 to 7 years | June 14, 1961 |
| 10 years | August 16, 1971 |
| 20 years | July 2, 1981 |
| 30 years | November 25, 1985 |

Before those dates, a computed yield is an extrapolation. To plot only what the Fed publishes, mask
each maturity with the Fed's own series:

```@example gsw
for (k, published) in ((1, :SVENY01), (5, :SVENY05), (10, :SVENY10), (30, :SVENY30))
    col = Symbol("yield_$(k)y")
    unpublished = ismissing.(monthend[!, published])
    monthend[!, col] = ifelse.(unpublished, missing, monthend[!, col])
end
nothing # hide
```

The computed yields match the published ones to rounding (the Fed reports four decimals).

```@example gsw
plot_yields(monthend) # hide
```


## The curve on one date

`gsw_curve_snapshot` evaluates one day's curve at the maturities you choose:

```@example gsw
dates = [Date(1981, 9, 30), Date(2000, 1, 31), Date(2008, 12, 31),
         Date(2020, 12, 31), last(monthend.date)]
curves = map(dates) do d
    row = monthend[findfirst(==(d), monthend.date), :]
    longest = ismissing(row.SVENY30) ? 20 : 30     # 1981: nothing past 20 years
    curve = gsw_curve_snapshot(GSWParameters(row); maturities = 0.25:0.25:longest)
    Dates.format(d, "u yyyy") => curve
end
last(curves)[2] |> c -> c[in.(c.maturity, Ref([1, 2, 5, 10, 30])), :]
```

```@example gsw
plot_snapshots(curves) # hide
```

In September 1981 the curve was high and inverted at the short end. At the end of 2008 and 2020
short rates were near zero and the curve was steep. On the latest date it is upward sloping again.


## Returns

A zero-coupon bond's return between two dates comes from its price change: the bond ages, and the
curve moves. `gsw_add_returns!` computes it for a constant maturity:

```@example gsw
r = filter(row -> row.date >= Date(1971, 8, 1), monthend)  # 10-year: from Aug 1971
gsw_add_returns!(r, 1; frequency = :monthly, return_type = :arithmetic)
gsw_add_returns!(r, 10; frequency = :monthly, return_type = :arithmetic)
select(r, :date, :ret_1y_monthly, :ret_10y_monthly) |> last
```

!!! warning "Resample to month-ends first"
    `frequency = :monthly` measures each row's return from the row about one month earlier. On
    month-end rows that gives month-end to month-end returns. On the daily file it gives a
    *rolling* one-month return every day: those overlap, and compounding them is wrong.

Compounding the monthly returns gives the value of a strategy that holds a 10-year zero and swaps it
each month for a new 10-year zero (constant maturity). It is not the same as buying one bond and
holding it until it matures.

```@example gsw
r = r[2:end, :]                                    # the first month has no return
r.growth_1y = cumprod(1 .+ r.ret_1y_monthly)
r.growth_10y = cumprod(1 .+ r.ret_10y_monthly)
r.drawdown_10y = r.growth_10y ./ accumulate(max, r.growth_10y) .- 1
select(r, :date, :growth_1y, :growth_10y) |> last
```

```@example gsw
plot_growth(r) # hide
```

The 10-year bond earned more, with far larger swings. Its losses from a previous peak show two
episodes of rising rates, 1979–81 and 2020–23, of similar depth:

```@example gsw
plot_drawdown(r) # hide
```

A bond's price falls by roughly its duration times the rise in its yield. A 10-year zero has a
duration of 10 years, so a 3-point rise in yields costs about 30%. In 2022 yields started from much
lower levels, so the same loss came from a smaller rise in rates than in 1979–81.

`gsw_add_excess_returns!` subtracts the return of a short bond (3 months by default):

```@example gsw
gsw_add_excess_returns!(r, 10; risk_free_maturity = 0.25,
                        frequency = :monthly, return_type = :arithmetic)
mean(skipmissing(r.excess_ret_10y_monthly)) * 12
```

That is the average annual excess return of the 10-year zero over a 3-month bill, over the sample.

Each return runs from a lag observation to the row's date. The lag is the earlier row closest to
one period before: the previous trading day for `:daily` (Monday starts from Friday, holidays are
skipped), about one month earlier for `:monthly`, about one year earlier for `:annual`. The bond
ages by the actual time between the two dates. Prices use continuous compounding,
``P = e^{-y t}``, matching the GSW zero yields.


## One date, one bond

The functions behind the columns also work on a single set of parameters:

```@example gsw
params = GSWParameters(df[end, :])       # the latest curve

(yield_10y = gsw_yield(10, params),                 # percent
 price_10y = gsw_price(10, params),                 # per 1 of face value
 forward_3y_5y = gsw_forward_rate(3, 5, params))    # 2-year rate, 3 years ahead
```

`gsw_return(maturity, params_today, params_before)` and `gsw_excess_return` give the return
between two dates; `gsw_yield_curve` and `gsw_price_curve` evaluate several maturities at once.

`GSWParameters` also takes the six numbers directly. When `BETA3` and `TAU2` are missing the curve
is the three-factor Nelson-Siegel form, which the Fed uses for the early years:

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
Past values can be revised when the Fed re-estimates the curve.

- Gürkaynak, R. S., B. Sack and J. H. Wright (2007). "The U.S. Treasury yield curve: 1961 to the
  present." *Journal of Monetary Economics* 54(8), 2291–2304.
- Nelson, C. R. and A. F. Siegel (1987). "Parsimonious modeling of yield curves." *Journal of
  Business* 60(4), 473–489.
- Svensson, L. E. O. (1994). "Estimating and interpreting forward interest rates: Sweden
  1992–1994." NBER Working Paper 4871.
