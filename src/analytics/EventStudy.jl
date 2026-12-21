# --------------------------------------------------------------------------------------------------
# EventStudy.jl

# Event study utilities for computing abnormal returns around events
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    event_study(events, returns;
        event_window=(-10, 10), estimation_window=(-260, -11),
        model=:market_adjusted,
        id_col=:permno, date_col=:date, ret_col=:ret,
        event_date_col=:event_date, market_col=:mkt)

Compute cumulative abnormal returns (CAR) and buy-and-hold abnormal returns (BHAR)
around events using standard event study methodology.

# Arguments
- `events::AbstractDataFrame`: One row per event with entity ID and event date
- `returns::AbstractDataFrame`: Panel of returns with entity ID, date, and return

# Keywords
- `event_window::Tuple{Int,Int}=(-10, 10)`: Trading days around event (inclusive)
- `estimation_window::Tuple{Int,Int}=(-260, -11)`: Trading days for estimating normal returns
- `model::Symbol=:market_adjusted`: Normal (benchmark) return model:
  - `:market_adjusted` — benchmark = market return
  - `:market_model` — benchmark = α + β·market, OLS in the estimation window
  - `:mean_adjusted` — benchmark = mean return in the estimation window
- `id_col::Symbol=:permno`: Entity identifier column (must exist in both DataFrames)
- `date_col::Symbol=:date`: Date column in returns
- `ret_col::Symbol=:ret`: Return column in returns
- `event_date_col::Symbol=:event_date`: Event date column in events
- `market_col::Symbol=:mkt`: **Total** market return column in returns (for `:market_adjusted`
  and `:market_model`), in the same units as `ret_col`: e.g. CRSP `vwretd`, or Fama-French
  `(mktrf + rf) / 100` (FF factors are excess returns, in percent)

# Returns
- `DataFrame` with columns:
  - All columns from `events`
  - `:car` — Cumulative Abnormal Return: `sum(r - benchmark)` over the event window
  - `:bhar` — Buy-and-Hold Abnormal Return: `prod(1 + r) - prod(1 + benchmark)`
  - `:n_obs` — Number of event-window days with both a return and a benchmark

# Examples
```julia
events = DataFrame(permno=[10001, 10002], event_date=[Date("2010-06-15"), Date("2011-03-20")])

# daily stock returns with the total market return (FF daily, percent -> decimal)
df_dsf = import_DSF_v2(conn; date_range=(Date("2009-01-01"), Date("2011-12-31")))
ff = import_FF3(frequency=:daily)
transform!(ff, [:mktrf, :rf] => ((m, rf) -> (m .+ rf) ./ 100) => :mkt)
df = leftjoin(select(df_dsf, :permno, :dlycaldt => :date, :dlyret => :ret),
              select(ff, :date, :mkt), on=:date)

# Market-adjusted (simplest)
results = event_study(events, df)

# Market model with custom windows
results = event_study(events, df;
    event_window=(-5, 5), estimation_window=(-252, -21),
    model=:market_model)

# Mean-adjusted (no market return needed)
results = event_study(events, df; model=:mean_adjusted)
```

# Notes
- **Experimental:** this function has not been extensively validated against established
  event study implementations. Verify results independently before relying on them.
- Windows count observations (trading days for daily data), not calendar days
- Each ID and date pair in `returns` must be unique. Duplicates raise an `ArgumentError`.
- `returns` is sorted by (id, date) internally when it isn't already
- Rows without an ID or date are ignored. Only finite return/benchmark pairs contribute.
- Market adjustment only needs the event window. Mean adjustment needs 10 estimation
  observations and the market model needs 30 pairs with a varying market return.
  Unestimable events have `missing` CAR/BHAR and zero observations.
"""
function event_study(events::AbstractDataFrame, returns::AbstractDataFrame;
    event_window::Tuple{Int,Int}=(-10, 10),
    estimation_window::Tuple{Int,Int}=(-260, -11),
    model::Symbol=:market_adjusted,
    id_col::Symbol=:permno,
    date_col::Symbol=:date,
    ret_col::Symbol=:ret,
    event_date_col::Symbol=:event_date,
    market_col::Symbol=:mkt)

    if model ∉ (:market_adjusted, :market_model, :mean_adjusted)
        throw(ArgumentError("model must be :market_adjusted, :market_model, or :mean_adjusted, got :$model"))
    end
    if event_window[1] > event_window[2]
        throw(ArgumentError("event_window start must be ≤ end"))
    end
    if estimation_window[1] > estimation_window[2]
        throw(ArgumentError("estimation_window start must be ≤ end"))
    end
    if model != :mean_adjusted && market_col ∉ propertynames(returns)
        throw(ArgumentError("returns must contain the total market return column :$market_col for " *
            "model :$model (same units as :$ret_col), e.g. CRSP vwretd, or Fama-French " *
            "(mktrf + rf) / 100 since FF factors are excess returns in percent; " *
            "pass market_col=... to use another column"))
    end

    # Only the needed columns, without copying; sort only when the input isn't sorted already
    needed = model == :mean_adjusted ? [id_col, date_col, ret_col] : [id_col, date_col, ret_col, market_col]
    rets = select(returns, needed; copycols=false)
    if any(ismissing, rets[!, date_col]) || any(ismissing, rets[!, id_col])
        rets = subset(rets, date_col => ByRow(!ismissing), id_col => ByRow(!ismissing))
    end
    issorted(rets, [id_col, date_col]) || (rets = sort(rets, [id_col, date_col]))
    _check_sorted_keys(rets[!, id_col], rets[!, date_col], "return")
    returns_by_id = groupby(rets, id_col)

    n_events = nrow(events)
    car_vec = Vector{Union{Missing, Float64}}(missing, n_events)
    bhar_vec = Vector{Union{Missing, Float64}}(missing, n_events)
    nobs_vec = zeros(Int, n_events)

    for (i, row) in enumerate(eachrow(events))
        (ismissing(row[id_col]) || ismissing(row[event_date_col])) && continue
        key = (row[id_col],)
        haskey(returns_by_id, key) || continue
        entity_rets = returns_by_id[key]
        dates = entity_rets[!, date_col]

        # Event day: first observation on or after the event date (dates are sorted)
        event_idx = searchsortedfirst(dates, row[event_date_col])
        event_idx > length(dates) && continue

        ew_start, ew_end = event_idx + event_window[1], event_idx + event_window[2]
        est_start, est_end = event_idx + estimation_window[1], event_idx + estimation_window[2]
        (ew_start < 1 || ew_end > nrow(entity_rets)) && continue
        model != :market_adjusted && (est_start < 1 || est_end > nrow(entity_rets)) && continue

        ew_rets = entity_rets[ew_start:ew_end, ret_col]
        benchmark = _normal_returns(model, entity_rets, ew_start, ew_end, est_start, est_end,
            ret_col, market_col)
        ismissing(benchmark) && continue

        car_vec[i], bhar_vec[i], nobs_vec[i] = _car_bhar(ew_rets, benchmark)
    end

    result = copy(events)
    result[!, :car] = car_vec
    result[!, :bhar] = bhar_vec
    result[!, :n_obs] = nobs_vec

    return result
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# CAR, BHAR and observation count over the event-window days that have both a return and a benchmark
function _car_bhar(ew_rets, benchmark)
    car, gross_r, gross_b, n = 0.0, 1.0, 1.0, 0
    for (r, b) in zip(ew_rets, benchmark)
        (_finite_value(r) && _finite_value(b)) || continue
        ri, bi = Float64(r), Float64(b)
        car += ri - bi
        gross_r *= 1.0 + ri
        gross_b *= 1.0 + bi
        n += 1
    end
    return n == 0 ? (missing, missing, 0) : (car, gross_r - gross_b, n)
end

# Benchmark (normal) returns over the event window, or `missing` when the estimation window has
# too few observations
function _normal_returns(model::Symbol, entity_rets, ew_start, ew_end, est_start, est_end,
    ret_col, market_col)

    if model == :market_adjusted
        return entity_rets[ew_start:ew_end, market_col]

    elseif model == :mean_adjusted
        valid_est = [Float64(r) for r in entity_rets[est_start:est_end, ret_col] if _finite_value(r)]
        length(valid_est) < 10 && return missing
        return fill(mean(valid_est), ew_end - ew_start + 1)

    elseif model == :market_model
        est_rets = entity_rets[est_start:est_end, ret_col]
        est_mkt = entity_rets[est_start:est_end, market_col]

        # Need non-missing pairs for OLS
        valid = _finite_value.(est_rets) .& _finite_value.(est_mkt)
        count(valid) < 30 && return missing

        y = Float64.(est_rets[valid])
        x = Float64.(est_mkt[valid])

        # OLS: y = α + β*x
        all(==(first(x)), x) && return missing
        x_mean, y_mean = mean(x), mean(y)
        β = sum((x .- x_mean) .* (y .- y_mean)) / sum((x .- x_mean) .^ 2)
        α = y_mean - β * x_mean

        return [ismissing(m) ? missing : α + β * m for m in entity_rets[ew_start:ew_end, market_col]]
    end
end
# --------------------------------------------------------------------------------------------------
