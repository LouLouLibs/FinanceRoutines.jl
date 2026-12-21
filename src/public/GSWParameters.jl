# --------------------------------------------------------------------------------------------------
# GSWParameters.jl

# Gürkaynak-Sack-Wright (GSW) yield curve parameters: the type and its constructors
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
