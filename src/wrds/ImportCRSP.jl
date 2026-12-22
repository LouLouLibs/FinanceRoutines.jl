# ------------------------------------------------------------------------------------------
# ImportCRSP.jl

# Collection of functions that import
#  financial data into julia
# ------------------------------------------------------------------------------------------


# ------------------------------------------------------------------------------------------
# List of exported functions
# export import_MSF
# export build_MSF

# list
# ------------------------------------------------------------------------------------------



# ------------------------------------------------------------------------------------------
"""
    import_MSF(wrds_conn; date_range, variables)
    import_MSF(; user="", password="", date_range, variables)

Import the legacy (SIZ) CRSP Monthly Stock File from WRDS, restricted to common stocks
(`shrcd` 10 or 11) listed on the NYSE, AMEX or NASDAQ (`exchcd` 1, 2 or 3) during the month.

Each `crsp.msf` row is matched to the `crsp.msenames` record valid on its date, and to the
`crsp.msedelist` delisting record of the same month when there is one. The join and the filters
run on the WRDS server, so excluded securities are never downloaded.

The form without a connection opens one with [`with_wrds_connection`](@ref) (prompting for
credentials when `user` is empty), passes every other keyword through, and closes it afterwards.

# Arguments
- `wrds_conn::Connection`: An existing Postgres connection to WRDS; creates one if empty

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `variables::Vector{String}`: additional columns from `crsp.msf` or `crsp.msenames`, in any case.
  Request `siccd` for historical classifications. The header `hsiccd` can reflect later changes.
  The event fields `dlstdt`, `dlpdt` and `dlamt` are available from `crsp.msedelist`.

# Returns
- `DataFrame` with `permno`, `date`, `datem`, `ret`, `retx`, `shrout`, `prc`, `altprc`,
  `exchcd`, `hsiccd`, `naics`, `dlret`, `dlstcd` and the requested `variables` (lowercase),
  sorted by `permno` and `date`. Use [`build_MSF!`](@ref) to add market caps and
  delisting-adjusted returns.
"""
function import_MSF(wrds_conn::WRDSConnection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    variables::Union{Nothing,Vector{String}} = nothing
    )

    date_range = _validate_date_range(date_range)

    msf_default = ["PERMNO", "DATE", "RET", "RETX", "SHROUT", "PRC", "ALTPRC"]
    msenames_default = ["EXCHCD", "HSICCD", "NAICS"]
    msedelist_default = ["DLRET", "DLSTCD"]

    # extra variables come from msf if it has them, otherwise from msenames
    extra = setdiff(unique(filter(!isempty, uppercase.(something(variables, String[])))),
        vcat(msf_default, msenames_default, msedelist_default))
    msf_cols = _get_postgres_columns("crsp", "msf"; wrds_conn=wrds_conn)
    msenames_cols = _get_postgres_columns("crsp", "msenames"; wrds_conn=wrds_conn)
    extra_msf = intersect(extra, msf_cols)
    extra_msenames = intersect(setdiff(extra, extra_msf), msenames_cols)
    extra_delist = intersect(setdiff(extra, extra_msf, extra_msenames), ["DLSTDT", "DLPDT", "DLAMT"])
    unknown = setdiff(extra, extra_msf, extra_msenames, extra_delist)
    !isempty(unknown) && @warn "Unknown legacy MSF variables: $(join(unknown, ", "))"

    select_cols = join(vcat(
        "m." .* vcat(msf_default, extra_msf),
        "n." .* vcat(msenames_default, extra_msenames),
        "d." .* vcat(msedelist_default, extra_delist)), ", ")

    # Filtering on exchcd excludes halted, suspended and off-exchange months.
    postgre_query_msf = """
        SELECT $select_cols
            FROM crsp.msf AS m
            JOIN crsp.msenames AS n
              ON m.permno = n.permno AND m.date BETWEEN n.namedt AND n.nameendt
            LEFT JOIN crsp.msedelist AS d
              ON m.permno = d.permno
             AND date_trunc('month', d.dlstdt) = date_trunc('month', m.date)
            WHERE m.date >= \$1 AND m.date <= \$2
              AND n.shrcd IN (10, 11) AND n.exchcd IN (1, 2, 3)
            ORDER BY m.permno, m.date
    """
    df_msf = _wrds_dataframe(wrds_conn, postgre_query_msf, (date_range[1], date_range[2]))
    _check_sorted_keys(df_msf.permno, df_msf.date, "MSF")
    _convert_integer_columns!(df_msf)
    transform!(df_msf, :date => ByRow(MonthlyDate) => :datem)

    var_select = unique(vcat(
        :permno, # Security identifier
        :date,   # Date of the observation
        :datem,
        :ret,    # Return
        :retx,   # Return excluding dividends
        :shrout, # Shares outstanding (in thousands)
        :prc,
        :altprc, # Last traded price in a month
        :exchcd, # Exchange code
        :hsiccd, # Industry code
        :naics,  # Industry code
        :dlret,  # Delisting return
        :dlstcd, # Delisting code
        Symbol.(lowercase.(vcat(extra_msf, extra_msenames, extra_delist)))
    ))
    select!(df_msf, var_select)

    return df_msf
end

# when there are no connections established
function import_MSF(; user::AbstractString = "", password::AbstractString = "", kwargs...)
    with_wrds_connection(conn -> import_MSF(conn; kwargs...); user=user, password=password)
end
# ------------------------------------------------------------------------------------------


# ------------------------------------------------------------------------------------------
# Widen integer inputs before both abs (typemin) and multiplication.
_market_cap(s, p) = s * abs(p)
_market_cap(s::Integer, p::Integer) = widen(s) * abs(widen(p))

"""
    build_MSF!(df_msf::DataFrame; missing_delisting_return, save, trim_cols, clean_cols, logging_level)

Clean up the legacy CRSP Monthly Stock File (see [`import_MSF`](@ref)): add the market cap
`mktcap` (missing when zero), its one-month lag `l1m_mktcap`, and the delisting-adjusted return
`ret_adj`.

`ret_adj` is `ret` except in a delisting month:
- with a delisting return, `(1 + ret) * (1 + dlret) - 1`, taking missing `ret` as 0. Monthly
  `dlret` can be a partial-month trading return. Inspect `dlamt`, `dlpdt` and `dlstdt` if needed;
- without one, the same compounding with `missing_delisting_return` for performance-related
  delistings (codes 500, 520, 551–574, 580, 584), and `ret` unchanged otherwise (mergers,
  exchange moves, ...).

# Arguments
- `df::DataFrame`: A standard dataframe with CRSP MSF data (minimum variables are in `import_MSF`)

# Keywords
- `missing_delisting_return::Union{Real,Nothing}`: imputed delisting return for
  performance-related delistings with none reported. Defaults to `-0.30` (Shumway, 1997);
  `nothing` disables the imputation.
- `save::String`: Save a gzip version of the data on path `\$save/msf.csv.gz`; Default does not save the data.
- `trim_cols::Bool`: Only keep a subset of relevant columns in the final dataset: `permno`,
  `date`, `datem`, `ret`, `ret_adj`, `mktcap`, `l1m_mktcap`, `retx`, `naics`, `hsiccd` and `siccd` when present
- `clean_cols::Bool`: convert `Decimal` (and other non-`Float64` floating-point) columns to
  `Float64`. Imports since v0.6 already return `Float64`; this serves data downloaded with older
  versions. Default `false`.
- `logging_level::Symbol`: progress messages at `:none` (default), `:info` or `:debug`
  (`verbose=true` is deprecated: use `logging_level=:info`)

# Returns
- `df::DataFrame`: DataFrame with crsp MSF file "cleaned"
"""
function build_MSF!(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false,
    logging_level::Symbol=:none,
    verbose::Union{Nothing,Bool}=nothing
    )

    level = _build_logging_level(logging_level, verbose, :build_MSF!)
    required = ["shrout", "prc", "permno", "datem", "dlstcd", "ret", "dlret"]
    missing_cols = setdiff(required, names(df))
    !isempty(missing_cols) && throw(ArgumentError("Missing required columns: $(join(missing_cols, ", "))"))

# Create marketcap:
    # a zero market cap (zero price or shares) is set to missing inside the row function: assigning
    # `missing` afterwards fails when the column has no missing values (issue #37)
    transform!(df, [:shrout, :prc] =>
        ByRow((s, p) -> (m = _market_cap(s, p); isequal(m, 0) ? missing : m)) => :mktcap)
    # @rtransform!(df, :mktcap = :shrout * :cfacshr * abs(:altprc) / :cfacpr) # in 1000s
    # in some instances (spin-offs and other distributions we have cfacpr not equal to cfacshr)

# Lagged marketcap
    sort!(df, [:permno, :datem])
    # method 1: lag and then merge back
    # df_msf_mktcap_lag = @select(df_msf,
    #         :datem = :datem + Month(1), :permno, :l1m_mktcap2 = :mktcap)
    # df_msf = leftjoin(df_msf, df_msf_mktcap_lag, on = [:permno, :datem])
    # panellag!(df, :permno, :datem, :mktcap, :l1m_mktcap, Month(1))
    if isempty(df)
        df[!, :l1m_mktcap] = Union{Missing,eltype(df.mktcap)}[]
    else
        transform!(groupby(df, :permno),
            [:mktcap, :datem] => ((v, t) -> tlag(v, t, n=Month(1))) => :l1m_mktcap)
    end

    # Apply the SIZ compounding convention even when the trading return is missing.
    transform!(df,
        AsTable([:ret, :dlstcd, :dlret]) =>
        ByRow(r -> _adjust_siz_delisting_return(r.ret, r.dlstcd, r.dlret;
            missing_delisting_return = missing_delisting_return)) => :ret_adj)

# select variables and save
    if trim_cols
        select!(df, intersect([:permno, :date, :datem, :ret, :ret_adj, :mktcap, :l1m_mktcap,
            :retx, :naics, :hsiccd, :siccd], propertynames(df)))
    end

    if clean_cols
        _import_progress(level, ". Converting decimal type columns to Float64.")
        _float64_columns!(df)
    end

    if !isempty(save)
        !isdir(save) && throw(ArgumentError("save argument refers to a non-existing directory: $save"))
        CSV.write(save * "/msf.csv.gz", df, compress=true)
    end

    return df
end

# --
"""
    build_MSF(df; missing_delisting_return, save, trim_cols, clean_cols, logging_level)
    build_MSF(wrds_conn; date_range, variables, missing_delisting_return, save, trim_cols,
        clean_cols, logging_level)
    build_MSF(; user="", password="", <same keywords as with a connection>)

Non-mutating [`build_MSF!`](@ref): on a copy of `df`, or on a fresh [`import_MSF`](@ref) download
(`date_range` and `variables` go to the import, the other keywords to `build_MSF!`). Without a
connection, one is opened with [`with_wrds_connection`](@ref) and closed afterwards.
"""
function build_MSF(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false,
    logging_level::Symbol=:none,
    verbose::Union{Nothing,Bool}=nothing
    )

    df_res = copy(df)
    build_MSF!(df_res; missing_delisting_return = missing_delisting_return,
        save = save, trim_cols = trim_cols, clean_cols = clean_cols,
        logging_level = logging_level, verbose = verbose)
    return df_res
end

# --
function build_MSF(wrds_conn::WRDSConnection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    variables::Union{Nothing,Vector{String}} = nothing,
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool = false,
    logging_level::Symbol = :none,
    verbose::Union{Nothing,Bool} = nothing
    )

    df = import_MSF(wrds_conn; date_range=date_range, variables=variables)
    build_MSF!(df; missing_delisting_return=missing_delisting_return,
        save=save, trim_cols=trim_cols, clean_cols=clean_cols,
        logging_level=logging_level, verbose=verbose)
    return df
end

# --
function build_MSF(; user::AbstractString = "", password::AbstractString = "", kwargs...)
    with_wrds_connection(conn -> build_MSF(conn; kwargs...); user=user, password=password)
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    build_MSF_v2!(df; missing_delisting_return, save, clean_cols, logging_level)

Add delisting-adjusted returns to a CRSP CIZ monthly stock file (see [`import_MSF_v2`](@ref)).

CRSP folds delisting returns into `mthret` for most delisting months, but not all. This function
adds `mthret_adj`, together with `mthret_adj_src` recording how each value was produced.
**`mthret` itself is never modified.**

| `mthret_adj_src` | meaning |
|:-----------------|:--------|
| `:crsp`        | `mthret` as reported (`MthDelFlg` `N`, `A`, `P`, or no delisting) |
| `:delret`      | a known `delret` was compounded in (`MthDelFlg == "G"`) |
| `:imputed`     | `missing_delisting_return` was compounded in (performance-related `M`) |
| `:partial`     | `mthret` kept; delisting return included but built from incomplete distributions (`V`) |
| `:unavailable` | `mthret` kept; no delisting return exists and no convention applies |

For `:delret` and `:imputed`, a missing `mthret` counts as 0, so
the adjusted return is the delisting return itself.
A G adjustment can use information first observed after month-end. Use the unadjusted series
or check the valuation date when constructing signals that must be known at month-end.

# Arguments
- `df::AbstractDataFrame`: CIZ monthly data; requires `mthret` and `mthdelflg`. The columns
  `delret`, `delactiontype` and `delreasontype` are used when present (they are returned by
  `import_MSF_v2(...; delisting=true)`, which is the default).

# Keywords
- `missing_delisting_return::Union{Real,Nothing}`: value compounded in for performance-related
  delistings with no reported delisting return. Defaults to `-0.30` following Shumway (1997).
  Pass `nothing` to disable imputation.
- `save::String`: write a gzipped copy to `\$save/msf_v2.csv.gz`.
- `clean_cols::Bool`: convert `Decimal` (and other non-`Float64` floating-point) columns to
  `Float64`. Imports since v0.6 already return `Float64`; this serves data downloaded with older
  versions. Default `false`.
- `logging_level::Symbol`: `:info` (or `:debug`) reports how many rows fell into each
  `mthret_adj_src` bucket; `:none` (default) is quiet. `verbose=true` is deprecated: use
  `logging_level=:info`.

# Returns
- `df::DataFrame`: the input, modified in place.

# Examples
```julia
df = import_MSF_v2(wrds_conn; date_range = (Date("2000-01-01"), Date("2002-01-01")))
build_MSF_v2!(df; logging_level = :info)

# to reproduce the legacy SIZ -1.0 catch-all:
df.mthret_adj[df.mthret_adj_src .== :unavailable] .= -1.0
```

See also [`build_MSF!`](@ref) for the legacy SIZ equivalent, which follows the same conventions.
"""
function build_MSF_v2!(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    clean_cols::Bool = false,
    logging_level::Symbol = :none,
    verbose::Union{Nothing,Bool} = nothing
    )

    level = _build_logging_level(logging_level, verbose, :build_MSF_v2!)
    required = ["mthret", "mthdelflg"]
    missing_cols = setdiff(required, names(df))
    !isempty(missing_cols) && throw(ArgumentError(
        "Missing required columns: $(join(missing_cols, ", ")). " *
        "`import_MSF_v2` returns these; if you selected columns manually, keep `mthdelflg`."))

    # G requires only delret. M requires only the event classification.
    event_cols = intersect([:delret, :delactiontype, :delreasontype], propertynames(df))
    transform!(df,
        AsTable(vcat([:mthret, :mthdelflg], event_cols)) =>
        ByRow(r -> _adjust_delisting_return(r.mthret, r.mthdelflg, get(r, :delret, missing),
            get(r, :delactiontype, missing), get(r, :delreasontype, missing);
            missing_delisting_return=missing_delisting_return)) =>
        [:mthret_adj, :mthret_adj_src])

    if level !== :none
        counts = sort(combine(groupby(df, :mthret_adj_src), nrow => :n), :n, rev = true)
        _import_progress(level, ". Delisting treatment applied to $(nrow(df)) security-months:\n" *
            join(["    " * rpad(string(r.mthret_adj_src), 14) * string(r.n) for r in eachrow(counts)], "\n"))
        isempty(event_cols) && _import_progress(level, ". No delisting event columns found; " *
            "call `import_MSF_v2(...; delisting=true)` to adjust G-flagged months.")
    end

    if clean_cols
        _import_progress(level, ". Converting decimal type columns to Float64.")
        _float64_columns!(df)
    end

    if !isempty(save)
        !isdir(save) && throw(ArgumentError("save argument refers to a non-existing directory: $save"))
        CSV.write(save * "/msf_v2.csv.gz", df, compress=true)
    end

    return df
end

# --
"""
    build_MSF_v2(df; missing_delisting_return, save, clean_cols, logging_level)

Non-mutating version of [`build_MSF_v2!`](@ref).
"""
function build_MSF_v2(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    clean_cols::Bool = false,
    logging_level::Symbol = :none,
    verbose::Union{Nothing,Bool} = nothing
    )

    df_res = copy(df)
    build_MSF_v2!(df_res; missing_delisting_return = missing_delisting_return,
        save = save, clean_cols = clean_cols,
        logging_level = logging_level, verbose = verbose)
    return df_res
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    import_MSF_v2(wrds_conn; date_range, variables, delisting, common_stock_only, logging_level)
    import_MSF_v2(; user="", password="", date_range, variables, delisting, common_stock_only,
        logging_level)

Import the CRSP Monthly Stock File (MSF) from CRSP on WRDS PostGres server from the version 2.0 CIZ files

The form without a connection opens one with [`with_wrds_connection`](@ref) (prompting for
credentials when `user` is empty), passes every other keyword through, and closes it afterwards.

# Arguments
- `wrds_conn::Connection`: An existing Postgres connection to WRDS; creates one if empty

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `variables::Vector{String}`: additional columns from `crsp.msf_v2` or
  `crsp.stksecurityinfohist`, in any case (e.g. `["MTHVOL", "hdrcusip"]`)
- `delisting::Bool`: also download `crsp.stkdelists` and attach the delisting event columns
  (`delret`, `delactiontype`, `delreasontype`, `delstatustype`, `delretmisstype`). Default `true`.
  Required by [`build_MSF_v2!`](@ref) to adjust `G`-flagged months.
- `common_stock_only::Bool`: keep only US common stocks listed on the NYSE, AMEX or NASDAQ and
  actively trading (see `CIZ_COMMON_STOCK_FILTER`). Default `true`; `false` keeps every
  security (ETFs, ADRs, units, ...).
- `logging_level::Symbol`: Progress messages at `:debug` (default), `:info` or `:none`

# Returns
- `df_msf_final::DataFrame`: DataFrame with msf crsp file, sorted by `permno` and `mthcaldt`

!!! note "Delisting returns"
    `mthret` is CRSP's value, unmodified. CRSP folds the delisting return into it for most
    delisting months, but `mthdelflg` records two exceptions: `G` excludes a delisting return
    that is nonetheless known, and `M` marks one that is unavailable. Call [`build_MSF_v2!`](@ref)
    to add an adjusted return, or read `mthdelflg` and handle it yourself. The SIZ to CIZ demo
    page walks through the comparison with the legacy files.
"""
function import_MSF_v2(wrds_conn::WRDSConnection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    variables::Union{Nothing,Vector{String}} = nothing,
    delisting::Bool = true,
    common_stock_only::Bool = true,
    logging_level::Symbol = :debug,
    )

    date_range = _validate_date_range(date_range)
    extra = unique(filter(!isempty, uppercase.(something(variables, String[]))))

    # ----------------------------------------------------------------------------------------------
    _import_progress(logging_level, "Getting monthly stock file (CIZ) ... msf_v2")
    msf_v2_columns = _get_postgres_columns("crsp", "msf_v2"; wrds_conn=wrds_conn)
    # mthdelflg / mthretflg are already columns on crsp.msf_v2, so they cost nothing extra:
    # mthdelflg records whether the delisting return is included in mthret (see build_MSF_v2!)
    col_select = ["PERMNO", "MTHCALDT", "MTHPRC", "MTHRET", "MTHCAP", "SHROUT",
        "MTHRETX", "MTHPREVCAP", "MTHDELFLG", "MTHRETFLG"]
    extra_msf = intersect(setdiff(extra, col_select), msf_v2_columns)
    col_query = vcat(col_select, extra_msf)

    postgre_query_msf = """
    SELECT $(join(col_query, ", "))
        FROM crsp.msf_v2
        WHERE MTHCALDT >= \$1 AND MTHCALDT <= \$2
        $(common_stock_only ? "AND " * _ciz_common_stock_filter() : "")
        ORDER BY PERMNO, MTHCALDT
    """
    df_msf_v2 = _wrds_dataframe(wrds_conn, postgre_query_msf, (date_range[1], date_range[2]))
    _convert_integer_columns!(df_msf_v2)
    transform!(df_msf_v2, :mthcaldt => ByRow(MonthlyDate) => :datem)
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    # Delisting events.
    #
    # CIZ folds delisting returns into mthret for most delisting months, but MthDelFlg 'G' excludes
    # a known DelRet and 'M' has none available. crsp.stkdelists holds exactly one event per
    # permno-month (verified: 29,833 permno-months, all n=1), so the in-place join cannot
    # duplicate rows (leftjoin! errors if it would). The table is small (~35k rows).
    if delisting
        _import_progress(logging_level, "Getting delisting events (CIZ) ... stkdelists")
        df_delist = _import_ciz_delistings(wrds_conn)
        transform!(df_delist, :delistingdt => ByRow(MonthlyDate) => :datem)
        select!(df_delist, Not(:delistingdt))
        leftjoin!(df_msf_v2, df_delist, on = [:permno, :datem])
    end
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    _import_progress(logging_level, "Getting StkSecurityInfoHist (CIZ)")
    stksecurityinfo_cols = _get_postgres_columns("crsp", "stksecurityinfohist"; wrds_conn=wrds_conn,
        prior_columns = vcat(["PERMNO", "SECINFOSTARTDT", "SECINFOENDDT", "NAICS", "SICCD"],
            setdiff(extra, col_query)))
    postgre_query_stksecurityinfo =
        "SELECT $(join(stksecurityinfo_cols, ", ")) FROM crsp.stksecurityinfohist"
    df_stksecurityinfo = _wrds_dataframe(wrds_conn, postgre_query_stksecurityinfo)
    _convert_integer_columns!(df_stksecurityinfo)
    disallowmissing!(df_stksecurityinfo, [:permno, :secinfostartdt, :secinfoenddt])

    unknown = setdiff(extra, col_query, stksecurityinfo_cols)
    !isempty(unknown) &&
        @warn "Variables not in crsp.msf_v2 or crsp.stksecurityinfohist: $(join(unknown, ", "))"

    _import_progress(logging_level, "Merging stock prices, info file")
    # For an empty left input FlexiJoins omits the right-hand columns.
    if isempty(df_msf_v2)
        for col in setdiff(propertynames(df_stksecurityinfo), propertynames(df_msf_v2))
            df_msf_v2[!, col] = similar(df_stksecurityinfo[!, col], 0)
        end
    else
        n_months = nrow(df_msf_v2)
        df_msf_v2 = FlexiJoins.leftjoin(
            (df_msf_v2, df_stksecurityinfo),
            by_key(:permno) & by_pred(:mthcaldt, ∈, x -> x.secinfostartdt..x.secinfoenddt))
        nrow(df_msf_v2) == n_months ||
            throw(ArgumentError("Overlapping security history records duplicated monthly returns"))
    end
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    var_select = vcat(
        :permno,   # Security identifier
        :mthcaldt, # Date of the observation
        :datem,
        :mthret, # Return
        :mthretx, # Return excluding dividends
        :shrout, # Shares outstanding (in thousands)
        :mthprc,
        :mthcap,
        :mthprevcap,
        :mthdelflg, # A/P/V include the delisting return in mthret, G/M exclude it
        :mthretflg, # DE marks a delisting month
        :siccd, :naics,
        # delisting event columns, present only when `delisting=true`
        :delret, :delactiontype, :delreasontype, :delstatustype, :delretmisstype,
        Symbol.(lowercase.(extra))   # issue #39: names come back lowercase
    )
    var_select = intersect(unique(var_select), Symbol.(names(df_msf_v2)))

    select!(df_msf_v2, var_select)
    sort!(df_msf_v2, [:permno, :mthcaldt])
    disallowmissing!(df_msf_v2, [:mthcaldt])
    if "naics" in names(df_msf_v2)
        transform!(df_msf_v2, :naics => (x -> replace(x, "0" => missing)) => :naics)
    end
    # ----------------------------------------------------------------------------------------------

    return df_msf_v2
end

# when there are no connections established
function import_MSF_v2(; user::AbstractString = "", password::AbstractString = "", kwargs...)
    with_wrds_connection(conn -> import_MSF_v2(conn; kwargs...); user=user, password=password)
end

# ------------------------------------------------------------------------------------------
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
"""
    import_DSF(wrds_conn; date_range, logging_level)
    import_DSF(; user="", password="", date_range, logging_level)

Import the legacy (SIZ) CRSP Daily Stock File (`crsp.dsf`): `permno`, `date`, `ret`, `prc`,
`shrout`, `vol`. See [`import_DSF_v2`](@ref) for the CIZ version.

The form without a connection opens one with [`with_wrds_connection`](@ref) (prompting for
credentials when `user` is empty), passes every other keyword through, and closes it afterwards.
"""
function import_DSF(wrds_conn::WRDSConnection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    logging_level::Symbol = :debug,
    )

    date_range = _validate_date_range(date_range)

    _import_progress(logging_level, "Getting daily stock file (SIZ)")
    postgre_query_dsf = """
        SELECT PERMNO, DATE, RET, PRC, SHROUT, VOL
            FROM crsp.dsf
            WHERE DATE >= \$1 AND DATE <= \$2
    """
    df_dsf = _wrds_dataframe(wrds_conn, postgre_query_dsf, (date_range[1], date_range[2]))
    _convert_integer_columns!(df_dsf)

    return df_dsf
end

# when there are no connections established
function import_DSF(; user::AbstractString = "", password::AbstractString = "", kwargs...)
    with_wrds_connection(conn -> import_DSF(conn; kwargs...); user=user, password=password)
end
# ------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
"""
    import_DSF_v2(wrds_conn; date_range, delisting, common_stock_only, rows_per_chunk, logging_level)
    import_DSF_v2(; user="", password="", date_range, delisting, common_stock_only,
        rows_per_chunk, logging_level)

Import the CRSP Daily Stock File from WRDS in the version 2.0 CIZ format, sorted by `permno`
and `dlycaldt`.

The form without a connection opens one with [`with_wrds_connection`](@ref) (prompting for
credentials when `user` is empty), passes every other keyword through, and closes it afterwards.

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `delisting::Bool`: also attach the `crsp.stkdelists` event columns on the delisting date.
  Default `true`.
- `common_stock_only::Bool`: keep only days on which the security is a US common stock listed
  on the NYSE, AMEX or NASDAQ and actively trading, the same universe as
  [`import_MSF_v2`](@ref). Default `true`; `false` keeps every security (ETFs, ADRs, ...).
- `rows_per_chunk::Integer`: approximate number of rows per query. The download is split into
  permno ranges so that the raw query result never holds the whole file. Default 5 million.
- `logging_level::Symbol`: Progress messages at `:debug` (default), `:info` or `:none`

!!! note "Delisting returns"
    Unlike the monthly file, the daily series needs no adjustment: CIZ emits the delisting return
    as an ordinary `dlyret` observation on the delisting date. `dlydelflg` marks that date, and
    `dlyretmissflg` records why a return could not be computed.
"""
function import_DSF_v2(wrds_conn::WRDSConnection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    delisting::Bool = true,
    common_stock_only::Bool = true,
    rows_per_chunk::Integer = 5_000_000,
    logging_level::Symbol = :debug,
    )

    date_range = _validate_date_range(date_range)
    _import_progress(logging_level, "Getting daily stock file (CIZ)")
    rows_per_chunk > 0 || throw(ArgumentError("rows_per_chunk must be positive"))

# dlydelflg marks a delisting day; dlyretmissflg records why a return could not be computed.
# resolved against the live schema so a missing flag column degrades instead of erroring.
    col_query = _get_postgres_columns("crsp", "stkdlysecuritydata"; wrds_conn=wrds_conn,
        prior_columns = ["PERMNO", "DLYCALDT", "DLYRET", "DLYPRC", "DLYVOL", "DLYCAP",
                         "DLYDELFLG", "DLYRETMISSFLG"])

    # Universe filter on the header record valid that day (issue #50). EXISTS rather than JOIN,
    # so a security can never be counted twice.
    universe_clause = !common_stock_only ? "" : """
          AND EXISTS (
            SELECT 1 FROM crsp.stksecurityinfohist AS s
             WHERE s.permno = d.permno
               AND d.dlycaldt BETWEEN s.secinfostartdt AND s.secinfoenddt
               AND $(_ciz_common_stock_filter("s."))
          )"""
    postgre_query_dsf = """
    SELECT $(join("d." .* col_query, ", "))
        FROM crsp.stkdlysecuritydata AS d
        WHERE d.dlycaldt >= \$1 AND d.dlycaldt <= \$2
          AND d.permno >= \$3 AND d.permno <= \$4
          $universe_clause
        ORDER BY d.permno, d.dlycaldt
    """

    # Download by permno range (issue #54): each query result is parsed and freed before the
    # next, and since the ranges are increasing the concatenation is already sorted.
    permno_ranges = _permno_chunks(wrds_conn, date_range, rows_per_chunk)
    _import_progress(logging_level, "Downloading daily stock file in $(length(permno_ranges)) chunks")
    df_dsf_v2 = nothing
    for (permno_lo, permno_hi) in permno_ranges
        df_chunk = _wrds_dataframe(wrds_conn, postgre_query_dsf,
            (date_range[1], date_range[2], permno_lo, permno_hi))
        if isnothing(df_dsf_v2)
            df_dsf_v2 = df_chunk
        else
            append!(df_dsf_v2, df_chunk; promote=true)
        end
    end

    _convert_integer_columns!(df_dsf_v2)
    disallowmissing!(df_dsf_v2, :dlycaldt)

    # attach the delisting event record on the delisting date itself (in place: keeps the order)
    if delisting
        _import_progress(logging_level, "Getting delisting events (CIZ) ... stkdelists")
        df_delist = _import_ciz_delistings(wrds_conn)
        rename!(df_delist, :delistingdt => :dlycaldt)
        leftjoin!(df_dsf_v2, df_delist, on = [:permno, :dlycaldt])
    end

    return df_dsf_v2
end

# when there are no connections established
function import_DSF_v2(; user::AbstractString = "", password::AbstractString = "", kwargs...)
    with_wrds_connection(conn -> import_DSF_v2(conn; kwargs...); user=user, password=password)
end


# Universe used by import_MSF_v2 and import_DSF_v2 (issue #50): US-incorporated common stocks
# (share type NS, equity, common) of operating companies, listed on the NYSE (N), AMEX (A) or
# NASDAQ (Q), regular way, actively trading. Columns live on crsp.msf_v2 and
# crsp.stksecurityinfohist; `prefix` qualifies them with a table alias.
const CIZ_COMMON_STOCK_FILTER = [
    "SHARETYPE = 'NS'", "SECURITYTYPE = 'EQTY'", "SECURITYSUBTYPE = 'COM'",
    "USINCFLG = 'Y'", "ISSUERTYPE IN ('ACOR', 'CORP')", "PRIMARYEXCH IN ('N', 'A', 'Q')",
    "CONDITIONALTYPE = 'RW'", "TRADINGSTATUSFLG = 'A'"]

_ciz_common_stock_filter(prefix::AbstractString = "") =
    join(prefix .* CIZ_COMMON_STOCK_FILTER, " AND ")

function _import_ciz_delistings(wrds_conn)
    df = _wrds_dataframe(wrds_conn, """
        SELECT PERMNO, DELISTINGDT, DELRET, DELACTIONTYPE, DELREASONTYPE,
               DELSTATUSTYPE, DELRETMISSTYPE
            FROM crsp.stkdelists
    """)
    return _convert_integer_columns!(df)
end

# Contiguous permno ranges covering every permno, each holding about `rows_per_chunk` daily rows
# over `date_range`. Permnos with a header record overlapping the range set the breakpoints; the
# first range starts at 0 and the last ends at typemax, so no permno can fall in a gap.
function _permno_chunks(wrds_conn, date_range, rows_per_chunk)
    df = _wrds_dataframe(wrds_conn, """
        SELECT DISTINCT permno FROM crsp.stksecurityinfohist
         WHERE secinfostartdt <= \$2 AND secinfoenddt >= \$1
         ORDER BY permno
    """, (date_range[1], date_range[2]))
    permnos = Int.(df.permno)
    return _permno_ranges(permnos, date_range, rows_per_chunk)
end

function _permno_ranges(permnos::AbstractVector{<:Integer}, date_range, rows_per_chunk)
    trading_days = ceil(Int, (Dates.value(date_range[2] - date_range[1]) + 1) * 252 / 365)
    permnos_per_chunk = max(1, rows_per_chunk ÷ max(trading_days, 1))
    starts = permnos[1:permnos_per_chunk:end]
    isempty(starts) && return [(0, typemax(Int32))]
    lo = vcat(0, starts[2:end])
    hi = vcat(starts[2:end] .- 1, typemax(Int32))
    return collect(zip(lo, hi))
end
# ------------------------------------------------------------------------------------------



# ------------------------------------------------------------------------------------------
# PRIVATE FUNCTIONS 
# TODO REWRITE THESE FUNCTIONS WITHOUT INTERPOLATION FOR SAFETY
# postgres_query = """
#     SELECT table_name
#       FROM information_schema.tables
#      WHERE table_schema = \$1
# """
# postgres_res = execute(wrds_conn, postgres_query, (table_schema,))
function _get_postgres_columns(table_schema, table_name; wrds_conn, prior_columns::Vector{String} = [""])

    # Parameterized query to prevent SQL injection
    postgres_query = """
        SELECT column_name
          FROM information_schema.columns
         WHERE table_schema = \$1
           AND table_name   = \$2
        """

    postgres_columns = _wrds_dataframe(wrds_conn, postgres_query, (table_schema, table_name)).column_name
    if isempty(prior_columns) || prior_columns == [""]
        return uppercase.(postgres_columns)
    else
        return intersect(uppercase.(postgres_columns), uppercase.(prior_columns))
    end
end

# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
# function list_crsp(;
#     wrds_conn, user, password)

#     list_libraries = """
#         WITH RECURSIVE "names"("name") AS (
#             SELECT n.nspname AS "name"
#                 FROM pg_catalog.pg_namespace n
#                 WHERE n.nspname !~ '^pg_'
#                     AND n.nspname <> 'information_schema')
#             SELECT "name"
#                 FROM "names"
#                 WHERE pg_catalog.has_schema_privilege(
#                     current_user, "name", 'USAGE') = TRUE;
#         """
#     res_list_libraries = execute(wrds_conn, list_libraries);
#     df_libraries = DataFrame(columntable(res_list_libraries))
#     @rsubset(df_libraries, occursin(r"crsp", :name) )

#     library = "crsp"
#     list_tables = """
#         SELECT table_name FROM INFORMATION_SCHEMA.views
#             WHERE table_schema IN ('$library');
#         """
#     res_list_tables = execute(wrds_conn, list_tables);
#     df_tables = DataFrame(columntable(res_list_tables))
#     @rsubset(df_tables, occursin(r"mse", :table_name) )

#     return run_sql_query(conn, query)


# end
# --------------------------------------------------------------------------------------------------
