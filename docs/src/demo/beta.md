# Rolling betas

[`calculate_rolling_betas`](@ref) runs a least-squares regression on every window of a sample and
returns one row of coefficients per date. It is fast enough to run on the whole CRSP monthly panel,
stock by stock, in seconds.

```@setup beta
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

function plot_beta(d)
    x = [year(t) + (month(t) - 0.5) / 12 for t in d.datem]
    figure("beta_stock_bond"; alt = "Rolling 5-year beta of 10-year Treasury returns on the stock market", size = (700, 340)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "The stock-bond beta changes sign",
            subtitle = "Beta of 10-year Treasury zero excess returns on the market excess return, rolling 60 months")
        i0 = findfirst(!ismissing, d.beta)
        shade_recessions!(ax, mode; from = x[i0], to = last(x))
        hlines!(ax, [0.0]; color = ink.muted, linewidth = 0.8)
        lines!(ax, x, d.beta; color = colors[1])
        year_ticks!(ax, x[i0], last(x)); xlims!(ax, x[i0], last(x) + 1)
    end
end
```

## The stock-bond beta, on public data

How much does a 10-year Treasury bond move with the stock market? We use the market factor from
[Fama-French](../man/fama_french.md) and the 10-year zero-coupon return from the
[Treasury yield curve](../man/yield_curve_gsw.md), both monthly.

```@example beta
ff = import_FF3()

gsw = import_gsw_parameters()
gsw.datem = MonthlyDate.(gsw.date)
bond = combine(groupby(dropmissing(gsw, :BETA0), :datem), last)  # month-ends
filter!(row -> Date(1971, 8, 1) <= row.date < firstdayofmonth(today()), bond)
gsw_add_returns!(bond, 10; frequency = :monthly, return_type = :arithmetic)

bond = dropmissing(select(bond, :datem, :ret_10y_monthly))
d = innerjoin(bond, ff, on = :datem)
sort!(d, :datem)
d.bond_excess = d.ret_10y_monthly .- d.rf ./ 100      # factors are in percent
d.market_excess = d.mktrf ./ 100
last(d, 3)
```

`calculate_rolling_betas(X, y)` regresses `y` on the columns of `X`; add a column of ones for the
intercept. Row `i` of the result holds the coefficients estimated on the `window` rows ending at
`i`. Setting `min_data` equal to `window` asks for complete windows only:

```@example beta
X = [ones(nrow(d)) d.market_excess]
coefs = calculate_rolling_betas(X, d.bond_excess; window = 60, min_data = 60)
d.beta = coefs[:, 2]
last(select(d, :datem, :beta), 3)
```

```@example beta
plot_beta(d) # hide
```

Until the late 1990s bonds rose and fell with stocks: inflation news hurt both. From around 2001
the beta was negative, so Treasuries hedged equity risk, with brief reversals during the 2008–09
crisis. It turned positive again in 2022, when inflation returned.


## Stock betas from CRSP

The same function estimates betas stock by stock. This needs a WRDS account (see
[Getting started](../man/getting_started.md)), so the code below is not run when this site is built.

```julia
using FinanceRoutines
using DataFrames, DataPipes, Dates
using FixedEffectModels   # for regressions
import Statistics: mean, median

wrds_conn = open_wrds_pg()
date_range = (Date("1990-01-01"), Dates.today())
df_msf_raw = import_MSF_v2(wrds_conn; date_range)

# Fama-French factors are in percent: convert to decimals, like CRSP returns
df_FF3 = import_FF3()
transform!(df_FF3, [:mktrf, :smb, :hml, :rf] .=> ByRow(x -> x / 100);
           renamecols = false)

df_msf = select(df_msf_raw, :permno, :mthcaldt => :date, :datem,
    [:mthret, :mthcap] .=> ByRow(passmissing(Float64)) .=> [:ret, :mthcap])
df_msf = leftjoin(df_msf, df_FF3, on = :datem)
transform!(df_msf, [:ret, :rf] => ((r1, r0) -> r1 .- r0) => :ret_rf)
sort!(df_msf, [:permno, :date])
```

One beta per stock over the whole sample is an ordinary regression:

```julia
df_capm = @p df_msf |>
    dropmissing(__, [:ret_rf, :mktrf]) |>
    groupby(__, :permno) |>
    combine(__) do s
        nrow(s) < 24 && return (β_CAPM = missing,)
        (β_CAPM = coef(reg(s, @formula(ret_rf ~ mktrf)))[2],)
    end
```

Rolling three-factor betas, over 60 months with at least 36 observations:

```julia
insertcols!(df_msf, :a => missing, :bMKT => missing, :bSMB => missing,
            :bHML => missing)
for subdf in groupby(df_msf, :permno)
    X = [ones(nrow(subdf)) subdf.mktrf subdf.smb subdf.hml]
    β = calculate_rolling_betas(X, subdf.ret_rf; window = 60, min_data = 36)
    subdf[!, [:a, :bMKT, :bSMB, :bHML]] = β
end

# the cross-section of market betas, month by month
@p df_msf |> groupby(__, :datem) |>
    combine(__, :bMKT .=>
        [(x -> mean(skipmissing(x))) (x -> median(skipmissing(x)))] .=>
        [:bMKT_mean :bMKT_median])
```

DataPipes (`@p`) and FixedEffectModels (`reg`) are not dependencies of `FinanceRoutines.jl`: add
them to your own environment to run this code.

Rows of a window are the rows of the data, not calendar months: if a stock has a gap, a 60-row
window covers more than five years. Fill the gaps first if that matters.

The default `method = :linalg` updates `X'X` and `X'y` as the window moves, which is what makes the
full panel fast. `method = :lm` refits each window from scratch (pivoted QR); it is slower and kept as
a reference. Windows whose regressors are collinear are `missing` under both.
