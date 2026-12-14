#! /usr/bin/env julia
# --------------------------------------------------------------------------------------------------
# Merge_CRSP_Comp.jl

# Collection of functions that get the link files from crsp/compustat
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# List of exported functions
# export import_ccm_link
# export add_permno_to_funda, add_gvkey_to_msf
# export link_Funda, link_MSF  (deprecated)
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
"""
    import_ccm_link(wrds_conn::Connection)
    import_ccm_link(; user::String="", password::String="")

Import and process the CRSP/Compustat Merged (CCM) linking table from WRDS.

Downloads the CCM linking table that maps between CRSP's PERMNO and Compustat's GVKEY 
identifiers, enabling cross-database research between CRSP and Compustat datasets.

# Arguments
## Method 1
- `wrds_conn::Connection`: An established database connection to WRDS PostgreSQL server

## Method 2 (Keyword Arguments)
- `user::String=""`: WRDS username. If empty, attempts to use default connection via `open_wrds_pg()`
- `password::String=""`: WRDS password. Only used if `user` is provided

# Returns
- `DataFrame`: Processed linking table with the following columns:
  - `:gvkey`: Compustat's permanent company identifier (converted to Int)
  - `:permno`: CRSP's permanent security identifier (renamed from `:lpermno`)
  - `:linkdt`: Start date of the link validity period
  - `:linkenddt`: End date of the link validity period (missing values set to today's date)
  - `:linkprim`: Primary link marker (String3 type)
  - `:liid`: IID of the linked CRSP issue (String3 type)
  - `:linktype`: Type of link (String3 type)
  - Additional columns from the original CRSP.CCMXPF_LNKHIST table

# Processing Steps
1. Downloads the complete CRSP.CCMXPF_LNKHIST table from WRDS
2. Converts integer columns to proper Int type (handling missing values)
3. Parses GVKEY from string to integer format
4. Converts link descriptors to String3 type for efficiency
5. Filters to keep only primary links:
   - Link types: "LU" (unresearched CUSIP), "LC" (researched standard), "LS" (security-specific)
   - Link primary: "P" (Compustat primary) or "C" (CRSP primary)
6. Sets missing end dates to today's date (assuming link is still active)
7. Renames `:lpermno` to `:permno` for consistency

# Examples
```julia
# Using existing connection
wrds_conn = open_wrds_pg("myusername", "mypassword")
df_linktable = import_ccm_link(wrds_conn)

# Using automatic connection
df_linktable = import_ccm_link()

# Using credentials directly
df_linktable = import_ccm_link(user="myusername", password="mypassword")
```

# Notes
- Requires active WRDS subscription and PostgreSQL access
- Only primary security links are retained (see WRDS CCM documentation for link type details)
- Missing link end dates are interpreted as currently active links
- The function uses `@p` macro for pipeline operations and `@debug` for logging
- All date columns (`:linkdt`, `:linkenddt`) and `:permno` are set as non-missing

# References
- WRDS CCM Database documentation: https://wrds-www.wharton.upenn.edu/pages/support/manuals-and-overviews/crsp/crspcompustat-merged-ccm/

See also: [`add_permno_to_funda`](@ref), [`add_gvkey_to_msf`](@ref), [`open_wrds_pg`](@ref)
"""
function import_ccm_link(wrds_conn::WRDSConnection)

    # Download link table
    postgre_query_linktable = """
        SELECT *
            FROM crsp.ccmxpf_lnkhist
    """
    df_linktable = _wrds_dataframe(wrds_conn, postgre_query_linktable)
    _convert_integer_columns!(df_linktable)
    transform!(df_linktable, :gvkey => ByRow(x->parse(Int, x)) => :gvkey);
    transform!(df_linktable, [:linkprim, :liid, :linktype] .=> ByRow(String3), renamecols=false)

    # Prepare the table
    @p df_linktable |> filter!(_.linktype ∈ ("LU", "LC", "LS") && _.linkprim ∈ ("P", "C") )
    df_linktable[ ismissing.(df_linktable.linkenddt), :linkenddt ] .= Dates.today();
    disallowmissing!(df_linktable, [:linkdt, :linkenddt, :lpermno]);
    @debug "renaming lpermno in linktable to permno"
    rename!(df_linktable, :lpermno => :permno);

    return df_linktable
end


# when there are no connections establisheds
function import_ccm_link(; user::AbstractString = "", password::AbstractString = "")
    with_wrds_connection(import_ccm_link; user=user, password=password)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    add_permno_to_funda(df_linktable, df_funda; link_variables=Symbol[], keep_unmatched=false,
                        date_col=:datadate)

Add the CRSP `:permno` to Compustat fundamentals, using the link that is valid on each `:datadate`.

The match is on `:gvkey`, with the date inside the link's `[linkdt, linkenddt]` window.
Every column of `df_funda` is kept. Rows with missing observation dates are unmatched.

# Arguments
- `df_linktable::DataFrame`: CRSP/Compustat link table, as returned by [`import_ccm_link`](@ref).
  Needs `:gvkey`, `:permno`, `:linkdt`, `:linkenddt`.
- `df_funda::DataFrame`: Compustat fundamentals. Needs `:gvkey` and a date column (`:datadate`
  by default); must not already have a `:permno` column.

# Keywords
- `link_variables::Vector{Symbol}=Symbol[]`: extra link-table columns to carry over,
  e.g. `[:linktype, :linkprim]`.
- `keep_unmatched::Bool=false`: `false` drops Compustat rows with no valid link;
  `true` keeps them with `permno = missing`.
- `date_col::Symbol=:datadate`: the date matched against the link window.

# Returns
`df_funda`'s columns, then `:permno`, then `link_variables`. A row whose `:datadate` falls in
several link windows appears once per link.

# Examples
```julia
df_linktable = import_ccm_link(wrds_conn)
df_funda = build_Funda(import_Funda(wrds_conn))
df = add_permno_to_funda(df_linktable, df_funda)
df = add_permno_to_funda(df_linktable, df_funda; link_variables=[:linktype], keep_unmatched=true)
```

See also: [`add_gvkey_to_msf`](@ref), [`import_ccm_link`](@ref)
"""
function add_permno_to_funda(df_linktable::DataFrame, df_funda::DataFrame;
    link_variables::Vector{Symbol}=Symbol[], keep_unmatched::Bool=false,
    date_col::Symbol=:datadate)

    return _add_link_identifier(df_linktable, df_funda;
        key=:gvkey, date_col=date_col, new_id=:permno, data_name="df_funda",
        link_variables=link_variables, keep_unmatched=keep_unmatched)
end


"""
    add_gvkey_to_msf(df_linktable, df_msf; link_variables=Symbol[], keep_unmatched=true,
                     date_col=nothing)

Add the Compustat `:gvkey` to CRSP stock data, using the link that is valid on each date.

The match is on `:permno`, with the date inside the link's `[linkdt, linkenddt]` window.
Every column of `df_msf` is kept. Rows with missing observation dates are unmatched.

# Arguments
- `df_linktable::DataFrame`: CRSP/Compustat link table, as returned by [`import_ccm_link`](@ref).
  Needs `:permno`, `:gvkey`, `:linkdt`, `:linkenddt`.
- `df_msf::DataFrame`: CRSP stock data. Needs `:permno` and a date column; must not already
  have a `:gvkey` column. Works directly on [`import_MSF`](@ref), [`import_MSF_v2`](@ref)
  (`:mthcaldt`) and [`import_DSF_v2`](@ref) (`:dlycaldt`) output.

# Keywords
- `link_variables::Vector{Symbol}=Symbol[]`: extra link-table columns to carry over,
  e.g. `[:linktype, :linkprim]`.
- `keep_unmatched::Bool=true`: `true` keeps CRSP rows with no valid link, with
  `gvkey = missing`; `false` drops them.
- `date_col::Union{Nothing,Symbol}=nothing`: the date matched against the link window. By default
  the first of `:date`, `:mthcaldt`, `:dlycaldt` present in `df_msf`.

# Returns
`df_msf`'s columns, then `:gvkey`, then `link_variables`. A row whose `:date` falls in several
link windows appears once per link.

# Examples
```julia
df_linktable = import_ccm_link(wrds_conn)
df_msf = add_gvkey_to_msf(df_linktable, import_MSF_v2(wrds_conn))   # matches on :mthcaldt

# CRSP/Compustat merged file without look-ahead (Fama-French timing): accounting data for the
# fiscal year ending in calendar year t is used for returns from July of t+1 to June of t+2
transform!(df_funda, :datadate => ByRow(d -> year(d) + 1) => :link_year)
transform!(df_msf, :mthcaldt => ByRow(d -> month(d) >= 7 ? year(d) : year(d) - 1) => :link_year)
df_ccm = innerjoin(df_msf, df_funda, on=[:gvkey, :link_year], matchmissing=:notequal)
```

See also: [`add_permno_to_funda`](@ref), [`import_ccm_link`](@ref)
"""
function add_gvkey_to_msf(df_linktable::DataFrame, df_msf::DataFrame;
    link_variables::Vector{Symbol}=Symbol[], keep_unmatched::Bool=true,
    date_col::Union{Nothing,Symbol}=nothing)

    if isnothing(date_col)
        candidates = intersect([:date, :mthcaldt, :dlycaldt], propertynames(df_msf))
        isempty(candidates) && throw(ArgumentError(
            "df_msf has no date column (:date, :mthcaldt or :dlycaldt); pass date_col=..."))
        date_col = first(candidates)
    end

    return _add_link_identifier(df_linktable, df_msf;
        key=:permno, date_col=date_col, new_id=:gvkey, data_name="df_msf",
        link_variables=link_variables, keep_unmatched=keep_unmatched)
end


# Shared implementation: temporal join of `df` with the link table on `key`, keeping the link
# whose [linkdt, linkenddt] window contains `date_col`, and adding `new_id` + `link_variables`.
function _add_link_identifier(df_linktable::DataFrame, df::DataFrame;
    key::Symbol, date_col::Symbol, new_id::Symbol, data_name::String,
    link_variables::Vector{Symbol}, keep_unmatched::Bool)

    link_cols = propertynames(df_linktable)
    data_cols = propertynames(df)
    missing_link = setdiff([key, new_id, :linkdt, :linkenddt], link_cols)
    isempty(missing_link) ||
        throw(ArgumentError("df_linktable is missing required columns: $(missing_link)"))
    missing_data = setdiff([key, date_col], data_cols)
    isempty(missing_data) ||
        throw(ArgumentError("$data_name is missing required columns: $(missing_data)"))
    new_id ∈ data_cols &&
        throw(ArgumentError("$data_name already has a :$new_id column; drop or rename it first"))
    unknown = setdiff(link_variables, link_cols)
    isempty(unknown) ||
        throw(ArgumentError("link_variables not found in df_linktable: $(unknown)"))
    clash = intersect(link_variables, data_cols)
    isempty(clash) ||
        throw(ArgumentError("link_variables already present in $data_name: $(clash)"))

    # Missing dates cannot satisfy an interval predicate. Set them aside so the
    # temporal join only compares known dates, then retain unmatched rows if requested.
    undated = nothing
    if any(ismissing, df[!, date_col])
        mask = ismissing.(df[!, date_col])
        keep_unmatched && (undated = df[mask, :])
        df = df[.!mask, :]
    end

    if isempty(df)
        out = copy(df)
        for col in unique(vcat(new_id, link_variables))
            out[!, col] = similar(df_linktable[!, col], 0)
        end
    else
        df_link = select(df_linktable, unique(vcat([key, new_id, :linkdt, :linkenddt], link_variables)))
        df_link = filter(new_id => !ismissing, df_link)

        join_fn = keep_unmatched ? FlexiJoins.leftjoin : FlexiJoins.innerjoin
        df_linked = join_fn((df, df_link),
            by_key(key) & by_pred(date_col, ∈, x -> x.linkdt..x.linkenddt))

        # Drop the duplicate right-hand key and keep only requested link variables.
        out = select!(df_linked, unique(vcat(data_cols, new_id, link_variables)))
    end
    return isnothing(undated) ? out : vcat(out, undated; cols=:union)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# Deprecated names (kept working; see issue #22)
"""
    link_Funda(df_linktable, df_funda, variables=Symbol[])

!!! warning "Deprecated"
    Use [`add_permno_to_funda`](@ref)`(df_linktable, df_funda; link_variables=variables)`.
    Since v0.5.2 this also keeps all `df_funda` columns; before, it dropped them (issue #22).
"""
function link_Funda(df_linktable::DataFrame, df_funda::DataFrame,
    variables::Vector{Symbol}=Symbol[])
    Base.depwarn("`link_Funda(df_linktable, df_funda, variables)` is deprecated, use " *
        "`add_permno_to_funda(df_linktable, df_funda; link_variables=variables)` instead.", :link_Funda)
    # old behavior silently ignored names that were not link-table columns
    link_variables = intersect(setdiff(variables, propertynames(df_funda)), propertynames(df_linktable))
    return add_permno_to_funda(df_linktable, df_funda; link_variables=link_variables)
end

"""
    link_MSF(df_linktable, df_msf; variables=Symbol[])

!!! warning "Deprecated"
    Use [`add_gvkey_to_msf`](@ref)`(df_linktable, df_msf; link_variables=variables)`.
    `link_MSF` also adds a `:datey` column (year of `:date`); `add_gvkey_to_msf` does not.
"""
function link_MSF(df_linktable::DataFrame, df_msf::DataFrame;
    variables::Vector{Symbol}=Symbol[])
    Base.depwarn("`link_MSF(df_linktable, df_msf; variables)` is deprecated, use " *
        "`add_gvkey_to_msf(df_linktable, df_msf; link_variables=variables)` instead " *
        "(it does not add the `:datey` column).", :link_MSF)
    # old behavior silently ignored names that were not link-table columns
    link_variables = intersect(setdiff(variables, propertynames(df_msf)), propertynames(df_linktable))
    df_msf_linked = add_gvkey_to_msf(df_linktable, df_msf; link_variables=link_variables)
    transform!(df_msf_linked, :date => ByRow(passmissing(year)) => :datey)
    return df_msf_linked
end
# --------------------------------------------------------------------------------------------------



# ------------------------------------------------------------------------------------------
# function link_ccm(df_linktable, df_msf, df_funda)

# # ccm
#     df_ccm = leftjoin(
#         df_msf_merged, df_funda,
#         on = [:gvkey, :datey], matchmissing = :notequal)

#     if save
#         CSV.write("./tmp/ccm.csv.gz", df_ccm, compress=true)
#     end

# end
# ------------------------------------------------------------------------------------------
