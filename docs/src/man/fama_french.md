# Fama-French factors

Kenneth French's [Data Library](https://mba.tuck.dartmouth.edu/pages/faculty/ken.french/data_library.html)
publishes US factor returns at daily, monthly and annual frequencies. `FinanceRoutines.jl` downloads
the market, size (SMB), value (HML), profitability (RMW), investment (CMA) and momentum factors and
returns a `DataFrame` with a date column for joins.

```@setup ff
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

month_x(d) = year(d) + (month(d) - 0.5) / 12
monthyear(d) = Dates.format(Date(year(d), month(d)), "u yyyy")
const FF_COLS = [:mktrf, :hml, :mom, :smb]
const FF_LABELS = ["Market", "Value (HML)", "Momentum", "Size (SMB)"]

function plot_cumulative(idx)
    x = month_x.(idx.datem)
    cum = [idx[!, c] for c in FF_COLS]
    cap = "Source: Kenneth French's Data Library, monthly returns, " *
        "$(monthyear(idx.datem[2])) to $(monthyear(last(idx.datem))). " *
        "Market is the excess return over the one-month Treasury bill rate. " *
        "Shaded intervals are NBER recessions."
    figure("ff_cumulative";
           alt = "Cumulative Fama–French factor returns since 1927",
           caption = cap, size = (700, 400)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Cumulative US factor return indices",
            subtitle = "December 1926 = 1. Logarithmic scale.",
            yscale = log10, yticks = [0.5, 1, 10, 100, 1000],
            ytickformat = v -> tick_number.(v))
        shade_recessions!(ax, mode; from = first(x), to = last(x))
        hlines!(ax, [1.0]; color = ink.muted, linewidth = 0.8)
        for i in 1:4
            lines!(ax, x, cum[i]; color = colors[i])
        end
        end_labels!(ax, x, cum, FF_LABELS, colors[1:4]; log = true)
        year_ticks!(ax, first(x), last(x); step = 20)
        xlims!(ax, first(x), last(x) + 14)
    end
end

function plot_premiums(f, window)
    x = month_x.(f.datem)
    first_full = f.datem[window]
    cap = "Source: Kenneth French's Data Library. Each point is 12 times the " *
        "mean monthly return over the $(window) months ending in that month, " *
        "$(monthyear(first_full)) to $(monthyear(last(f.datem)))."
    figure("ff_premium";
           alt = "Rolling 10-year mean factor returns, one panel per factor",
           caption = cap, size = (700, 480)) do fig, mode, colors, ink
        Label(fig[1, 1:2], "Rolling factor premiums"; halign = :left,
              font = :bold, fontsize = 15, color = ink.text)
        Label(fig[2, 1:2], "Annualized arithmetic mean of monthly returns " *
              "over $(window) months, percent."; halign = :left,
              color = ink.muted, fontsize = 12)
        for (i, c) in enumerate(FF_COLS)
            ax = Axis(fig[(i - 1) ÷ 2 + 3, (i - 1) % 2 + 1];
                title = FF_LABELS[i], titlecolor = colors[i], titlesize = 13,
                ytickformat = v -> string.(round.(Int, v)) .* "%",
                yticks = -5:5:15)
            hlines!(ax, [0.0]; color = ink.muted, linewidth = 0.8)
            lines!(ax, x, f[!, Symbol(c, :_premium)]; color = colors[i],
                   linewidth = 1.5)
            year_ticks!(ax, 1937, last(x); step = 20)
            xlims!(ax, 1936, last(x) + 1); ylims!(ax, -9, 19)
        end
        rowgap!(fig.layout, 1, 2)
    end
end
```

## Download

```@example ff
using FinanceRoutines, DataFrames, Statistics, PeriodicalDates

ff3 = import_FF3()          # market, size, value, risk-free rate; monthly
last(ff3, 3)
```

Returns are in **percent**, as French publishes them: `0.53` is 0.53%. `mktrf` is the market return
in excess of the one-month Treasury bill rate `rf`. CRSP returns are decimals, so divide the factors
by 100 before combining them with stock returns.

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

To keep a copy and work offline, download the zip file from the Data Library and pass `path`:

```julia
ff3 = import_FF3(path = "F-F_Research_Data_Factors_CSV.zip")
```

!!! note "The factors are revised"
    French rebuilds the factors as CRSP and Compustat update their data, and moved to CRSP's new CIZ
    files in January 2025. The history can change between two downloads, so record the download
    date and keep the file used for a paper.


## Join factors on dates

The monthly date is a `MonthlyDate`, so factors from different files, and the CRSP monthly stock
file, join without matching days of the month:

```@example ff
mom = import_FF_momentum()
f = innerjoin(ff3, mom, on = :datem)
filter!(row -> row.datem >= MonthlyDate(1927, 1), f)
sort!(f, :datem)
first(f, 3)
```

## Cumulative and rolling factor returns

Compounding a factor's monthly returns gives an index of its cumulative performance. The index
below equals 1 in December 1926, before the first return:

```@example ff
idx = DataFrame(datem = [MonthlyDate(1926, 12); f.datem])
for c in (:mktrf, :smb, :hml, :mom)
    idx[!, c] = cumprod([1.0; 1 .+ f[!, c] ./ 100])
end
last(idx, 3)
```

```@example ff
plot_cumulative(idx) # hide
```

These indices are not the value of a dollar invested. The market index compounds the excess return
over Treasury bills. SMB, HML and momentum are long-short portfolios: each month they hold small,
value or recent-winner stocks against the opposite group, with no net investment.

The following figure reports the annualized arithmetic mean of each factor's monthly returns over
the preceding 120 months. The estimates vary substantially across periods.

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
plot_premiums(f, window) # hide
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
