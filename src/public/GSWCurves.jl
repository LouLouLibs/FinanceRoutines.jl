# --------------------------------------------------------------------------------------------------
# GSWCurves.jl

# Yields, prices, forward rates and returns from GSW parameters
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
# GSW Core Calculation Functions

# Method 1: Using GSWParameters struct (preferred for clean API)
"""
    gsw_yield(maturity, params::GSWParameters)

Calculate yield from GSW Nelson-Siegel-Svensson parameters using parameter struct.

# Arguments
- `maturity::Real`: Time to maturity in years (must be positive)
- `params::GSWParameters`: GSW parameter struct

# Returns
- `Float64`: Yield in percent (e.g., 5.0 for 5%)

# Examples
```julia
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
yield = gsw_yield(10.0, params)
```
"""
function gsw_yield(maturity::Real, params::GSWParameters)
    return gsw_yield(maturity, _extract_params(params)...)
end

# Method 2: Using individual parameters (for flexibility and backward compatibility)
"""
    gsw_yield(maturity, β₀, β₁, β₂, β₃, τ₁, τ₂)

Calculate yield from Gürkaynak-Sack-Wright Nelson-Siegel-Svensson parameters.

Computes the yield for a given maturity using the Nelson-Siegel-Svensson functional form
with the GSW parameter estimates. Automatically handles 3-factor vs 4-factor models.

# Arguments
- `maturity::Real`: Time to maturity in years (must be positive)
- `β₀::Real`: Level parameter (BETA0)
- `β₁::Real`: Slope parameter (BETA1) 
- `β₂::Real`: Curvature parameter (BETA2)
- `β₃::Union{Real,Missing}`: Second curvature parameter (BETA3) - set to 0 or missing for 3-factor model
- `τ₁::Real`: First decay parameter 
- `τ₂::Union{Real,Missing}`: Second decay parameter - can equal τ₁ for 3-factor model

# Returns
- `Float64`: Yield in percent (e.g., 5.0 for 5%)

# Throws
- `ArgumentError`: If maturity is non-positive or τ parameters are non-positive

# Examples
```julia
# Calculate 1-year yield (4-factor model)
yield = gsw_yield(1.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)

# Calculate 10-year yield (3-factor model, β₃=0)
yield = gsw_yield(10.0, 5.0, -2.0, 1.5, 0.0, 2.5, 2.5)
```

# Notes
- Based on the Nelson-Siegel-Svensson functional form
- When β₃=0 or τ₂=τ₁, degenerates to 3-factor Nelson-Siegel model
- Returns yield in percentage terms (not decimal)
- Function is vectorizable: use `gsw_yield.(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂)`
"""
function gsw_yield(maturity::Real, 
    β₀::Real, β₁::Real, β₂::Real, β₃::Union{Real,Missing}, τ₁::Real, τ₂::Union{Real,Missing})
    
    # Input validation
    if maturity <= 0
        throw(ArgumentError("Maturity must be positive, got $maturity"))
    end

    τ₁ > 0 || throw(ArgumentError("First decay parameter τ₁ must be positive"))
    ismissing(τ₂) || τ₂ > 0 || throw(ArgumentError("Second decay parameter τ₂ must be positive"))
    use_four_factor = !ismissing(β₃) && !ismissing(τ₂) && abs(β₃) > 1e-10
    
    # Nelson-Siegel-Svensson formula
    t = Float64(maturity)
    
    # Calculate decay terms
    exp_t_τ₁ = exp(-t/τ₁)
    
    # yield terms
    term1 = β₀                                           # Level
    term2 = β₁ * (1.0 - exp_t_τ₁) / (t/τ₁)               # Slope  
    term3 = β₂ * ((1.0 - exp_t_τ₁) / (t/τ₁) - exp_t_τ₁)  # First curvature
    
    # Fourth term only for 4-factor Svensson model
    term4 = if use_four_factor
        exp_t_τ₂ = exp(-t/τ₂)
        β₃ * ((1.0 - exp_t_τ₂) / (t/τ₂) - exp_t_τ₂)  # Second curvature
    else
        0.0
    end

    yield = term1 + term2 + term3 + term4

    return Float64(yield)
end

# Method 1: Using GSWParameters struct
"""
    gsw_price(maturity, params::GSWParameters; face_value=1.0)

Calculate zero-coupon bond price from GSW parameters using parameter struct.

# Arguments
- `maturity::Real`: Time to maturity in years (must be positive)
- `params::GSWParameters`: GSW parameter struct
- `face_value::Real`: Face value of the bond (default: 1.0)

# Returns
- `Float64`: Bond price

# Examples
```julia
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
price = gsw_price(10.0, params)
```
"""
function gsw_price(maturity::Real, params::GSWParameters; face_value::Real = 1.0)
    return gsw_price(maturity, _extract_params(params)..., face_value=face_value)
end

# Method 2: Using individual parameters
"""
    gsw_price(maturity, β₀, β₁, β₂, β₃, τ₁, τ₂; face_value=1.0)

Calculate zero-coupon bond price from GSW Nelson-Siegel-Svensson parameters.

Computes the price of a zero-coupon bond using the yield derived from GSW parameters.

# Arguments
- `maturity::Real`: Time to maturity in years (must be positive)
- `β₀::Real`: Level parameter (BETA0)
- `β₁::Real`: Slope parameter (BETA1)
- `β₂::Real`: Curvature parameter (BETA2) 
- `β₃::Union{Real,Missing}`: Second curvature parameter (BETA3)
- `τ₁::Real`: First decay parameter 
- `τ₂::Union{Real,Missing}`: Second decay parameter
- `face_value::Real`: Face value of the bond (default: 1.0)

# Returns
- `Float64`: Bond price

# Throws
- `ArgumentError`: If maturity is non-positive, τ parameters are non-positive, or face_value is non-positive

# Examples
```julia
# Calculate price of 1-year zero-coupon bond
price = gsw_price(1.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)

# Calculate price with different face value
price = gsw_price(1.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5, face_value=1000.0)
```

# Notes
- Uses continuous compounding: P = F * exp(-r * t)
- Yield is converted from percentage to decimal for calculation
- Function is vectorizable: use `gsw_price.(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂)`
"""
function gsw_price(maturity::Real, β₀::Real, β₁::Real, β₂::Real, β₃::Union{Real,Missing}, τ₁::Real, τ₂::Union{Real,Missing};
                   face_value::Real = 1.0)
    
    # Input validation
    if maturity <= 0
        throw(ArgumentError("Maturity must be positive, got $maturity"))
    end
    if face_value <= 0
        throw(ArgumentError("Face value must be positive, got $face_value"))
    end
    
    
    # Get yield in percentage terms
    yield_percent = gsw_yield(maturity, β₀, β₁, β₂, β₃, τ₁, τ₂)
    
    
    # GSW zero yields (SVENY) are continuously compounded: P = F * exp(-y * t)
    price = face_value * exp(-yield_percent / 100.0 * maturity)
    
    return Float64(price)
end

# Method 1: Using GSWParameters struct
"""
    gsw_forward_rate(maturity₁, maturity₂, params::GSWParameters)

Calculate the forward rate between two maturities using a GSW parameter struct.

This is the continuously compounded forward rate for borrowing from `maturity₁` to `maturity₂`,
`-ln(P(maturity₂)/P(maturity₁)) / (maturity₂ - maturity₁)`. As the two maturities get closer it
approaches the instantaneous forward rate the Fed publishes as SVENF (in percent).

# Arguments
- `maturity₁::Real`: Start maturity in years (must be positive and < maturity₂)
- `maturity₂::Real`: End maturity in years (must be positive and > maturity₁)
- `params::GSWParameters`: GSW parameter struct

# Returns
- `Float64`: Forward rate in percent (e.g. 4.5), like `gsw_yield`

# Examples
```julia
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
fwd_rate = gsw_forward_rate(2.0, 3.0, params)
```
"""
function gsw_forward_rate(maturity₁::Real, maturity₂::Real, params::GSWParameters)
    return gsw_forward_rate(maturity₁, maturity₂, _extract_params(params)...)
end

# Method 2: Using individual parameters
"""
    gsw_forward_rate(maturity₁, maturity₂, β₀, β₁, β₂, β₃, τ₁, τ₂)

Calculate the forward rate between two maturities using GSW parameters.

This is the continuously compounded forward rate for borrowing from `maturity₁` to `maturity₂`,
`-ln(P(maturity₂)/P(maturity₁)) / (maturity₂ - maturity₁)`. As the two maturities get closer it
approaches the instantaneous forward rate the Fed publishes as SVENF (in percent).

# Arguments
- `maturity₁::Real`: Start maturity in years (must be positive and < maturity₂)
- `maturity₂::Real`: End maturity in years (must be positive and > maturity₁)
- `β₀, β₁, β₂, β₃, τ₁, τ₂`: GSW parameters

# Returns
- `Float64`: Forward rate in percent (e.g. 4.5), like `gsw_yield`

# Examples
```julia
# Calculate 1-year forward rate starting in 2 years
fwd_rate = gsw_forward_rate(2.0, 3.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
```
"""
function gsw_forward_rate(maturity₁::Real, maturity₂::Real, 
    β₀::Real, β₁::Real, β₂::Real, β₃::Union{Real,Missing}, τ₁::Real, τ₂::Union{Real,Missing})
    
    if maturity₁ <= 0 || maturity₂ <= maturity₁
        throw(ArgumentError("Must have 0 < maturity₁ < maturity₂, got maturity₁=$maturity₁, maturity₂=$maturity₂"))
    end
    
    
    # Get prices at both maturities
    p₁ = gsw_price(maturity₁, β₀, β₁, β₂, β₃, τ₁, τ₂)
    p₂ = gsw_price(maturity₂, β₀, β₁, β₂, β₃, τ₁, τ₂)
    
    
    # Continuously compounded forward rate: f = -ln(P₂/P₁) / (T₂ - T₁), in percent like gsw_yield
    return Float64(-100 * log(p₂ / p₁) / (maturity₂ - maturity₁))
end

# ------------------------------------------------------------------------------------------
# Vectorized convenience functions
# ------------------------------------------------------------------------------------------

"""
    gsw_yield_curve(maturities, params::GSWParameters)

Calculate yields for multiple maturities using GSW parameter struct.

# Arguments
- `maturities::AbstractVector{<:Real}`: Vector of maturities in years
- `params::GSWParameters`: GSW parameter struct

# Returns
- `Vector{Float64}`: Vector of yields in percent

# Examples
```julia
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
maturities = [0.25, 0.5, 1, 2, 5, 10, 30]
yields = gsw_yield_curve(maturities, params)
```
"""
function gsw_yield_curve(maturities::AbstractVector{<:Real}, params::GSWParameters)
    return gsw_yield.(maturities, Ref(params))
end

"""
    gsw_yield_curve(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂)

Calculate yields for multiple maturities using GSW parameters.

# Arguments
- `maturities::AbstractVector{<:Real}`: Vector of maturities in years
- `β₀, β₁, β₂, β₃, τ₁, τ₂`: GSW parameters

# Returns
- `Vector{Float64}`: Vector of yields in percent

# Examples
```julia
maturities = [0.25, 0.5, 1, 2, 5, 10, 30]
yields = gsw_yield_curve(maturities, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
```
"""
function gsw_yield_curve(maturities::AbstractVector{<:Real}, β₀::Real, β₁::Real, β₂::Real, β₃::Union{Real,Missing}, τ₁::Real, τ₂::Union{Real,Missing})
    return gsw_yield.(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂)
end

"""
    gsw_price_curve(maturities, params::GSWParameters; face_value=1.0)

Calculate zero-coupon bond prices for multiple maturities using GSW parameter struct.

# Arguments
- `maturities::AbstractVector{<:Real}`: Vector of maturities in years
- `params::GSWParameters`: GSW parameter struct
- `face_value::Real`: Face value of bonds (default: 1.0)

# Returns
- `Vector{Float64}`: Vector of bond prices

# Examples
```julia
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
maturities = [0.25, 0.5, 1, 2, 5, 10, 30]
prices = gsw_price_curve(maturities, params)
```
"""
function gsw_price_curve(maturities::AbstractVector{<:Real}, params::GSWParameters; face_value::Real = 1.0)
    return gsw_price.(maturities, Ref(params), face_value=face_value)
end

"""
    gsw_price_curve(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂; face_value=1.0)

Calculate zero-coupon bond prices for multiple maturities using GSW parameters.

# Arguments
- `maturities::AbstractVector{<:Real}`: Vector of maturities in years
- `β₀, β₁, β₂, β₃, τ₁, τ₂`: GSW parameters
- `face_value::Real`: Face value of bonds (default: 1.0)

# Returns
- `Vector{Float64}`: Vector of bond prices

# Examples
```julia
maturities = [0.25, 0.5, 1, 2, 5, 10, 30]
prices = gsw_price_curve(maturities, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
```
"""
function gsw_price_curve(maturities::AbstractVector{<:Real}, β₀::Real, β₁::Real, β₂::Real, β₃::Union{Real,Missing}, τ₁::Real, τ₂::Union{Real,Missing};
                        face_value::Real = 1.0)
    return gsw_price.(maturities, β₀, β₁, β₂, β₃, τ₁, τ₂, face_value=face_value)
end
# --------------------------------------------------------------------------------------------------




# --------------------------------------------------------------------------------------------------
# Return calculation functions
# ------------------------------------------------------------------------------------------

# Method 1: Using individual parameters
"""
    gsw_return(maturity, β₀_t, β₁_t, β₂_t, β₃_t, τ₁_t, τ₂_t, 
               β₀_t₋₁, β₁_t₋₁, β₂_t₋₁, β₃_t₋₁, τ₁_t₋₁, τ₂_t₋₁;
               frequency=:daily, return_type=:log)

Calculate bond return between two periods using GSW parameters.

Computes the return on a zero-coupon bond between two time periods by comparing
the price today (with aged maturity) to the price in the previous period.
At maturity the payoff is face value. Holding periods beyond maturity are rejected.

# Arguments
- `maturity::Real`: Original maturity of the bond in years
- `β₀_t, β₁_t, β₂_t, β₃_t, τ₁_t, τ₂_t`: GSW parameters at time t
- `β₀_t₋₁, β₁_t₋₁, β₂_t₋₁, β₃_t₋₁, τ₁_t₋₁, τ₂_t₋₁`: GSW parameters at time t-1
- `frequency::Symbol`: Return frequency (:daily, :monthly, :annual)
- `return_type::Symbol`: :log for log returns, :arithmetic for simple returns
- `holding_period::Union{Nothing,Real}`: Time between the two observations in years, used to
  age the bond (e.g. `3/365.25` from Friday to Monday). Default `nothing` uses a fixed step for
  `frequency`: 1/360 (daily), 1/12 (monthly), 1 (annual)

# Returns
- `Float64`: Bond return

# Examples
```julia
# Daily log return on 10-year bond
ret = gsw_return(10.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5,  # today's params
                      4.9, -1.9, 1.4, 0.9, 2.4, 0.6)   # yesterday's params

# Monthly arithmetic return
ret = gsw_return(5.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5,
                     4.9, -1.9, 1.4, 0.9, 2.4, 0.6,
                     frequency=:monthly, return_type=:arithmetic)
```
"""
function gsw_return(maturity::Real, 
                   β₀_t::Real, β₁_t::Real, β₂_t::Real, β₃_t::Union{Real,Missing}, τ₁_t::Real, τ₂_t::Union{Real,Missing},
                   β₀_t₋₁::Real, β₁_t₋₁::Real, β₂_t₋₁::Real, β₃_t₋₁::Union{Real,Missing}, τ₁_t₋₁::Real, τ₂_t₋₁::Union{Real,Missing};
                   frequency::Symbol = :daily,
                   return_type::Symbol = :log,
                   holding_period::Union{Nothing, Real} = nothing)

    # Input validation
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
    
    # Time the bond ages between the two observations (years): the actual holding period when
    # given (gsw_add_returns! passes the gap between dates), else a fixed step for the frequency
    Δt = if !isnothing(holding_period)
        holding_period > 0 || throw(ArgumentError("holding_period must be positive, got $holding_period"))
        holding_period
    elseif frequency == :daily
        1/360  # Using 360-day year convention
    elseif frequency == :monthly
        1/12
    elseif frequency == :annual
        1.0
    end
    
    # Calculate prices
    # P_t: Price today of bond with remaining maturity (maturity - Δt)
    Δt <= maturity || throw(ArgumentError("holding_period exceeds the bond maturity"))
    aged_maturity = maturity - Δt
    price_today = iszero(aged_maturity) ? 1.0 : gsw_price(aged_maturity, β₀_t, β₁_t, β₂_t, β₃_t, τ₁_t, τ₂_t)
    
    # P_t₋₁: Price yesterday of bond with original maturity  
    price_previous = gsw_price(maturity, β₀_t₋₁, β₁_t₋₁, β₂_t₋₁, β₃_t₋₁, τ₁_t₋₁, τ₂_t₋₁)
    
    
    # Calculate return
    if return_type == :log
        return log(price_today / price_previous)
    else  # arithmetic
        return (price_today - price_previous) / price_previous
    end
end


# Method 2: Using GSWParameters structs
"""
    gsw_return(maturity, params_t::GSWParameters, params_t₋₁::GSWParameters;
               frequency=:daily, return_type=:log, holding_period=nothing)

Calculate bond return between two periods using GSW parameter structs.

# Arguments
- `maturity::Real`: Original maturity of the bond in years
- `params_t::GSWParameters`: GSW parameters at time t
- `params_t₋₁::GSWParameters`: GSW parameters at time t-1
- `frequency::Symbol`: Return frequency (:daily, :monthly, :annual)
- `return_type::Symbol`: :log for log returns, :arithmetic for simple returns

# Returns
- `Float64`: Bond return

# Examples
```julia
params_today = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
params_yesterday = GSWParameters(4.9, -1.9, 1.4, 0.9, 2.4, 0.6)
ret = gsw_return(10.0, params_today, params_yesterday)
```
"""
function gsw_return(maturity::Real, params_t::GSWParameters, params_t₋₁::GSWParameters;
                   frequency::Symbol = :daily, return_type::Symbol = :log,
                   holding_period::Union{Nothing, Real} = nothing)
    return gsw_return(maturity, _extract_params(params_t)..., _extract_params(params_t₋₁)...,
                     frequency=frequency, return_type=return_type, holding_period=holding_period)
end
# --------------------------------------------------------------------------------------------------



# Method 1: Using GSWParameters structs
"""
    gsw_excess_return(maturity, params_t::GSWParameters, params_t₋₁::GSWParameters; 
                      risk_free_maturity=0.25, frequency=:daily, return_type=:log)

Calculate excess return of a bond over the risk-free rate using GSW parameter structs.

# Arguments
- `maturity::Real`: Original maturity of the bond in years
- `params_t::GSWParameters`: GSW parameters at time t
- `params_t₋₁::GSWParameters`: GSW parameters at time t-1
- `risk_free_maturity::Real`: Maturity for risk-free rate calculation (default: 0.25 for 3-month)
- `frequency::Symbol`: Return frequency (:daily, :monthly, :annual)
- `return_type::Symbol`: :log for log returns, :arithmetic for simple returns

# Returns
- `Float64`: Excess return (bond return - risk-free return)

# Examples
```julia
params_today = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
params_yesterday = GSWParameters(4.9, -1.9, 1.4, 0.9, 2.4, 0.6)
excess_ret = gsw_excess_return(10.0, params_today, params_yesterday)
```
"""
function gsw_excess_return(maturity::Real, params_t::GSWParameters, params_t₋₁::GSWParameters;
                          risk_free_maturity::Real = 0.25,
                          frequency::Symbol = :daily,
                          return_type::Symbol = :log,
                          holding_period::Union{Nothing, Real} = nothing)
    return gsw_excess_return(maturity, _extract_params(params_t)..., _extract_params(params_t₋₁)...,
                            risk_free_maturity=risk_free_maturity, frequency=frequency,
                            return_type=return_type, holding_period=holding_period)
end

# Method 2: Using individual parameters
"""
    gsw_excess_return(maturity, β₀_t, β₁_t, β₂_t, β₃_t, τ₁_t, τ₂_t,
                      β₀_t₋₁, β₁_t₋₁, β₂_t₋₁, β₃_t₋₁, τ₁_t₋₁, τ₂_t₋₁;
                      risk_free_maturity=0.25, frequency=:daily, return_type=:log)

Calculate excess return of a bond over the risk-free rate.

# Arguments
- Same as `gsw_return` (including `holding_period`) plus:
- `risk_free_maturity::Real`: Maturity of the risk-free yield (default: 0.25 for 3-month)

The risk-free return is known at the start of the period: the `risk_free_maturity` zero yield
on the previous date, accrued over the holding period, `y_{t-1}(risk_free_maturity) · Δt` (log;
`exp(·) - 1` for arithmetic returns). GSW fits are less reliable below about one year, so treat
short `risk_free_maturity` values with care, or subtract your own risk-free series from
`gsw_return` instead.

# Returns
- `Float64`: Excess return (bond return - risk-free return)
"""
function gsw_excess_return(maturity::Real,
                          β₀_t::Real, β₁_t::Real, β₂_t::Real, β₃_t::Union{Real,Missing}, τ₁_t::Real, τ₂_t::Union{Real,Missing},
                          β₀_t₋₁::Real, β₁_t₋₁::Real, β₂_t₋₁::Real, β₃_t₋₁::Union{Real,Missing}, τ₁_t₋₁::Real, τ₂_t₋₁::Union{Real,Missing};
                          risk_free_maturity::Real = 0.25,
                          frequency::Symbol = :daily,
                          return_type::Symbol = :log,
                          holding_period::Union{Nothing, Real} = nothing)

    # Calculate bond return
    bond_return = gsw_return(maturity, β₀_t, β₁_t, β₂_t, β₃_t, τ₁_t, τ₂_t,
                            β₀_t₋₁, β₁_t₋₁, β₂_t₋₁, β₃_t₋₁, τ₁_t₋₁, τ₂_t₋₁,
                            frequency=frequency, return_type=return_type,
                            holding_period=holding_period)

    # Risk-free return: known at the start of the period, i.e. the `risk_free_maturity` zero yield
    # on the previous date accrued over the holding period (continuous compounding)
    rf_yield = gsw_yield(risk_free_maturity, β₀_t₋₁, β₁_t₋₁, β₂_t₋₁, β₃_t₋₁, τ₁_t₋₁, τ₂_t₋₁)
    Δt = something(holding_period, frequency == :daily ? 1/360 : frequency == :monthly ? 1/12 : 1.0)
    rf_log = rf_yield / 100 * Δt
    rf_return = return_type == :log ? rf_log : expm1(rf_log)

    return bond_return - rf_return
end
# --------------------------------------------------------------------------------------------------

