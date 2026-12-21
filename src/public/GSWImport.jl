# --------------------------------------------------------------------------------------------------
# GSWImport.jl

# Download and clean the GSW parameters published by the Federal Reserve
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

