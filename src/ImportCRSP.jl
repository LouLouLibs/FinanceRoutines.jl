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
    import_MSF(;
        date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
        variables::String = "", user="", password="")

Import the CRSP Monthly Stock File (MSF) from CRSP on WRDS PostGre server

# Arguments
- `wrds_conn::Connection`: An existing Postgres connection to WRDS; creates one if empty

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `variables::Vector{String}`: A vector of String of additional variable to include in the download

# Returns
- `df_msf_final::DataFrame`: DataFrame with msf crsp file
"""
function import_MSF(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
    variables::Vector{String} = [""]
    )

    date_range = _validate_date_range(date_range)

    # -- GETTING COLUMN NAMES
    # download potential columns
    msenames_columns = _get_postgres_columns("crsp", "msenames"; wrds_conn=wrds_conn,
        prior_columns = vcat(["PERMNO", "NAMEDT", "NAMEENDT", "SHRCD", "EXCHCD", "HEXCD", 
                              "NAICS", "HSICCD", "CUSIP"],
                            uppercase.(variables))
    )
    msenames_columns = join(uppercase.(msenames_columns), ", ")

    msf_columns = _get_postgres_columns("crsp", "msf"; wrds_conn=wrds_conn,
        prior_columns = vcat(["PERMNO","PERMCO","DATE","PRC","ALTPRC","RET","RETX","SHROUT","CFACPR","CFACSHR"],
                             uppercase.(variables))
    )
    msf_columns = join(uppercase.(msf_columns), ", ")

    # -- GETTING MSF
    # set up the query for msf
    postgre_query_msf = """
        SELECT $msf_columns
            FROM crsp.msf
            WHERE DATE >= \$1 AND DATE <= \$2
    """
    res_q_msf = execute(wrds_conn, postgre_query_msf, (date_range[1], date_range[2]))
    df_msf = DataFrame(columntable(res_q_msf))
    transform!(df_msf,     # clean up the dataframe
        names(df_msf, check_integer.(eachcol(df_msf))) .=> (x->convert.(Union{Missing, Int}, x));
        renamecols = false);

    # -- GETTING MSENAMES
    postgre_query_msenames = """
        SELECT $msenames_columns
            FROM crsp.msenames
    """
    res_q_msenames = execute(wrds_conn, postgre_query_msenames)
    df_msenames = DataFrame(columntable(res_q_msenames)) ;
    transform!(df_msenames,
        names(df_msenames, check_integer.(eachcol(df_msenames))) .=> (x->convert.(Union{Missing, Int}, x));
        renamecols = false) ;
    df_msenames[!, :cusip] .= String15.(df_msenames[!, :cusip]);
    df_msenames[ .!ismissing.(df_msenames.naics) , :naics] .= String7.(skipmissing(df_msenames[!, :naics]));
    @p df_msenames |> filter!(_.exchcd <= 3 && _.shrcd ∈ (10,11))
    
# set up the query for msedelist
    postgre_query_msedelist = """
        SELECT PERMNO, DLSTDT, DLRET, DLSTCD
            FROM crsp.msedelist
    """
    res_q_msedelist = execute(wrds_conn, postgre_query_msedelist)
    df_msedelist = DataFrame(columntable(res_q_msedelist)) ;
    transform!(df_msedelist,
        names(df_msedelist, check_integer.(eachcol(df_msedelist))) .=> (x->convert.(Union{Missing, Int}, x));
        renamecols = false) ;
    transform!(df_msedelist, :dlstdt => ByRow(MonthlyDate) => :datem)

# --- merge all of the datasets together
    df_msf_final = FlexiJoins.innerjoin(
        (df_msf, df_msenames),
        by_key(:permno) & by_pred(:date, ∈, x->x.namedt..x.nameendt)
    )
    transform!(df_msf_final, :date => ByRow(MonthlyDate) => :datem)

    df_msf_final = leftjoin(df_msf_final, df_msedelist, on = [:permno, :datem])

    var_select = unique(vcat(
        :permno, # Security identifier
        :date, # Date of the observation
        :datem,
        :ret, # Return
        :retx, # Return excluding dividends
        :shrout, # Shares outstanding (in thousands)
        :prc,
        :altprc, # Last traded price in a month
        :exchcd, # Exchange code
        :hsiccd, # Industry code
        :naics, # Industry code
        :dlret, # Delisting return
        :dlstcd, # Delisting code
        Symbol.(intersect(variables, names(df_msf_final)))
    ))

    select!(df_msf_final, var_select)

    sort!(df_msf_final, [:permno, :date]);
    # unique(df_msf_final, [:permno, :date])

    return df_msf_final

end

# when there are no connections establisheds
function import_MSF(;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Date("2030-01-01")),
    variables::Vector{String} = [""],
    user::AbstractString = "", password::AbstractString = "")

    with_wrds_connection(user=user, password=password) do conn
        import_MSF(conn; date_range=date_range, variables=variables)
    end
end
# ------------------------------------------------------------------------------------------


# ------------------------------------------------------------------------------------------
"""
    build_MSF!(df_msf::DataFrame; save, trim_cols, clean_cols, verbose)

Clean up the CRSP Monthly Stock File (see `import_MSF`)

# Arguments
- `df::DataFrame`: A standard dataframe with CRSP MSF data (minimum variables are in `import_MSF`)

# Keywords
- `save::String`: Save a gzip version of the data on path `\$save/msf.csv.gz`; Default does not save the data.
- `trim_cols::Bool`: Only keep a subset of relevant columns in the final dataset: `permno`,
  `date`, `datem`, `ret`, `ret_adj`, `mktcap`, `l1m_mktcap`, `retx`, `naics`, `hsiccd`
- `clean_cols::Bool`: Clean up the columns of the dataframe to be of type Float64; Default is `false` and leaves the Decimal type intact

# Returns
- `df::DataFrame`: DataFrame with crsp MSF file "cleaned"
"""
function build_MSF!(
    df::AbstractDataFrame;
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

# Adjusted returns (see tidy finance following Bali, Engle, and Murray)
    transform!(df, 
        AsTable([:ret, :dlstcd, :dlret]) => 
        ByRow(r -> ismissing(r.dlstcd) ? r.ret :
                     !ismissing(r.dlret) ? r.dlret :
                       (r.dlstcd in (500, 520, 580, 584) || (551 <= r.dlstcd <= 574)) ? -0.3 : 
                         r.dlstcd == 100 ? r.ret : -1.0
            ) => :ret_adj)
    # @rtransform! df :ret_adj =
    #     ismissing(:dlstcd) ? :ret :
    #         !ismissing(:dlret) ? :dlret :
    #             (:dlstcd ∈ (500, 520, 580, 584)) || ((:dlstcd >= 551) & (:dlstcd <= 574)) ? -0.3 :
    #                 :dlstcd == 100 ? :ret : -1.0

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
    save::AbstractString = "",
    trim_cols::Bool = false,
    clean_cols::Bool=false,
    verbose::Bool=false
    )

    df_res = copy(df)
    build_MSF!(df_res, save = save, trim_cols = trim_cols, clean_cols = clean_cols, verbose = verbose)
    return df_res
end

# --
function build_MSF(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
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
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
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

See also [`build_MSF!`](@ref) for the legacy SIZ equivalent, which *replaces* rather than compounds
because SIZ `dlret` is a monthly total whereas CIZ `delret` is a within-month event return.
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
    import_MSF_v2(wrds_conn; date_range, variables, delisting, logging_level)

Import the CRSP Monthly Stock File (MSF) from CRSP on WRDS PostGres server from the version 2.0 CIZ files

# Arguments
- `wrds_conn::Connection`: An existing Postgres connection to WRDS; creates one if empty

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `variables::Vector{String}`: A vector of String of additional variable to include in the download
- `delisting::Bool`: also download `crsp.stkdelists` and attach the delisting event columns
  (`delret`, `delactiontype`, `delreasontype`, `delstatustype`, `delretmisstype`). Default `true`.
  Required by [`build_MSF_v2!`](@ref) to adjust `G`-flagged months.
- `logging_level::Symbol`: How to log results

# Returns
- `df_msf_final::DataFrame`: DataFrame with msf crsp file

!!! note "Delisting returns"
    `mthret` is CRSP's value, unmodified. CRSP folds the delisting return into it for most
    delisting months, but `mthdelflg` records two exceptions: `G` excludes a delisting return
    that is nonetheless known, and `M` marks one that is unavailable. Call [`build_MSF_v2!`](@ref)
    to add an adjusted return, or read `mthdelflg` and handle it yourself. The SIZ to CIZ demo
    page walks through the comparison with the legacy files.
"""
function import_MSF_v2(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
    variables::Vector{String} = [""],
    delisting::Bool = true,
    logging_level::Symbol = :debug, # either none, debug, info etc... tbd
    )

    date_range = _validate_date_range(date_range)

    # ----------------------------------------------------------------------------------------------
    # the easy way
    @debug "Getting monthly stock file (CIZ) ... msf_v2"
    msf_v2_columns = _get_postgres_columns("crsp", "msf_v2"; wrds_conn=wrds_conn) |> sort
    # mthdelflg / mthretflg are already columns on crsp.msf_v2, so they cost nothing extra:
    # mthdelflg records whether the delisting return is included in mthret (see build_MSF_v2!)
    col_select = ["permno", "hdrcusip", "mthcaldt", "mthprc", "mthret", "mthcap", "shrout",
        "mthretx", "mthprevcap", "mthprevprc", "permco", "mthdelflg", "mthretflg"]
    # unique after uppercase so a user-passed default (in any case) does not duplicate a SELECT column
    col_query = @p vcat(col_select, variables) |>
        uppercase.(__) |> unique |> filter(!isempty) |> filter(_ ∈ msf_v2_columns)
    # note that selecting all variables to download here is a lot slower than with msf_v1 because of the many more variables ...

    postgre_query_msf = """
    SELECT $(join(col_query, ", "))
        FROM crsp.msf_v2
        WHERE MTHCALDT >= \$1 AND MTHCALDT <= \$2
          AND SHARETYPE = 'NS' AND SECURITYTYPE = 'EQTY' AND SECURITYSUBTYPE = 'COM'
          AND USINCFLG = 'Y' AND ISSUERTYPE IN ('ACOR', 'CORP')
          AND PRIMARYEXCH IN ('N', 'A', 'Q') AND CONDITIONALTYPE = 'RW' AND TRADINGSTATUSFLG = 'A'
    """
    df_msf_v2 = execute(wrds_conn, postgre_query_msf, (date_range[1], date_range[2])) |> DataFrame;

    transform!(df_msf_v2,     # clean up the dataframe
        names(df_msf_v2, check_integer.(eachcol(df_msf_v2))) .=> (x->convert.(Union{Missing, Int}, x));
        renamecols = false);
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    # Delisting events.
    #
    # CIZ folds delisting returns into mthret for most delisting months, but MthDelFlg 'G' excludes
    # a known DelRet and 'M' has none available. crsp.stkdelists holds exactly one event per
    # permno-month (verified: 29,833 permno-months, all n=1), so this join cannot duplicate rows.
    # The table is small (~35k rows), so it is pulled unfiltered.
    if delisting
        @debug "Getting delisting events (CIZ) ... stkdelists"
        postgre_query_delist = """
            SELECT PERMNO, DELISTINGDT, DELRET, DELACTIONTYPE, DELREASONTYPE,
                   DELSTATUSTYPE, DELRETMISSTYPE
                FROM crsp.stkdelists
        """
        df_delist = execute(wrds_conn, postgre_query_delist) |> DataFrame
        transform!(df_delist,
            names(df_delist, check_integer.(eachcol(df_delist))) .=>
                (x->convert.(Union{Missing, Int}, x));
            renamecols = false)
        transform!(df_delist, :delistingdt => ByRow(MonthlyDate) => :datem)
        select!(df_delist, Not(:delistingdt))

        transform!(df_msf_v2, :mthcaldt => ByRow(MonthlyDate) => :datem)
        df_msf_v2 = leftjoin(df_msf_v2, df_delist, on = [:permno, :datem])
    end
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    # ------
    @debug "Getting StkSecurityInfoHist (CIZ)"
    # stksecurityinfo = _get_postgres_columns("crsp", "stksecurityinfohist"; wrds_conn=wrds_conn)
    stksecurityinfo_cols = vcat(
        ["PERMNO", "SecInfoStartDt", "SecInfoEndDt", "IssuerNm", "ShareClass",
         "PrimaryExch", "TradingStatusFlg", "NAICS", "SICCD", "HDRCUSIP"],
        uppercase.(variables)) |> filter(!isempty) |> unique
    stksecurityinfo_cols = _get_postgres_columns("crsp", "stksecurityinfohist"; wrds_conn=wrds_conn,
        prior_columns = stksecurityinfo_cols) |> sort
    stksecurityinfo_query = join(stksecurityinfo_cols, ", ")

    postgre_query_stksecurityinfo = "SELECT $stksecurityinfo_query FROM crsp.stksecurityinfohist"
    df_stksecurityinfo = execute(wrds_conn, postgre_query_stksecurityinfo) |> DataFrame;
    transform!(df_stksecurityinfo,
        names(df_stksecurityinfo, check_integer.(eachcol(df_stksecurityinfo))) .=> 
            (x->convert.(Union{Missing, Int}, x));
        renamecols = false) ;
    disallowmissing!(df_stksecurityinfo, [:permno, :secinfostartdt, :secinfoenddt, :issuernm, :hdrcusip])

    # ------
    @debug "Merging stock prices, info file"
    # we do left-join here because we dont want to lose obs. 
    df_msf_v2 = FlexiJoins.leftjoin( 
        (df_msf_v2, df_stksecurityinfo),
        by_key(:permno) & by_pred(:mthcaldt, ∈, x->x.secinfostartdt..x.secinfoenddt) )
    # ----------------------------------------------------------------------------------------------


    # ----------------------------------------------------------------------------------------------
    # only include siccd/naics if they exist in the DataFrame
    optional_cols = intersect([:siccd, :naics], Symbol.(names(df_msf_v2)))
    # delisting event columns, present only when `delisting=true`
    delist_cols = intersect(
        [:delret, :delactiontype, :delreasontype, :delstatustype, :delretmisstype],
        Symbol.(names(df_msf_v2)))
    # `datem` already exists when the delisting join ran; build it here otherwise so that the
    # column survives the select! below (downstream `add_gvkey_to_msf` relies on it)
    "datem" in names(df_msf_v2) ||
        transform!(df_msf_v2, :mthcaldt => ByRow(MonthlyDate) => :datem)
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
        # :mthvol, :mthprcvol # volume and price volume
        optional_cols,
        delist_cols,
        Symbol.(intersect(variables, names(df_msf_v2)))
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


# ------------------------------------------------------------------------------------------
# --------------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
function import_DSF(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
    logging_level::Symbol = :debug, # either none, debug, info etc... tbd
    )

    date_range = _validate_date_range(date_range)

    # set up the query for msf
    postgre_query_dsf = """
        SELECT PERMNO, DATE, RET, PRC, SHROUT, VOL
            FROM crsp.dsf
            WHERE DATE >= \$1 AND DATE <= \$2
    """
    df_dsf = execute(wrds_conn, postgre_query_dsf, (date_range[1], date_range[2])) |> DataFrame
    # clean up the dataframe
    transform!(df_dsf,
        names(df_dsf, check_integer.(eachcol(df_dsf))) .=> (x->convert.(Union{Missing, Int}, x));
        renamecols = false)

    return df_dsf
end

# when there are no connections established
function import_DSF(;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
    user::AbstractString = "", password::AbstractString = "")

    with_wrds_connection(user=user, password=password) do conn
        import_DSF(conn; date_range=date_range)
    end
end
# ------------------------------------------------------------------------------------------



# --------------------------------------------------------------------------------------------------
"""
    import_DSF_v2(wrds_conn; date_range, delisting, logging_level)
    import_DSF_v2(; date_range, delisting, logging_level, user, password)

Import the CRSP Daily Stock File from WRDS in the version 2.0 CIZ format.

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `delisting::Bool`: also attach the `crsp.stkdelists` event columns on the delisting date.
  Default `true`.
- `logging_level::Symbol`: How to log results

!!! note "Delisting returns"
    Unlike the monthly file, the daily series needs no adjustment: CIZ emits the delisting return
    as an ordinary `dlyret` observation on the delisting date. `dlydelflg` marks that date, and
    `dlyretmissflg` records why a return could not be computed.
"""
function import_DSF_v2(wrds_conn::Connection;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
    delisting::Bool = true,
    logging_level::Symbol = :debug, # either none, debug, info etc... tbd
    )

    date_range = _validate_date_range(date_range)

# set up the query for dsf
# dlydelflg marks a delisting day; dlyretmissflg records why a return could not be computed.
# resolved against the live schema so a missing flag column degrades instead of erroring.
    col_query = _get_postgres_columns("crsp", "stkdlysecuritydata"; wrds_conn=wrds_conn,
        prior_columns = ["PERMNO", "DLYCALDT", "DLYRET", "DLYPRC", "DLYVOL", "DLYCAP",
                         "DLYDELFLG", "DLYRETMISSFLG"])

    postgre_query_dsf = """
    SELECT $(join(col_query, ", "))
        FROM crsp.stkdlysecuritydata
        WHERE DLYCALDT >= \$1 AND DLYCALDT <= \$2
    """
    df_dsf_v2 = execute(wrds_conn, postgre_query_dsf, (date_range[1], date_range[2])) |> DataFrame

    # clean up the dataframe
    transform!(df_dsf_v2,
        names(df_dsf_v2, check_integer.(eachcol(df_dsf_v2))) .=> (x->convert.(Union{Missing, Int}, x));
        renamecols = false)

    disallowmissing!(df_dsf_v2, :dlycaldt)

    # attach the delisting event record on the delisting date itself
    if delisting
        @debug "Getting delisting events (CIZ) ... stkdelists"
        postgre_query_delist = """
            SELECT PERMNO, DELISTINGDT, DELRET, DELACTIONTYPE, DELREASONTYPE,
                   DELSTATUSTYPE, DELRETMISSTYPE
                FROM crsp.stkdelists
        """
        df_delist = execute(wrds_conn, postgre_query_delist) |> DataFrame
        transform!(df_delist,
            names(df_delist, check_integer.(eachcol(df_delist))) .=>
                (x->convert.(Union{Missing, Int}, x));
            renamecols = false)
        rename!(df_delist, :delistingdt => :dlycaldt)
        df_dsf_v2 = leftjoin(df_dsf_v2, df_delist, on = [:permno, :dlycaldt])
        sort!(df_dsf_v2, [:permno, :dlycaldt])
    end

    return df_dsf_v2
end

# when there are no connections established
function import_DSF_v2(;
    date_range::Tuple{Date, Date} = (Date("1900-01-01"), Dates.today()),
    delisting::Bool = true,
    logging_level::Symbol = :debug,
    user::AbstractString = "", password::AbstractString = "")

    with_wrds_connection(user=user, password=password) do conn
        import_DSF_v2(conn; date_range=date_range, delisting=delisting,
                      logging_level=logging_level)
    end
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

    postgres_res = execute(wrds_conn, postgres_query, (table_schema, table_name))
    postgres_columns = DataFrame(columntable(postgres_res)).column_name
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

    postgres_res = execute(wrds_conn, postgres_query)
    return columntable(postgres_res)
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
