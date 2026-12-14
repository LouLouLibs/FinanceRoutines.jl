# --------------------------------------------------------------------------------------------------
# PortfolioUtils.jl

# Portfolio-level return calculations
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    calculate_portfolio_returns(df, ret_col, date_col;
        weighting=:value, weight_col=nothing, groups=nothing)

Calculate portfolio returns from individual stock returns.

# Arguments
- `df::AbstractDataFrame`: Panel data with stock returns
- `ret_col::Symbol`: Column name for returns
- `date_col::Symbol`: Column name for dates

# Keywords
- `weighting::Symbol=:value`: `:equal` for equal-weighted, `:value` for value-weighted
- `weight_col::Union{Nothing,Symbol}=nothing`: Column for weights (required if `weighting=:value`).
  Use a value known at the start of the period, e.g. the lagged market cap, to avoid look-ahead.
- `groups::Union{Nothing,Symbol,Vector{Symbol}}=nothing`: Optional grouping columns (e.g., size quintile)

# Returns
- `DataFrame`: Portfolio returns by date (and group if specified), with column `:port_ret`.
  `missing` when a group has no finite return (or no finite return with a positive finite weight).

# Examples
```julia
# Equal-weighted portfolio returns
df_ew = calculate_portfolio_returns(df, :ret, :datem; weighting=:equal)

# Value-weighted by last month's market cap (:l1m_mktcap from build_MSF!, or :mthprevcap from
# import_MSF_v2). Weighting by same-month market cap would use end-of-month information.
df_vw = calculate_portfolio_returns(df, :ret, :datem; weighting=:value, weight_col=:l1m_mktcap)

# Value-weighted by group (e.g., size quintile)
df_grouped = calculate_portfolio_returns(df, :ret, :datem;
    weighting=:value, weight_col=:l1m_mktcap, groups=:size_quintile)
```
"""
function calculate_portfolio_returns(df::AbstractDataFrame, ret_col::Symbol, date_col::Symbol;
    weighting::Symbol=:value,
    weight_col::Union{Nothing,Symbol}=nothing,
    groups::Union{Nothing,Symbol,Vector{Symbol}}=nothing)

    if weighting == :value && isnothing(weight_col)
        throw(ArgumentError("weight_col required for value-weighted portfolios"))
    end
    if weighting ∉ (:equal, :value)
        throw(ArgumentError("weighting must be :equal or :value, got :$weighting"))
    end

    group_cols = if isnothing(groups)
        [date_col]
    else
        vcat([date_col], groups isa Symbol ? [groups] : groups)
    end

    grouped = groupby(df, group_cols)

    # A group with no usable observation (all returns missing, or zero total weight) gets
    # `missing`, never NaN. Value weights must be positive; missing or non-positive weights drop out.
    if weighting == :equal
        return combine(grouped, ret_col => _equal_weighted_mean => :port_ret)
    else
        return combine(grouped, [ret_col, weight_col] => _value_weighted_mean => :port_ret)
    end
end
# --------------------------------------------------------------------------------------------------


# single pass, no temporary arrays (called once per portfolio-date group)
function _equal_weighted_mean(r)
    total = 0.0
    n = 0
    for ri in r
        _finite_value(ri) || continue
        total += Float64(ri)
        n += 1
    end
    return n > 0 && isfinite(total) ? total / n : missing
end

function _value_weighted_mean(r, w)
    weighted_total = 0.0
    weight_total = 0.0
    @inbounds for i in eachindex(r, w)
        ri, wi = r[i], w[i]
        (_finite_value(ri) && _finite_value(wi) && wi > 0) || continue
        weighted_total += Float64(ri) * Float64(wi)
        weight_total += Float64(wi)
    end
    weight_total > 0 && isfinite(weight_total) || return missing
    result = weighted_total / weight_total
    return isfinite(result) ? result : missing
end
# --------------------------------------------------------------------------------------------------
