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
    import_MSF(; date_range, variables, user="", password="")

Import the legacy (SIZ) CRSP Monthly Stock File from WRDS, restricted to common stocks
(`shrcd` 10 or 11) listed on the NYSE, AMEX or NASDAQ (`exchcd` 1, 2 or 3) during the month.

Each `crsp.msf` row is matched to the `crsp.msenames` record valid on its date, and to the
`crsp.msedelist` delisting record of the same month when there is one. The join and the filters
run on the WRDS server, so excluded securities are never downloaded.

# Arguments
- `wrds_conn::Connection`: An existing Postgres connection to WRDS; creates one if empty

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `variables::Vector{String}`: additional columns from `crsp.msf` or `crsp.msenames`, in any case

# Returns
- `DataFrame` with `permno`, `date`, `datem`, `ret`, `retx`, `shrout`, `prc`, `altprc`,
  `exchcd`, `hsiccd`, `naics`, `dlret`, `dlstcd` and the requested `variables` (lowercase),
  sorted by `permno` and `date`. Use [`build_MSF!`](@ref) to add market caps and
  delisting-adjusted returns.
"""
function import_MSF(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    variables::Vector{String} = [""]
    )

    date_range = _validate_date_range(date_range)

    msf_default = ["PERMNO", "DATE", "RET", "RETX", "SHROUT", "PRC", "ALTPRC"]
    msenames_default = ["EXCHCD", "HSICCD", "NAICS"]
    msedelist_default = ["DLRET", "DLSTCD"]

    # extra variables come from msf if it has them, otherwise from msenames
    extra = @p uppercase.(variables) |> filter(!isempty) |> unique |>
        setdiff(__, vcat(msf_default, msenames_default, msedelist_default))
    msf_cols = _get_postgres_columns("crsp", "msf"; wrds_conn=wrds_conn)
    msenames_cols = _get_postgres_columns("crsp", "msenames"; wrds_conn=wrds_conn)
    extra_msf = intersect(extra, msf_cols)
    extra_msenames = intersect(setdiff(extra, extra_msf), msenames_cols)
    unknown = setdiff(extra, extra_msf, extra_msenames)
    !isempty(unknown) && @warn "Variables not in crsp.msf or crsp.msenames: $(join(unknown, ", "))"

    select_cols = join(vcat(
        "m." .* vcat(msf_default, extra_msf),
        "n." .* vcat(msenames_default, extra_msenames),
        "d." .* msedelist_default), ", ")

    # msenames records do not overlap, and msedelist has one record per permno, so the joins
    # cannot duplicate msf rows. Filtering on exchcd IN (1,2,3) drops halted (-2), suspended (-1)
    # and off-exchange (0) months (issue #40).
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
    _convert_integer_columns!(df_msf)
    "naics" in names(df_msf) && (df_msf.naics = passmissing(String7).(df_msf.naics))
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
        Symbol.(lowercase.(vcat(extra_msf, extra_msenames)))
    ))
    select!(df_msf, var_select)

    return df_msf
end

# when there are no connections established
function import_MSF(;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    variables::Vector{String} = [""],
    user::AbstractString = "", password::AbstractString = "")

    with_wrds_connection(user=user, password=password) do conn
        import_MSF(conn; date_range=date_range, variables=variables)
    end
end
# ------------------------------------------------------------------------------------------


# ------------------------------------------------------------------------------------------
"""
    build_MSF!(df_msf::DataFrame; missing_delisting_return, save, trim_cols, clean_cols, verbose)

Clean up the legacy CRSP Monthly Stock File (see [`import_MSF`](@ref)): add the market cap
`mktcap` (missing when zero), its one-month lag `l1m_mktcap`, and the delisting-adjusted return
`ret_adj`.

`ret_adj` is `ret` except in a delisting month:
- with a delisting return, `(1 + ret) * (1 + dlret) - 1`, taking `ret` as 0 if the stock did
  not trade that month;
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
  `date`, `datem`, `ret`, `ret_adj`, `mktcap`, `l1m_mktcap`, `retx`, `naics`, `hsiccd`
- `clean_cols::Bool`: Clean up the columns of the dataframe to be of type Float64; Default is `false` and leaves the Decimal type intact

# Returns
- `df::DataFrame`: DataFrame with crsp MSF file "cleaned"
"""
function build_MSF!(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false,
    verbose::Bool=false
    )

    required = ["shrout", "prc", "permno", "datem", "dlstcd", "ret", "dlret"]
    missing_cols = setdiff(required, names(df))
    !isempty(missing_cols) && throw(ArgumentError("Missing required columns: $(join(missing_cols, ", "))"))

# Create marketcap:
    # a zero market cap (zero price or shares) is set to missing inside the row function: assigning
    # `missing` afterwards fails when the column has no missing values (issue #37)
    transform!(df, [:shrout, :prc] =>
        ByRow((s, p) -> (m = s * abs(p); isequal(m, 0) ? missing : m)) => :mktcap)
    # @rtransform!(df, :mktcap = :shrout * :cfacshr * abs(:altprc) / :cfacpr) # in 1000s
    # in some instances (spin-offs and other distributions we have cfacpr not equal to cfacshr)

# Lagged marketcap
    sort!(df, [:permno, :datem])
    # method 1: lag and then merge back
    # df_msf_mktcap_lag = @select(df_msf,
    #         :datem = :datem + Month(1), :permno, :l1m_mktcap2 = :mktcap)
    # df_msf = leftjoin(df_msf, df_msf_mktcap_lag, on = [:permno, :datem])
    # panellag!(df, :permno, :datem, :mktcap, :l1m_mktcap, Month(1))
    transform!(groupby(df, :permno), 
        [:mktcap, :datem] => ( (v, t) -> tlag(v, t, n=Month(1)) ) => :l1m_mktcap)

# Delisting-adjusted returns (issue #38): the SIZ delisting return runs from the last trade to
    # the delisting value, so it compounds with the month's trading return (missing if the stock
    # did not trade that month). This matches the CIZ treatment in build_MSF_v2!.
    transform!(df,
        AsTable([:ret, :dlstcd, :dlret]) =>
        ByRow(r -> _adjust_siz_delisting_return(r.ret, r.dlstcd, r.dlret;
            missing_delisting_return = missing_delisting_return)) => :ret_adj)

# select variables and save
    if trim_cols
        select!(df, intersect([:permno, :date, :datem, :ret, :ret_adj, :mktcap, :l1m_mktcap,
            :retx, :naics, :hsiccd], propertynames(df)))
    end

    if clean_cols
        verbose && (@info ". Converting decimal type columns to Float64.")
        for col in names(df)
            if eltype(df[!, col]) == Union{Missing,Decimal} || eltype(df[!, col]) <: Union{Missing,AbstractFloat}
                df[!, col] = convert.(Union{Missing,Float64}, df[!, col])
            elseif eltype(df[!, col]) == Decimal || eltype(df[!, col]) <: AbstractFloat
                df[!, col] = Float64.(df[!, col])
            end
        end
    end

    if !isempty(save)
        !isdir(save) && throw(ArgumentError("save argument referes to a non-existing directory: $save"))
        CSV.write(save * "/msf.csv.gz", df, compress=true)
    end

    return df
end

# --
function build_MSF(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false,
    verbose::Bool=false
    )

    df_res = copy(df)
    build_MSF!(df_res; missing_delisting_return = missing_delisting_return,
        save = save, trim_cols = trim_cols, clean_cols = clean_cols, verbose = verbose)
    return df_res
end

# --
function build_MSF(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false
    )

    df = import_MSF(wrds_conn; date_range=date_range);
    build_MSF!(df, save = save, trim_cols = trim_cols, clean_cols = clean_cols)

    return df
end

# --
function build_MSF(;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false
    )

    df = import_MSF(; date_range = date_range);
    build_MSF!(df, save = save, trim_cols = trim_cols, clean_cols = clean_cols)

    return df
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    build_MSF_v2!(df; missing_delisting_return, save, clean_cols, verbose)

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

For `:delret` and `:imputed`, a missing `mthret` (no trade during the month) counts as 0, so
the adjusted return is the delisting return itself.

# Arguments
- `df::AbstractDataFrame`: CIZ monthly data; requires `mthret` and `mthdelflg`. The columns
  `delret`, `delactiontype` and `delreasontype` are used when present (they are returned by
  `import_MSF_v2(...; delisting=true)`, which is the default).

# Keywords
- `missing_delisting_return::Union{Real,Nothing}`: value compounded in for performance-related
  delistings with no reported delisting return. Defaults to `-0.30` following Shumway (1997).
  Pass `nothing` to disable imputation.
- `save::String`: write a gzipped copy to `\$save/msf_v2.csv.gz`.
- `clean_cols::Bool`: convert `Decimal` columns to `Float64`.
- `verbose::Bool`: print how many rows fell into each `mthret_adj_src` bucket.

# Returns
- `df::DataFrame`: the input, modified in place.

# Examples
```julia
df = import_MSF_v2(wrds_conn; date_range = (Date("2000-01-01"), Date("2002-01-01")))
build_MSF_v2!(df; verbose = true)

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
    verbose::Bool = false
    )

    required = ["mthret", "mthdelflg"]
    missing_cols = setdiff(required, names(df))
    !isempty(missing_cols) && throw(ArgumentError(
        "Missing required columns: $(join(missing_cols, ", ")). " *
        "`import_MSF_v2` returns these; if you selected columns manually, keep `mthdelflg`."))

    # the stkdelists columns are absent when import_MSF_v2 was called with delisting=false
    event_cols = ["delret", "delactiontype", "delreasontype"]
    has_events = isempty(setdiff(event_cols, names(df)))

    if has_events
        transform!(df,
            AsTable([:mthret, :mthdelflg, :delret, :delactiontype, :delreasontype]) =>
            ByRow(r -> _adjust_delisting_return(r.mthret, r.mthdelflg, r.delret,
                    r.delactiontype, r.delreasontype;
                    missing_delisting_return = missing_delisting_return)) =>
            [:mthret_adj, :mthret_adj_src])
    else
        transform!(df,
            AsTable([:mthret, :mthdelflg]) =>
            ByRow(r -> _adjust_delisting_return(r.mthret, r.mthdelflg,
                    missing, missing, missing;
                    missing_delisting_return = missing_delisting_return)) =>
            [:mthret_adj, :mthret_adj_src])
    end

    if verbose
        counts = sort(combine(groupby(df, :mthret_adj_src), nrow => :n), :n, rev = true)
        @info ". Delisting treatment applied to $(nrow(df)) security-months:"
        for r in eachrow(counts)
            println("    ", rpad(string(r.mthret_adj_src), 14), r.n)
        end
        !has_events && @info ". No delisting event columns found; " *
            "call `import_MSF_v2(...; delisting=true)` to adjust G-flagged months."
    end

    if clean_cols
        verbose && (@info ". Converting decimal type columns to Float64.")
        for col in names(df)
            if eltype(df[!, col]) == Union{Missing,Decimal} || eltype(df[!, col]) <: Union{Missing,AbstractFloat}
                df[!, col] = convert.(Union{Missing,Float64}, df[!, col])
            elseif eltype(df[!, col]) == Decimal || eltype(df[!, col]) <: AbstractFloat
                df[!, col] = Float64.(df[!, col])
            end
        end
    end

    if !isempty(save)
        !isdir(save) && throw(ArgumentError("save argument refers to a non-existing directory: $save"))
        CSV.write(save * "/msf_v2.csv.gz", df, compress=true)
    end

    return df
end

# --
"""
    build_MSF_v2(df; missing_delisting_return, save, clean_cols, verbose)

Non-mutating version of [`build_MSF_v2!`](@ref).
"""
function build_MSF_v2(
    df::AbstractDataFrame;
    missing_delisting_return::Union{Real,Nothing} = -0.30,
    save::AbstractString = "",
    clean_cols::Bool = false,
    verbose::Bool = false
    )

    df_res = copy(df)
    build_MSF_v2!(df_res; missing_delisting_return = missing_delisting_return,
        save = save, clean_cols = clean_cols, verbose = verbose)
    return df_res
end
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    import_MSF_v2(wrds_conn; date_range, variables, delisting, common_stock_only, logging_level)

Import the CRSP Monthly Stock File (MSF) from CRSP on WRDS PostGres server from the version 2.0 CIZ files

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
- `logging_level::Symbol`: How to log results

# Returns
- `df_msf_final::DataFrame`: DataFrame with msf crsp file, sorted by `permno` and `mthcaldt`

!!! note "Delisting returns"
    `mthret` is CRSP's value, unmodified. CRSP folds the delisting return into it for most
    delisting months, but `mthdelflg` records two exceptions: `G` excludes a delisting return
    that is nonetheless known, and `M` marks one that is unavailable. Call [`build_MSF_v2!`](@ref)
    to add an adjusted return, or read `mthdelflg` and handle it yourself. The SIZ to CIZ demo
    page walks through the comparison with the legacy files.
"""
function import_MSF_v2(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    variables::Vector{String} = [""],
    delisting::Bool = true,
    common_stock_only::Bool = true,
    logging_level::Symbol = :debug, # either none, debug, info etc... tbd
    )

    date_range = _validate_date_range(date_range)
    extra = @p uppercase.(variables) |> filter(!isempty) |> unique

    # ----------------------------------------------------------------------------------------------
    @debug "Getting monthly stock file (CIZ) ... msf_v2"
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
        @debug "Getting delisting events (CIZ) ... stkdelists"
        df_delist = _import_ciz_delistings(wrds_conn)
        transform!(df_delist, :delistingdt => ByRow(MonthlyDate) => :datem)
        select!(df_delist, Not(:delistingdt))
        leftjoin!(df_msf_v2, df_delist, on = [:permno, :datem])
    end
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    @debug "Getting StkSecurityInfoHist (CIZ)"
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

    @debug "Merging stock prices, info file"
    # left join: keep every monthly observation even without a header record
    df_msf_v2 = FlexiJoins.leftjoin(
        (df_msf_v2, df_stksecurityinfo),
        by_key(:permno) & by_pred(:mthcaldt, ∈, x->x.secinfostartdt..x.secinfoenddt) )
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

    @p df_msf_v2 |> select!(__, var_select) |> sort!(__, [:permno, :mthcaldt]) |>
        disallowmissing!(__, [:mthcaldt])
    if "naics" in names(df_msf_v2)
        transform!(df_msf_v2, :naics => (x -> replace(x, "0" => missing)) => :naics)
    end
    # ----------------------------------------------------------------------------------------------

    return df_msf_v2
end

# ------------------------------------------------------------------------------------------
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
function import_DSF(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    logging_level::Symbol = :debug, # either none, debug, info etc... tbd
    )

    date_range = _validate_date_range(date_range)

    # set up the query for msf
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
function import_DSF(;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    user::AbstractString = "", password::AbstractString = "")

    with_wrds_connection(user=user, password=password) do conn
        import_DSF(conn; date_range=date_range)
    end
end
# ------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
"""
    import_DSF_v2(wrds_conn; date_range, delisting, common_stock_only, rows_per_chunk, logging_level)
    import_DSF_v2(; date_range, delisting, common_stock_only, rows_per_chunk, logging_level,
        user, password)

Import the CRSP Daily Stock File from WRDS in the version 2.0 CIZ format, sorted by `permno`
and `dlycaldt`.

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `delisting::Bool`: also attach the `crsp.stkdelists` event columns on the delisting date.
  Default `true`.
- `common_stock_only::Bool`: keep only days on which the security is a US common stock listed
  on the NYSE, AMEX or NASDAQ and actively trading, the same universe as
  [`import_MSF_v2`](@ref). Default `true`; `false` keeps every security (ETFs, ADRs, ...).
- `rows_per_chunk::Integer`: approximate number of rows per query. The download is split into
  permno ranges so that the raw query result never holds the whole file. Default 5 million.
- `logging_level::Symbol`: How to log results

!!! note "Delisting returns"
    Unlike the monthly file, the daily series needs no adjustment: CIZ emits the delisting return
    as an ordinary `dlyret` observation on the delisting date. `dlydelflg` marks that date, and
    `dlyretmissflg` records why a return could not be computed.
"""
function import_DSF_v2(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    delisting::Bool = true,
    common_stock_only::Bool = true,
    rows_per_chunk::Integer = 5_000_000,
    logging_level::Symbol = :debug, # either none, debug, info etc... tbd
    )

    date_range = _validate_date_range(date_range)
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
    @debug "Downloading daily stock file in $(length(permno_ranges)) chunks"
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
        @debug "Getting delisting events (CIZ) ... stkdelists"
        df_delist = _import_ciz_delistings(wrds_conn)
        rename!(df_delist, :delistingdt => :dlycaldt)
        leftjoin!(df_dsf_v2, df_delist, on = [:permno, :dlycaldt])
    end

    return df_dsf_v2
end

# when there are no connections established
function import_DSF_v2(;
    date_range::Tuple{Date, Date} = (CRSP_START, Dates.today()),
    delisting::Bool = true,
    common_stock_only::Bool = true,
    rows_per_chunk::Integer = 5_000_000,
    logging_level::Symbol = :debug,
    user::AbstractString = "", password::AbstractString = "")

    with_wrds_connection(user=user, password=password) do conn
        import_DSF_v2(conn; date_range=date_range, delisting=delisting,
                      common_stock_only=common_stock_only, rows_per_chunk=rows_per_chunk,
                      logging_level=logging_level)
    end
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


function _get_postgres_table(table_schema, table_name; wrds_conn, prior_columns::Vector{String} = [""])

    if isempty(prior_columns) || prior_columns == [""]
        columns = "*"
    else
        # Column names are validated against schema when used with _get_postgres_columns
        columns = join(uppercase.(prior_columns), ", ")
    end

    # Quote identifiers to prevent SQL injection
    schema_q = replace(table_schema, "\"" => "\"\"")
    table_q = replace(table_name, "\"" => "\"\"")
    postgres_query = """
        SELECT $columns
        FROM \"$schema_q\".\"$table_q\"
    """

    return columntable(_wrds_query(wrds_conn, postgres_query))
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
