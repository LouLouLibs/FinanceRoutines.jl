# Event studies

[`event_study`](@ref) measures how a stock's return around an event differs from a benchmark. For
each event it returns the cumulative abnormal return (CAR) and the buy-and-hold abnormal return
(BHAR) over a window of trading days.

!!! warning "Experimental"
    `event_study` has not been validated against established event study implementations. Check
    its results independently before relying on them.

```@setup es
using FinanceRoutines, DataFrames, Dates, Statistics, Random
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

function plot_car_path(path, n_events, ff)
    yr(d) = Dates.format(d, "yyyy")
    cap = "Simulated stock returns; market return from Kenneth French's " *
        "Data Library, daily, $(yr(first(ff.date))) to $(yr(last(ff.date))). " *
        "Standard errors are std(car) / sqrt(n) across the $(n_events) " *
        "events; the bands are pointwise. The example ignores dependence " *
        "across events, which matters in empirical applications."
    figure("event_car_path";
           alt = "Mean cumulative abnormal return from day -10 to day +10",
           caption = cap, size = (700, 340)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1];
            title = "Mean cumulative abnormal return around simulated events",
            subtitle = "Market model, $(n_events) events, percent. " *
                       "Shading indicates ±2 standard errors.",
            xlabel = "Trading days relative to the event", xticks = -10:2:10,
            ytickformat = v -> string.(round.(Int, v)) .* "%")
        hlines!(ax, [0.0]; color = ink.muted, linewidth = 0.8)
        vlines!(ax, [0.0]; color = ink.muted, linewidth = 0.8,
                linestyle = :dash)
        band!(ax, path.day, 100 .* (path.mean_car .- 2 .* path.se),
              100 .* (path.mean_car .+ 2 .* path.se); color = (colors[1], 0.2))
        scatterlines!(ax, path.day, 100 .* path.mean_car; color = colors[1],
                      markersize = 6)
        xlims!(ax, -10.5, 10.5)
    end
end
```

## Inputs

`event_study(events, returns)` takes two tables:

- `events`: one row per event, with an identifier (`permno` by default) and the event date
  (`event_date`).
- `returns`: one row per security and trading date, with the identifier and the date (`date`).
  Supply simple stock returns (`ret`) as decimals. The market-adjusted and market-model
  specifications also require the **total** market return (`mkt`), in decimals.

The keywords `id_col`, `date_col`, `ret_col`, `event_date_col` and `market_col` change those names.


## Simulation design

The simulation imposes a known abnormal return on each event date. The market return is the daily
market factor from [Fama–French factors](fama_french.md). The factors are excess returns in
percent, so the total market return in decimals is `(mktrf + rf) / 100`:

```@example es
using FinanceRoutines, DataFrames, Dates, Statistics, Random

ff = import_FF3(frequency = :daily)
filter!(row -> Date(2000, 1, 1) <= row.date <= Date(2024, 12, 31), ff)
ff.mkt = (ff.mktrf .+ ff.rf) ./ 100
nrow(ff)
```

Four simulated stocks have betas from 0.6 to 1.5. Each stock's daily return is a constant, plus
beta times the market return, plus noise with a standard deviation of 1%:

```@example es
rng = Xoshiro(1)
betas = (10001 => 0.6, 10002 => 0.9, 10003 => 1.2, 10004 => 1.5)
stock(p, b) = DataFrame(permno = p, date = ff.date, mkt = ff.mkt,
    ret = 0.0002 .+ b .* ff.mkt .+ 0.01 .* randn(rng, nrow(ff)))
returns = vcat([stock(p, b) for (p, b) in betas]...)
first(returns, 3)
```

Each stock has an event every 300 trading days, starting after the first 300 so that every event
has a full estimation window. With this spacing, no event falls in the estimation window of
another event of the same stock. On each event date the stock's return is increased by 4
percentage points:

```@example es
events = DataFrame(permno = Int[], event_date = Date[])
for (j, (p, _)) in enumerate(betas)
    for i in (300 + 75 * (j - 1)):300:(nrow(ff) - 20)
        push!(events, (p, ff.date[i]))
    end
end
for e in eachrow(events)
    day = (returns.permno .== e.permno) .& (returns.date .== e.event_date)
    returns.ret[day] .+= 0.04
end
nrow(events)
```


## Abnormal returns

The default model is `:market_adjusted`: the benchmark is the market return itself. Here the
event window runs from 5 trading days before the event to 5 after:

```@example es
res = event_study(events, returns; event_window = (-5, 5))
first(res, 3)
```

`event_study` returns `events` with three columns added:

| Column | Meaning |
|:---|:---|
| `car` | sum of (return − benchmark) over the event window |
| `bhar` | product of (1 + return) minus product of (1 + benchmark) over the window |
| `n_obs` | days in the window with both a finite return and a finite benchmark |

CAR and BHAR use the observations for which both the stock return and the benchmark are finite. A
window with no valid observations returns `missing` for both measures and zero for `n_obs`. To
restrict the sample to complete windows, retain events whose `n_obs` equals the window length.

Returns are decimals: a `car` of 0.04 is 4%. The imposed abnormal return is 4% for every event;
the remainder of each `car` is noise. Across the events, the three models give (rounded to four
decimals):

```@example es
models = [:market_adjusted, :market_model, :mean_adjusted]
by_model(m) = insertcols(
    event_study(events, returns; event_window = (-5, 5), model = m),
    :model => m)
all_res = vcat(by_model.(models)...)
r4(x) = round(x; digits = 4)
combine(groupby(all_res, :model), :car => r4 ∘ mean => :mean_car,
        :car => r4 ∘ std => :sd_car, nrow => :n_events)
```

All three report a mean CAR of about 4%. They differ in how much of the market return remains in
each CAR:

- `:market_model` estimates α and β by OLS on the estimation window (`estimation_window`, by
  default trading days −260 to −11) and uses α + β × market as the benchmark. It removes each
  stock's estimated exposure to the market; in this simulation its CARs have the lowest standard
  deviation.
- `:market_adjusted` assumes a beta of 1. For a stock with a beta of 1.5, half of each market move
  is left in the abnormal return.
- `:mean_adjusted` uses the stock's mean return over the estimation window and ignores the
  market. The entire market return remains in the abnormal return.

`event_study` does not compute standard errors, test statistics or cross-sectional aggregates.


## Mean cumulative abnormal returns

`event_study` returns one CAR per event, not daily abnormal returns. To trace the CAR through the
window, call it with windows that start on day −10 and end on each day from −10 to +10. The
estimation window is the same in every call, so the benchmark does not change:

```@example es
path = DataFrame(map(-10:10) do k
    window = (-10, k)
    car = event_study(events, returns; event_window = window,
                      model = :market_model).car
    (day = k, mean_car = mean(car), se = std(car) / sqrt(length(car)))
end)
transform(path[9:13, :], [:mean_car, :se] .=> ByRow(r4); renamecols = false)
```

```@example es
plot_car_path(path, nrow(events), ff) # hide
```

The mean CAR increases by about 4 percentage points on day 0. Before day 0 the ±2 standard error
band includes zero; from day 0 onward it includes the imposed 4%.


## Windows and missing results

Windows count rows of `returns` for that identifier, not calendar days. Day 0 is the first row on or
after the event date, so an event on a Saturday is measured from the next trading day. If a stock
has gaps in its returns, a window of 11 rows covers more than 11 trading days.

An event gets `missing` `car` and `bhar`, and `n_obs = 0`, when:

- its identifier is not in `returns`, or the event date is after the last return;
- the event window runs past the start or the end of the stock's returns;
- for `:market_model` and `:mean_adjusted`, the estimation window runs outside the stock's returns,
  or has too few observations: 10 finite returns for `:mean_adjusted`, 30 finite (return, market)
  pairs with a varying market for `:market_model`.

`:market_adjusted` needs no estimation window. An event 100 trading days into the sample is
measured by it but not by the market model:

```@example es
early = DataFrame(permno = 10001, event_date = ff.date[100])
early_by_model(m) =
    insertcols(event_study(early, returns; model = m), :model => m)
vcat(early_by_model(:market_adjusted), early_by_model(:market_model))
```

Two more checks: each (identifier, date) pair in `returns` must be unique, or the function throws
an `ArgumentError`; and the models that use the market throw one if `returns` has no `mkt` column
(or the column named by `market_col`).


## With CRSP

This requires a WRDS account (see [Getting started](getting_started.md)), so the code below is not
run when this site is built.

```julia
using FinanceRoutines, DataFrames, DataFramesMeta, DataPipes, Dates

wrds_conn = open_wrds_pg()
date_range = (Date("2009-01-01"), Date("2011-12-31"))
dsf = import_DSF_v2(wrds_conn; date_range)
ff = @transform(import_FF3(frequency = :daily), :mkt = (:mktrf .+ :rf) ./ 100)

returns = @p dsf |>
    select(__, :permno, :dlycaldt => :date, :dlyret => :ret) |>
    leftjoin(__, select(ff, :date, :mkt), on = :date)

events = DataFrame(permno = [10107, 14593],
                   event_date = [Date("2010-06-15"), Date("2011-03-21")])
event_study(events, returns; model = :market_model, event_window = (-1, 1))
```

DataFramesMeta (`@transform`) and DataPipes (`@p`) are not dependencies of `FinanceRoutines.jl`:
add them to your own environment to run this code.

CRSP's own value-weighted index (`vwretd` in `crsp.dsi`) is another choice of market return.
