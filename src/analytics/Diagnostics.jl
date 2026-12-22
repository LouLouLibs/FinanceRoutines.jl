# --------------------------------------------------------------------------------------------------
# Diagnostics.jl

# Data quality diagnostics for financial DataFrames
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    diagnose(df; id_col=:auto, date_col=:auto, ret_col=:auto, price_col=:auto)

Run data quality diagnostics on a financial DataFrame.

# Arguments
- `df::AbstractDataFrame`: The data to diagnose

# Keywords
Each column keyword takes a column name, `:auto` (detect the legacy or CIZ name) or `nothing`
(skip the check). A column named explicitly but absent from `df` triggers a warning.
- `id_col=:auto`: Entity identifier column; detects `:permno`, `:gvkey`
- `date_col=:auto`: Date column; detects `:date`, `:mthcaldt`, `:dlycaldt`, `:datadate`, `:datem`,
  `:dateq` (the first one present)
- `ret_col=:auto`: Return column; detects `:ret`, `:mthret`, `:dlyret`
- `price_col=:auto`: Price column; detects `:prc`, `:mthprc`, `:dlyprc`

# Returns
- `Dict{Symbol, Any}` with keys:
  - `:nrow`, `:ncol` — dimensions
  - `:missing_rates` — `Dict{Symbol, Float64}` fraction missing per column
  - `:duplicate_keys` — count of duplicate (id, date) pairs (if both columns exist)
  - `:suspicious_values` — `Vector{String}` descriptions of anomalies found: returns below −100%
    (impossible), returns above +100% (possible, worth a look), negative prices
  - `:columns_checked` — `Dict` of the columns used for `:id`, `:date`, `:ret`, `:price`
    (`nothing` when a check was skipped)

# Examples
```julia
df = import_MSF_v2(conn; date_range=(Date("2020-01-01"), Date("2022-12-31")))
report = diagnose(df)       # uses mthcaldt, mthret, mthprc
report[:missing_rates]      # Dict(:permno => 0.0, :mthret => 0.02, ...)
report[:duplicate_keys]     # 0
report[:suspicious_values]  # ["3 returns above +100%"]
```
"""
function diagnose(df::AbstractDataFrame;
    id_col::Union{Nothing,Symbol}=:auto,
    date_col::Union{Nothing,Symbol}=:auto,
    ret_col::Union{Nothing,Symbol}=:auto,
    price_col::Union{Nothing,Symbol}=:auto)

    cols = propertynames(df)
    id_col    = _diagnose_column(cols, id_col, "id_col", [:permno, :gvkey])
    date_col  = _diagnose_column(cols, date_col, "date_col", [:date, :mthcaldt, :dlycaldt, :datadate, :datem, :dateq])
    ret_col   = _diagnose_column(cols, ret_col, "ret_col", [:ret, :mthret, :dlyret])
    price_col = _diagnose_column(cols, price_col, "price_col", [:prc, :mthprc, :dlyprc])

    report = Dict{Symbol, Any}()
    report[:nrow] = nrow(df)
    report[:ncol] = ncol(df)
    report[:columns_checked] = Dict(:id => id_col, :date => date_col, :ret => ret_col, :price => price_col)

    # Missing rates
    missing_rates = Dict{Symbol, Float64}()
    for col in names(df)
        col_sym = Symbol(col)
        missing_rates[col_sym] = nrow(df) > 0 ? count(ismissing, df[!, col]) / nrow(df) : 0.0
    end
    report[:missing_rates] = missing_rates

    # Duplicate keys (nonunique flags repeats without copying the table)
    if !isnothing(id_col) && !isnothing(date_col)
        report[:duplicate_keys] = count(nonunique(df, [id_col, date_col]))
    end

    # Suspicious values
    suspicious = String[]
    if !isnothing(ret_col)
        r = df[!, ret_col]
        n_low = count(x -> !ismissing(x) && x < -1, r)
        n_high = count(x -> !ismissing(x) && x > 1, r)
        n_low > 0 && push!(suspicious, "$n_low returns below -100% (impossible)")
        n_high > 0 && push!(suspicious, "$n_high returns above +100%")
    end
    if !isnothing(price_col)
        n_neg = count(x -> !ismissing(x) && x < 0, df[!, price_col])
        n_neg > 0 && push!(suspicious, "$n_neg negative prices (CRSP convention for bid/ask midpoint)")
    end
    report[:suspicious_values] = suspicious

    return report
end

# Resolve a diagnose column keyword: `nothing` skips, `:auto` picks the first candidate present,
# an explicit name is used if present (warn otherwise)
function _diagnose_column(cols, requested, keyword, candidates)
    isnothing(requested) && return nothing
    if requested == :auto
        found = intersect(candidates, cols)
        return isempty(found) ? nothing : first(found)
    end
    requested in cols && return requested
    @warn "diagnose: $keyword = :$requested not found in the data; that check is skipped"
    return nothing
end
# --------------------------------------------------------------------------------------------------
