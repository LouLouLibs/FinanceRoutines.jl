# --------------------------------------------------------------------------------------------------
# ImportYields.jl

# Collection of functions that import Treasury Yields data
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# GSW Parameter Type Definition
# --------------------------------------------------------------------------------------------------

"""
    GSWParameters

Structure to hold Gürkaynak-Sack-Wright Nelson-Siegel-Svensson model parameters.

# Fields
- `β₀::Float64`: Level parameter (BETA0)
- `β₁::Float64`: Slope parameter (BETA1) 
- `β₂::Float64`: Curvature parameter (BETA2)
- `β₃::Float64`: Second curvature parameter (BETA3) - may be missing if model uses 3-factor version
- `τ₁::Float64`: First decay parameter (TAU1, must be positive)
- `τ₂::Float64`: Second decay parameter (TAU2, must be positive) - may be missing if model uses 3-factor version

# Examples
```julia
# Create GSW parameters manually (4-factor model)
params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)

# Create GSW parameters for 3-factor model (when τ₂/β₃ are missing)
params_3factor = GSWParameters(5.0, -2.0, 1.5, missing, 2.5, missing)

# Create from DataFrame row
df = import_gsw_parameters()
params = GSWParameters(df[1, :])  # First row

# Access individual parameters
println("Level: ", params.β₀)
println("Slope: ", params.β₁)
```

# Notes
- Constructor validates that available decay parameters are positive
- Handles missing values for τ₂ and β₃ (common when using 3-factor Nelson-Siegel model)
- When τ₂ or β₃ are missing, the model degenerates to the 3-factor Nelson-Siegel form
- Can be constructed from DataFrameRow for convenience
"""
struct GSWParameters
    β₀::Float64                  # Level
    β₁::Float64                  # Slope
    β₂::Float64                  # Curvature 1
    β₃::Union{Float64, Missing}  # Curvature 2 (may be missing for 3-factor model)
    τ₁::Float64                  # Decay 1 (must be positive)
    τ₂::Union{Float64, Missing}  # Decay 2 (may be missing for 3-factor model)

    # Inner constructor with validation
    # Returns `missing` (not a GSWParameters) when core fields are missing
    function GSWParameters(β₀, β₁, β₂, β₃, τ₁, τ₂)

        # Check if core parameters are missing — return missing instead of constructing
        if ismissing(β₀) || ismissing(β₁) || ismissing(β₂) || ismissing(τ₁)
            return missing
        end

        # Validate that decay parameters are positive
        if τ₁ <= 0
            throw(ArgumentError("First decay parameter τ₁ must be positive, got τ₁=$τ₁"))
        end
        if !ismissing(τ₂) && τ₂ <= 0
            throw(ArgumentError("Second decay parameter τ₂ must be positive when present, got τ₂=$τ₂"))
        end

        new(
            Float64(β₀), Float64(β₁), Float64(β₂),
            ismissing(β₃) ? missing : Float64(β₃),
            Float64(τ₁),
            ismissing(τ₂) ? missing : Float64(τ₂)
        )
    end
end

# Convenience constructors
"""
    GSWParameters(row::Union{DataFrameRow, NamedTuple})

Read the six GSW parameters using the same missing-value codes as the Fed importer.
Missing core parameters yield `missing`. Missing BETA3 or TAU2 selects the three-factor model.
"""
function GSWParameters(row::Union{DataFrameRow, NamedTuple})
    return GSWParameters(_safe_parse_float(row.BETA0), _safe_parse_float(row.BETA1),
                         _safe_parse_float(row.BETA2), _safe_parse_float(row.BETA3),
                         _safe_parse_float(row.TAU1), _safe_parse_float(row.TAU2))
end


"""
    is_three_factor_model(params::GSWParameters)

Check if GSW parameters represent a 3-factor Nelson-Siegel model (missing β₃ and τ₂).

# Returns
- `Bool`: true if this is a 3-factor model, false if 4-factor Svensson model
"""
function is_three_factor_model(params::GSWParameters)
    return ismissing(params.β₃) || ismissing(params.τ₂)
end

# Helper function to extract parameters as tuple, handling missing values
"""
    _extract_params(params::GSWParameters)

Extract parameters as tuple for use in calculation functions.
For 3-factor models, uses τ₁ for both decay parameters and sets β₃=0.
"""
function _extract_params(params::GSWParameters)
    # Handle 3-factor vs 4-factor models
    if is_three_factor_model(params)
        # For 3-factor model: set β₃=0 and use τ₁ for both decay parameters
        β₃ = 0.0
        τ₂ = ismissing(params.τ₂) ? params.τ₁ : params.τ₂
    else
        β₃ = params.β₃
        τ₂ = params.τ₂
    end
    
    return (params.β₀, params.β₁, params.β₂, β₃, params.τ₁, τ₂)
end
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
"""
    import_gsw_parameters(; date_range=nothing, additional_variables=Symbol[], validate=true,
                          path=nothing) -> DataFrame

Import Gürkaynak-Sack-Wright (GSW) yield curve parameters from the Federal Reserve.

Downloads the daily GSW yield curve parameter estimates from the Fed's website and returns
a cleaned DataFrame with the Nelson-Siegel-Svensson model parameters.

# Arguments
- `date_range::Union{Nothing, Tuple{Date, Date}}`: Optional date range for filtering data.
  If `nothing`, returns all available data. Default: `nothing`
- `additional_variables::Vector{Symbol}`: other columns of the Fed's file to keep, e.g.
  `[:SVENY10, :SVENF10]` (see Notes). Default: none
- `validate::Bool`: Whether to validate input parameters and data quality. Default: `true`
- `path`: a copy of the Fed's `feds200628.csv` already on disk; read instead of downloading.
  Default: `nothing` (download)

# Returns
- `DataFrame`: Contains columns `:date`, `:BETA0`, `:BETA1`, `:BETA2`, `:BETA3`, `:TAU1`, `:TAU2`,
  then the `additional_variables` found in the file

# Throws
- `ArgumentError`: if `path` does not exist, or no data fall in the date range
- `ErrorException`: if the download fails (the message keeps the URL and the cause), or a value in
  the file is neither a number nor a missing-value marker

# Examples
```julia
# Import all available data
df = import_gsw_parameters()

# Import data for specific date range
df = import_gsw_parameters(date_range=(Date("2020-01-01"), Date("2023-12-31")))

# Keep a copy and read it offline later
download("https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv", "feds200628.csv")
df = import_gsw_parameters(path="feds200628.csv")
```

# Notes
- Data source: Federal Reserve Board, <https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv>
  (Gürkaynak, Sack and Wright, 2007)
- The GSW model uses the Nelson-Siegel-Svensson functional form
- `NA` and the Fed's `-999.99` marker become `missing`; any other value that is not a number is an error
- Data is automatically sorted by date
- Additional variables:
  - Zero-coupon yield,Continuously Compounded,SVENYXX
  - Par yield,Coupon-Equivalent,SVENPYXX
  - Instantaneous forward rate,Continuously Compounded,SVENFXX
  - One-year forward rate,Coupon-Equivalent,SVEN1FXX

"""
function import_gsw_parameters(;
    date_range::Union{Nothing, Tuple{Date, Date}} = nothing,
    additional_variables::Vector{Symbol}=Symbol[],
    validate::Bool = true,
    path::Union{Nothing, AbstractString} = nothing)

    url_gsw = "https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv"
    if isnothing(path)
        @info "Downloading GSW Yield Curve Parameters from Federal Reserve"
        file = _fetch(url_gsw)
    else
        isfile(path) || throw(ArgumentError("No file at \"$path\""))
        file = path
    end

    df_gsw = try
        CSV.read(file, DataFrame, skipto=11, header=10)
    catch e
        e isa CSV.Error || rethrow()
        throw(ErrorException("Failed to parse the GSW file; the format may have changed.\n  cause: " *
            sprint(showerror, e)))
    finally
        isnothing(path) && rm(file; force=true)
    end

    df_clean = _clean_gsw_data(df_gsw, date_range; additional_variables=additional_variables)
    validate && _validate_gsw_data(df_clean)
    @info "Successfully imported $(nrow(df_clean)) rows of GSW parameters"
    return df_clean
end



"""
    _clean_gsw_data(df_raw, date_range)

Clean and format the raw GSW data from the Federal Reserve.
"""
function _clean_gsw_data(df_raw::DataFrame,
    date_range::Union{Nothing, Tuple{Date, Date}};
    additional_variables::Vector{Symbol}=Symbol[])


    # Make a copy to avoid modifying original
    df = copy(df_raw)    
    # Standardize column names
    rename!(df, "Date" => "date")
    
    # Apply date filtering if specified
    if !isnothing(date_range)
        start_date, end_date = date_range
        if start_date > end_date
            @warn "starting date posterior to end date ... shuffling them around"
            start_date, end_date = min(start_date, end_date), max(start_date, end_date)
        end
        filter!(row -> start_date <= row.date <= end_date, df)
    end
    
    # Select and order relevant columns
    parameter_cols = vcat(
        [:BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2],
        intersect(additional_variables, propertynames(df))        
        ) |> unique
    select!(df, :date, parameter_cols...)
    
    # Convert parameter columns to Float64, handling missing values
    for col in parameter_cols
        transform!(df, col => ByRow(_safe_parse_float) => col)
    end
    
    # Sort by date for consistency
    sort!(df, :date)
    
    return df
end

"""
    _safe_parse_float(value)

Parse a GSW value to Float64. `missing`, empty strings, `NA` and the missing-data flags
(-999.99, -999, -9999, -99.99) become `missing`; any other value that is not a number is an error.
"""
function _safe_parse_float(value)
    (ismissing(value) || isnothing(value)) && return missing
    if value isa AbstractString
        t = strip(value)
        (isempty(t) || t == "NA") && return missing
        parsed = tryparse(Float64, t)
        isnothing(parsed) && throw(ErrorException("Cannot read the GSW value \"$t\" as a number"))
        value = parsed
    end
    value isa Real || throw(ErrorException("Cannot read the GSW value $(repr(value)) as a number"))
    numeric_value = Float64(value)
    numeric_value in (-999.99, -999.0, -9999.0, -99.99) && return missing
    return numeric_value
end

# Use the same gap limit in the import warning and in daily return calculations.
const _GSW_DAILY_GAP = Day(7)

"""
    _validate_gsw_data(df)

Validate the cleaned GSW data for basic quality checks.
"""
function _validate_gsw_data(df::DataFrame)
    if nrow(df) == 0
        throw(ArgumentError("No data found for the specified date range"))
    end
    
    # Check for required columns
    required_cols = [:date, :BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2]
    missing_cols = setdiff(required_cols, propertynames(df))
    if !isempty(missing_cols)
        throw(ArgumentError("Missing required columns: $(missing_cols)"))
    end
    
    # Check for reasonable parameter ranges (basic sanity check)
    param_cols = [:BETA0, :BETA1, :BETA2, :BETA3, :TAU1, :TAU2]
    for col in param_cols
        col_data = skipmissing(df[!, col]) |> collect
        if length(col_data) == 0
            @warn "Column $col contains only missing values"
        end
    end
    
    # Check date continuity (warn if there are large gaps)
    if nrow(df) > 1
        date_diffs = diff(df.date)
        large_gaps = findall(x -> x > _GSW_DAILY_GAP, date_diffs)
        if !isempty(large_gaps)
            @warn "Found $(length(large_gaps)) gaps larger than $_GSW_DAILY_GAP in the data"
        end
    end
end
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
    # given (add_returns! passes the gap between dates), else a fixed step for the frequency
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


# --------------------------------------------------------------------------------------------------
# --------------------------------------------------------------------------------------------------
# GSW DataFrame Wrapper Functions
# ------------------------------------------------------------------------------------------
"""
    add_yields!(df, maturities; validate=true)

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
add_yields!(df, 10.0)

# Add multiple maturities  
add_yields!(df, [1, 2, 5, 10, 30])

# Add with custom maturity (fractional)
add_yields!(df, [0.25, 0.5, 1.0])
```

# Notes
- Modifies the DataFrame in place
- Column names use format: `yield_Xy` where X is the maturity
- Handles missing parameter values gracefully
- Validates required columns are present
"""
function add_yields!(df::DataFrame, maturities::Union{Real, AbstractVector{<:Real}}; 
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
    add_prices!(df, maturities; face_value=100.0, validate=true)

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
add_prices!(df, [1, 5, 10])

# Add prices with different face value
add_prices!(df, 10.0, face_value=1000.0)
```
"""
function add_prices!(df::DataFrame, maturities::Union{Real, AbstractVector{<:Real}}; 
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
    add_returns!(df, maturity; frequency=:daily, return_type=:log, validate=true)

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
add_returns!(df, 10.0)

# Add monthly arithmetic returns for 5-year bond  
add_returns!(df, 5.0, frequency=:monthly, return_type=:arithmetic)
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
function add_returns!(df::DataFrame, maturity::Real; 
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
# Lag selection for add_returns! / add_excess_returns!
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
    add_excess_returns!(df, maturity; risk_free_maturity=0.25, frequency=:daily, return_type=:log, validate=true)

Add excess return calculations (bond return - risk-free return) to DataFrame.

# Arguments  
- Same as `add_returns!` plus:
- `risk_free_maturity::Real`: Maturity of the risk-free yield (default: 0.25 for 3-month). The
  risk-free return is that yield on the lag date accrued over the holding period (see
  [`gsw_excess_return`](@ref))

# Returns
- `DataFrame`: Modified DataFrame with excess return column named `excess_ret_Xy_frequency`
"""
function add_excess_returns!(df::DataFrame, maturity::Real; 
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

