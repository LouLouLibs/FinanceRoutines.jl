# --------------------------------------------------------------------------------------------------
# GSWDataFrames.jl

# DataFrame wrappers: add yields, prices and returns to a table of GSW parameters
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# --------------------------------------------------------------------------------------------------
# GSW DataFrame Wrapper Functions
# ------------------------------------------------------------------------------------------
"""
    gsw_add_yields!(df, maturities; validate=true)

Add yield calculations to a DataFrame containing GSW parameters.

Adds columns with yields for specified maturities using the Nelson-Siegel-Svensson 
model parameters in the DataFrame.

# Arguments
- `df::DataFrame`: DataFrame containing GSW parameters (must have columns: BETA0, BETA1, BETA2, BETA3, TAU1, TAU2)
- `maturities::Union{Real, AbstractVector{<:Real}}`: Maturity or vector of maturities in years
- `validate::Bool`: Whether to validate DataFrame structure (default: true)

# Returns
- `DataFrame`: Modified DataFrame with additional yield columns named `yield_Xy` (e.g., `yield_1y`, `yield_10y`)

# Examples
```julia
df = import_gsw_parameters()

# Add single maturity
gsw_add_yields!(df, 10.0)

# Add multiple maturities  
gsw_add_yields!(df, [1, 2, 5, 10, 30])

# Add with custom maturity (fractional)
gsw_add_yields!(df, [0.25, 0.5, 1.0])
```

# Notes
- Modifies the DataFrame in place
- Column names use format: `yield_Xy` where X is the maturity
- Handles missing parameter values gracefully
- Validates required columns are present
"""
function gsw_add_yields!(df::DataFrame, maturities::Union{Real, AbstractVector{<:Real}}; 
                    validate::Bool = true)
    
    if validate
        _validate_gsw_dataframe(df)
    end
    
    # Ensure maturities is a vector
    mat_vector = maturities isa Real ? [maturities] : collect(maturities)
    
    # Validate maturities
    if any(m -> m <= 0, mat_vector)
        throw(ArgumentError("All maturities must be positive"))
    end
    
    # Add yield columns using GSWParameters struct
    for maturity in mat_vector
        col_name = _maturity_to_column_name("yield", maturity)
        
        transform!(df, 
            AsTable([:BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2]) => 
            ByRow(function(params)
                gsw_params = GSWParameters(params)
                if ismissing(gsw_params)
                    return missing
                else
                    return gsw_yield(maturity, gsw_params)
                end
            end) => col_name)
    end
    
    return df
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    gsw_add_prices!(df, maturities; face_value=100.0, validate=true)

Add zero-coupon bond price calculations to a DataFrame containing GSW parameters.

# Arguments
- `df::DataFrame`: DataFrame containing GSW parameters
- `maturities::Union{Real, AbstractVector{<:Real}}`: Maturity or vector of maturities in years
- `face_value::Real`: Face value of bonds (default: 100.0)
- `validate::Bool`: Whether to validate DataFrame structure (default: true)

# Returns
- `DataFrame`: Modified DataFrame with additional price columns named `price_Xy`

# Examples
```julia
df = import_gsw_parameters()

# Add prices for multiple maturities
gsw_add_prices!(df, [1, 5, 10])

# Add prices with different face value
gsw_add_prices!(df, 10.0, face_value=1000.0)
```
"""
function gsw_add_prices!(df::DataFrame, maturities::Union{Real, AbstractVector{<:Real}}; 
                    face_value::Real = 100.0, validate::Bool = true)
    
    if validate
        _validate_gsw_dataframe(df)
    end
    
    if face_value <= 0
        throw(ArgumentError("Face value must be positive, got $face_value"))
    end
    
    # Ensure maturities is a vector
    mat_vector = maturities isa Real ? [maturities] : collect(maturities)
    
    # Validate maturities
    if any(m -> m <= 0, mat_vector)
        throw(ArgumentError("All maturities must be positive"))
    end
    
    # Add price columns using GSWParameters struct
    for maturity in mat_vector
        col_name = _maturity_to_column_name("price", maturity)
        
        transform!(df, 
            AsTable([:BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2]) => 
            ByRow(function(params)
                gsw_params = GSWParameters(params)
                if ismissing(gsw_params)
                    return missing
                else
                    return gsw_price(maturity, gsw_params, face_value=face_value)
                end
            end) => col_name)
    end
    
    return df
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    gsw_add_returns!(df, maturity; frequency=:daily, return_type=:log, validate=true)

Add bond return calculations to a DataFrame containing GSW parameters.

Calculates returns by comparing bond prices across time periods. Rows need one date each
(the DataFrame is sorted by date in place).

# Arguments
- `df::DataFrame`: DataFrame containing GSW parameters and dates (must have :date column)
- `maturity::Real`: Bond maturity in years
- `frequency::Symbol`: Return frequency (:daily, :monthly, :annual)
- `return_type::Symbol`: :log for log returns, :arithmetic for simple returns
- `validate::Bool`: Whether to validate DataFrame structure (default: true)

# Returns
- `DataFrame`: Modified DataFrame with return column named `ret_Xy_frequency` 
  (e.g., `ret_10y_daily`, `ret_5y_monthly`)

# Examples
```julia
df = import_gsw_parameters()

# Add daily log returns for 10-year bond
gsw_add_returns!(df, 10.0)

# Add monthly arithmetic returns for 5-year bond  
gsw_add_returns!(df, 5.0, frequency=:monthly, return_type=:arithmetic)
```

# Notes
- Each return runs from a lag observation to the row's date. The lag is the earlier row whose
  date is closest to one `frequency` period before:
  - `:daily`: the previous valid observation within seven calendar days, skipping holidays
  - `:monthly`: about one month earlier. On month-end rows this is the previous month-end;
    on daily rows it gives rolling one-month returns
  - `:annual`: about one year earlier
- The bond ages by the actual time between the two dates (days / 365.25).
  A holding period longer than the maturity gives `missing`.
- Missing parameters or no eligible lag give `missing`. Monthly and annual observations
  must be within half a period of the target date.
"""
function gsw_add_returns!(df::DataFrame, maturity::Real; 
                     frequency::Symbol = :daily, 
                     return_type::Symbol = :log,
                     validate::Bool = true)
    
    if validate
        _validate_gsw_dataframe(df, check_date=true)
    end
    
    if maturity <= 0
        throw(ArgumentError("Maturity must be positive, got $maturity"))
    end
    
    valid_frequencies = [:daily, :monthly, :annual]
    if frequency ∉ valid_frequencies
        throw(ArgumentError("frequency must be one of $valid_frequencies, got $frequency"))
    end
    
    valid_return_types = [:log, :arithmetic]
    if return_type ∉ valid_return_types
        throw(ArgumentError("return_type must be one of $valid_return_types, got $return_type"))
    end
    
    # Sort by date to ensure proper time series order
    sort!(df, :date)

    # Each row's return runs from its lag observation (see _gsw_lag_index) to the row's date;
    # the bond ages by the actual time between the two dates
    col_name = Symbol(string(_maturity_to_column_name("ret", maturity)) * "_" * string(frequency))
    df[!, col_name] = _gsw_period_returns(df, frequency) do params_t, params_lag, Δt
        Δt > maturity && return missing
        gsw_return(maturity, params_t, params_lag;
                   frequency=frequency, return_type=return_type, holding_period=Δt)
    end
    
    return df
end
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
# Lag selection for gsw_add_returns! / gsw_add_excess_returns!
#
# For each row, the lag observation is the EARLIER row whose date is closest to `date - period`
# (period = 1 day, 1 month or 1 year). So:
#   - daily: the previous valid row within seven days (Monday → Friday, skipping holidays)
#   - monthly on month-end rows: Feb 28 → Jan 31; monthly on daily rows: rolling one-month returns
# Monthly and annual lags tolerate half a period of drift. A lag of 0 means no return.
# `dates` must be sorted and unique.
function _gsw_lag_index(dates::AbstractVector{<:Date}, frequency::Symbol)
    n = length(dates)
    lag = zeros(Int, n)
    if frequency == :daily
        for i in 2:n
            dates[i] - dates[i-1] <= _GSW_DAILY_GAP && (lag[i] = i - 1)
        end
        return lag
    end
    period, tolerance = frequency == :monthly ? (Month(1), 15) : (Dates.Year(1), 183)
    for i in 2:n
        target = dates[i] - period
        j = searchsortedlast(dates, target)    # last row on or before the target
        best, best_dist = 0, typemax(Int)
        for k in (j, j + 1)                    # closest row on either side of the target
            1 <= k < i || continue
            dist = abs(Dates.value(dates[k] - target))
            dist < best_dist && ((best, best_dist) = (k, dist))
        end
        best_dist <= tolerance && (lag[i] = best)
    end
    return lag
end

# Apply `f(params_t, params_lag, holding_period_years)` to every row that has a lag observation
function _gsw_period_returns(f, df::DataFrame, frequency::Symbol)
    any(ismissing, df.date) && throw(ArgumentError("return calculations require non-missing dates"))
    allunique(df.date) ||
        throw(ArgumentError("return calculations need one row per date; found duplicate dates"))
    params = [GSWParameters(r) for r in eachrow(df)]
    # Lags are chosen among rows that have parameters: the Fed file keeps market holidays as
    # rows with missing parameters, and the day after a holiday should start from the day before it
    valid = findall(!ismissing, params)
    lag = _gsw_lag_index(disallowmissing(df.date[valid]), frequency)
    out = Vector{Union{Missing, Float64}}(missing, nrow(df))
    for (k, i) in enumerate(valid)
        lag[k] == 0 && continue
        l = valid[lag[k]]
        holding_period = Dates.value(df.date[i] - df.date[l]) / 365.25
        out[i] = f(params[i], params[l], holding_period)
    end
    return out
end

# --------------------------------------------------------------------------------------------------
"""
    gsw_add_excess_returns!(df, maturity; risk_free_maturity=0.25, frequency=:daily, return_type=:log, validate=true)

Add excess return calculations (bond return - risk-free return) to DataFrame.

# Arguments  
- Same as `gsw_add_returns!` plus:
- `risk_free_maturity::Real`: Maturity of the risk-free yield (default: 0.25 for 3-month). The
  risk-free return is that yield on the lag date accrued over the holding period (see
  [`gsw_excess_return`](@ref))

# Returns
- `DataFrame`: Modified DataFrame with excess return column named `excess_ret_Xy_frequency`
"""
function gsw_add_excess_returns!(df::DataFrame, maturity::Real; 
                            risk_free_maturity::Real = 0.25,
                            frequency::Symbol = :daily,
                            return_type::Symbol = :log,
                            validate::Bool = true)
                            
    if validate
        _validate_gsw_dataframe(df, check_date=true)
    end

    if maturity <= 0
        throw(ArgumentError("Maturity must be positive, got $maturity"))
    end

    valid_frequencies = [:daily, :monthly, :annual]
    if frequency ∉ valid_frequencies
        throw(ArgumentError("frequency must be one of $valid_frequencies, got $frequency"))
    end

    valid_return_types = [:log, :arithmetic]
    if return_type ∉ valid_return_types
        throw(ArgumentError("return_type must be one of $valid_return_types, got $return_type"))
    end

    # Sort by date to ensure proper time series order
    sort!(df, :date)

    excess_col = Symbol(string(_maturity_to_column_name("excess_ret", maturity)) * "_" * string(frequency))
    df[!, excess_col] = _gsw_period_returns(df, frequency) do params_t, params_lag, Δt
        Δt > maturity && return missing
        gsw_excess_return(maturity, params_t, params_lag;
                          risk_free_maturity=risk_free_maturity,
                          frequency=frequency, return_type=return_type, holding_period=Δt)
    end

    return df
end
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
# Convenience functions
# --------------------------------------------------------------------------------------------------
"""
    gsw_curve_snapshot(params::GSWParameters; maturities=[0.25, 0.5, 1, 2, 5, 10, 30])

Create a snapshot DataFrame of yields and prices for GSW parameters using parameter struct.

# Arguments
- `params::GSWParameters`: GSW parameter struct
- `maturities::AbstractVector`: Vector of maturities to calculate (default: standard curve)

# Returns  
- `DataFrame`: Contains columns :maturity, :yield, :price

# Examples
```julia
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
curve = gsw_curve_snapshot(params)

# Custom maturities
curve = gsw_curve_snapshot(params, maturities=[0.5, 1, 3, 5, 7, 10, 20, 30])
```
"""
function gsw_curve_snapshot(params::GSWParameters; 
                           maturities::AbstractVector = [0.25, 0.5, 1, 2, 5, 10, 30])
    
    yields = gsw_yield_curve(maturities, params)
    prices = gsw_price_curve(maturities, params)
    
    return DataFrame(
        maturity = maturities,
        yield = yields,
        price = prices
    )
end

"""
    gsw_curve_snapshot(β₀, β₁, β₂, β₃, τ₁, τ₂; maturities=[0.25, 0.5, 1, 2, 5, 10, 30])

Create a snapshot DataFrame of yields and prices for a single date's GSW parameters.

# Arguments
- `β₀, β₁, β₂, β₃, τ₁, τ₂`: GSW parameters for a single date
- `maturities::AbstractVector`: Vector of maturities to calculate (default: standard curve)

# Returns  
- `DataFrame`: Contains columns :maturity, :yield, :price

# Examples
```julia
# Create yield curve snapshot
curve = gsw_curve_snapshot(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)

# Custom maturities
curve = gsw_curve_snapshot(5.0, -2.0, 1.5, 0.8, 2.5, 0.5, 
                          maturities=[0.5, 1, 3, 5, 7, 10, 20, 30])
```
"""
function gsw_curve_snapshot(β₀::Real, β₁::Real, β₂::Real, β₃::Union{Real,Missing}, τ₁::Real, τ₂::Union{Real,Missing};
                           maturities::AbstractVector = [0.25, 0.5, 1, 2, 5, 10, 30])
    
    yields = gsw_yield_curve(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂)
    prices = gsw_price_curve(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂)
    
    return DataFrame(
        maturity = maturities,
        yield = yields,
        price = prices
    )
end

# ------------------------------------------------------------------------------------------
# Internal helper functions  
# ------------------------------------------------------------------------------------------
"""
    _validate_gsw_dataframe(df; check_date=false)

Validate that DataFrame has required GSW parameter columns.
"""
function _validate_gsw_dataframe(df::DataFrame; check_date::Bool = false)
    required_cols = [:BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2]
    missing_cols = setdiff(required_cols, propertynames(df))
    
    if !isempty(missing_cols)
        throw(ArgumentError("DataFrame missing required GSW parameter columns: $missing_cols"))
    end
    
    if check_date && :date ∉ propertynames(df)
        throw(ArgumentError("DataFrame must contain :date column for return calculations"))
    end
    
    if nrow(df) == 0
        throw(ArgumentError("DataFrame is empty"))
    end
end

"""
    _maturity_to_column_name(prefix, maturity)

Convert maturity to standardized column name.
"""
function _maturity_to_column_name(prefix::String, maturity::Real)
    # Handle fractional maturities nicely
    if maturity == floor(maturity)
        return Symbol("$(prefix)_$(Int(maturity))y")
    else
        # For fractional, use decimal but clean up trailing zeros
        maturity_str = string(maturity)
        maturity_str = replace(maturity_str, r"\.?0+$" => "")  # Remove trailing zeros
        return Symbol("$(prefix)_$(maturity_str)y")
    end
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Deprecated names (before v0.7 these were unexported and had no gsw_ prefix)
for (old, new) in ((:add_yields!, :gsw_add_yields!), (:add_prices!, :gsw_add_prices!),
                   (:add_returns!, :gsw_add_returns!), (:add_excess_returns!, :gsw_add_excess_returns!))
    @eval function $old(args...; kwargs...)
        Base.depwarn($("`$old` is deprecated; use `$new`"), $(QuoteNode(old)))
        return $new(args...; kwargs...)
    end
end
# --------------------------------------------------------------------------------------------------
