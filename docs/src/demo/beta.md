# Rolling betas

[`calculate_rolling_betas`](@ref) estimates ordinary least-squares regressions over successive
windows of observations. The result contains one row of coefficients for each row of the input.

```@setup beta
using FinanceRoutines, DataFrames, Dates, Statistics, PeriodicalDates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

function plot_beta(d)
    x = [year(t) + (month(t) - 0.5) / 12 for t in d.datem]
    i0 = findfirst(!ismissing, d.beta)
    mY(t) = Dates.format(Date(year(t), month(t)), "u yyyy")
    d0, d1 = mY(d.datem[i0]), mY(last(d.datem))
    cap = "Sources: Federal Reserve Board, Gürkaynak–Sack–Wright yield " *
        "curve, and Kenneth French's Data Library. Estimates for the " *
        "60 months ending in each month, $(d0) to $(d1). " *
        "The regression includes an intercept. Both returns are in excess " *
        "of the one-month Treasury bill rate. Shaded intervals are NBER " *
        "recessions."
    figure("beta_stock_bond";
           alt = "Rolling 5-year market beta of 10-year Treasury returns",
           caption = cap, size = (700, 340)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Rolling market beta of Treasury bonds",
            subtitle = "10-year zero-coupon Treasury excess returns. " *
                       "Monthly OLS estimates over 60 months.")
        shade_recessions!(ax, mode; from = x[i0], to = last(x))
        hlines!(ax, [0.0]; color = ink.muted, linewidth = 0.8)
        lines!(ax, x, d.beta; color = colors[1])
        year_ticks!(ax, x[i0], last(x)); xlims!(ax, x[i0], last(x) + 1)
    end
end
```

## Stock–bond beta

The following example estimates the market beta of monthly returns on a 10-year zero-coupon
Treasury bond. The market return is the market factor from
[Fama–French factors](../man/fama_french.md); the bond return is computed from the
[Treasury yield curve](../man/yield_curve_gsw.md). Both are measured in excess of the one-month
Treasury bill rate.

```@example beta
using FinanceRoutines, DataFrames, Dates, PeriodicalDates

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
row `i`; the first `window - 1` rows are always `missing`. `min_data` is the minimum number of
complete rows (no missing value in `y` or `X`) within a window. Setting `min_data` equal to
`window` requires complete windows:

```@example beta
X = [ones(nrow(d)) d.market_excess]
coefs = calculate_rolling_betas(X, d.bond_excess; window = 60, min_data = 60)
d.beta = coefs[:, 2]
last(select(d, :datem, :beta), 3)
```

```@example beta
plot_beta(d) # hide
```

The estimated beta was generally positive before 2000 and negative from the early 2000s through
2021. It became positive again in 2022.


## Stock betas from CRSP

The same function estimates betas stock by stock. This requires a WRDS account (see
[Getting started](../man/getting_started.md)), so the code below is not run when this site is
built.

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

A window consists of rows of the data, not calendar months: if a stock has a gap in its returns, a
60-row window covers more than five years. Fill the gaps first if that matters.

The following code estimates rolling three-factor betas over 60 rows, requiring at least 36
complete observations in each window. A stock's first estimate is at its 60th row: `min_data`
admits windows with missing returns but does not shorten the first window. The monthly summary
omits months with no estimates.

```julia
cols = [:a, :bMKT, :bSMB, :bHML]
for c in cols
    df_msf[!, c] = Vector{Union{Missing, Float64}}(missing, nrow(df_msf))
end
for s in groupby(df_msf, :permno)
    X = [ones(nrow(s)) s.mktrf s.smb s.hml]
    s[:, cols] = calculate_rolling_betas(X, s.ret_rf; window = 60,
                                         min_data = 36)
end

# the cross-section of market betas, month by month
beta_by_month = @p df_msf |>
    dropmissing(__, :bMKT) |>
    groupby(__, :datem) |>
    combine(__, :bMKT => mean => :bMKT_mean,
                :bMKT => median => :bMKT_median, nrow => :n_stocks) |>
    sort(__, :datem)
```

DataPipes (`@p`) and FixedEffectModels (`reg`) are not dependencies of `FinanceRoutines.jl`: add
them to your own environment to run this code.

The default `method = :linalg` updates `X'X` and `X'y` as the window moves, which avoids refitting
each window. `method = :lm` refits each window from scratch (pivoted QR); it is slower and kept as
a reference. Windows whose regressors are collinear are `missing` under both.
