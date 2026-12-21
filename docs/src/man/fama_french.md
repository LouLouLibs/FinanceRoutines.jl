# Fama-French factors

Kenneth French's [Data Library](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html)
publishes the returns of the factors that most asset pricing work uses: the market, size (SMB),
value (HML), profitability (RMW), investment (CMA) and momentum. `FinanceRoutines.jl` downloads
them and returns a `DataFrame` with a date column you can join on.

```@setup ff
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

month_x(d) = year(d) + (month(d) - 0.5) / 12

function plot_cumulative(f)
    x = month_x.(f.datem)
    cols = [:mktrf, :hml, :mom, :smb]
    labels = ["Market", "Value (HML)", "Momentum", "Size (SMB)"]
    cum = [f[!, Symbol(c, :_index)] for c in cols]
    figure("ff_cumulative"; alt = "Cumulative Fama-French factor returns since 1927", size = (700, 400)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Cumulative factor returns, January 1927 = 1",
            subtitle = "Market is the excess return over T-bills; the others are long-short portfolios. Log scale.",
            yscale = log10, yticks = [0.5, 1, 10, 100, 1000], ytickformat = v -> tick_number.(v))
        shade_recessions!(ax, mode; from = first(x), to = last(x))
        hlines!(ax, [1.0]; color = ink.muted, linewidth = 0.8)
        for i in 1:4; lines!(ax, x, cum[i]; color = colors[i]); end
        end_labels!(ax, x, cum, labels, colors[1:4]; log = true)
        year_ticks!(ax, first(x), last(x); step = 20); xlims!(ax, first(x), last(x) + 14)
    end
end

function plot_premiums(f)
    x = month_x.(f.datem)
    cols = [:mktrf, :hml, :mom, :smb]
    labels = ["Market", "Value (HML)", "Momentum", "Size (SMB)"]
    figure("ff_premium"; alt = "Rolling 10-year average factor premiums, one panel per factor", size = (700, 460)) do fig, mode, colors, ink
        Label(fig[0, 1:2], "Average return over the previous 10 years, percent a year";
            halign = :left, color = ink.muted, fontsize = 12)
        for (i, c) in enumerate(cols)
            ax = Axis(fig[(i - 1) ÷ 2 + 1, (i - 1) % 2 + 1]; title = labels[i], titlecolor = colors[i],
                titlesize = 13, ytickformat = v -> string.(round.(Int, v)) .* "%", yticks = -5:5:15)
            hlines!(ax, [0.0]; color = ink.muted, linewidth = 0.8)
            lines!(ax, x, f[!, Symbol(c, :_premium)]; color = colors[i], linewidth = 1.5)
            year_ticks!(ax, 1937, last(x); step = 20); xlims!(ax, 1936, last(x) + 1); ylims!(ax, -9, 19)
        end
    end
end
```

## Download

```@example ff
ff3 = import_FF3()          # market, size, value, risk-free rate; monthly
last(ff3, 3)
```

Returns are in **percent**, as French publishes them: `0.53` is 0.53%. `mktrf` is the market return
over the one-month T-bill rate `rf`. CRSP returns are decimals, so divide the factors by 100 before
combining them with stock returns.

| Function | Columns |
|:---|:---|
| [`import_FF3`](@ref) | `mktrf`, `smb`, `hml`, `rf` |
| [`import_FF5`](@ref) | `mktrf`, `smb`, `hml`, `rmw`, `cma`, `rf` |
| [`import_FF_momentum`](@ref) | `mom` |

Each takes `frequency = :monthly` (the default), `:annual` or `:daily`. The date column follows the
frequency: `datem` (`MonthlyDate`), `datey` (`Int`) or `date` (`Date`).

```@example ff
ff5 = import_FF5(frequency = :annual)
first(ff5, 3)
```

Monthly data start in July 1926 for the three factors, January 1927 for momentum and July 1963 for
the five-factor model. French's missing-value markers (`-99.99`, `-999`) become `missing`.

To keep a copy and work offline, download the zip from the Data Library and pass `path`:

```julia
ff3 = import_FF3(path = "F-F_Research_Data_Factors_CSV.zip")
```

!!! note "The factors are revised"
    French rebuilds the factors as CRSP and Compustat update their data, and moved to CRSP's new CIZ
    files in January 2025. The history can change between two downloads, so keep the file you used
    for a paper.


## Join factors on dates

The monthly date is a `MonthlyDate`, so factors from different files, and CRSP's monthly stock file,
join without matching days of the month:

```@example ff
mom = import_FF_momentum()
f = innerjoin(ff3, mom, on = :datem)
filter!(row -> row.datem >= MonthlyDate(1927, 1), f)
sort!(f, :datem)
first(f, 3)
```

## A century of factor returns

Compounding a factor's monthly returns gives an index of its cumulative performance:

```@example ff
for c in (:mktrf, :smb, :hml, :mom)
    f[!, Symbol(c, :_index)] = cumprod(1 .+ f[!, c] ./ 100)
end
select(f, :datem, r"_index") |> last
```

```@example ff
plot_cumulative(f) # hide
```

These are not the value of a dollar invested. The market index compounds the excess return over
T-bills. SMB, HML and momentum are long-short portfolios: each month they hold small, value or
recent-winner stocks against the opposite group, with no net investment.

A factor's premium is its average return. Over ten-year windows it moves a lot: value earned nothing
for most of the decade after 2007, and momentum crashed when the market rebounded in 2009.

```@example ff
window = 120                              # months
for c in (:mktrf, :smb, :hml, :mom)
    f[!, Symbol(c, :_premium)] =
        [i < window ? missing : 12 * mean(f[i-window+1:i, c])
         for i in 1:nrow(f)]
end
select(f, :datem, r"_premium") |> last
```

```@example ff
plot_premiums(f) # hide
```

## Source and citation

Kenneth R. French, [Data Library](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html):
the [three factors](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/Data_Library/f-f_factors.html),
the [five factors](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/Data_Library/f-f_5_factors_2x3.html)
and [momentum](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/Data_Library/det_mom_factor.html).

- Fama, E. F. and K. R. French (1993). "Common risk factors in the returns on stocks and bonds."
  *Journal of Financial Economics* 33(1), 3–56.
- Fama, E. F. and K. R. French (2015). "A five-factor asset pricing model." *Journal of Financial
  Economics* 116(1), 1–22.
- Carhart, M. M. (1997). "On persistence in mutual fund performance." *Journal of Finance* 52(1),
  57–82.
