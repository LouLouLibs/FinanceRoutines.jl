# ------------------------------------------------------------------------------------------
# ImportComp.jl

# Collection of functions that import
#  compustat data into julia

# List of exported functions
# export import_Funda
# export build_Funda
# ------------------------------------------------------------------------------------------



# ------------------------------------------------------------------------------------------
"""
    import_Funda(wrds_conn; date_range, variables, filter_variables)
    import_Funda(; user="", password="", date_range, variables, filter_variables)

Import the funda file from CapitalIQ Compustat on WRDS Postgres server

The form without a connection opens one with [`with_wrds_connection`](@ref) (prompting for
credentials when `user` is empty), passes every other keyword through, and closes it afterwards.

# Arguments
- `wrds_conn::Connection`: An existing Postgres connection to WRDS; creates one if empty

# Keywords
- `date_range::Tuple{Date, Date}`: A tuple of dates to select data (limits the download size)
- `variables::Vector{String}`: A vector of String of additional variable to include in the download
- `filter_variables::Union{Nothing,AbstractDict}`: keep rows where each column equals the given
  value (or is missing); default `Dict(:CURCD => "USD")`. Pass `nothing` to disable extra filters. Unknown filter names are errors.
- `user::String`: username to log into the WRDS cli; default to ask user for authentication
- `password::String`: password to log into the WRDS cli

# Returns
- `df_funda::DataFrame`: DataFrame with compustat funda file
"""
function import_Funda(wrds_conn::WRDSConnection;
    date_range::Tuple{Date,Date}=(COMPUSTAT_START, Dates.today()),
    variables::Union{Nothing,Vector{String}}=nothing,
    filter_variables::Union{Nothing,AbstractDict}=Dict(:CURCD => "USD")  # if you want something fanciers ... export variable and do it later
)

    date_range = _validate_date_range(date_range; earliest=COMPUSTAT_START)

    var_funda = ["GVKEY", "DATADATE", "SICH", "FYR", "FYEAR",
        "AT", "LT", "SALE", "EBITDA", "CAPX", "NI", "DV", "CEQ", "CEQL", "SEQ",
        "TXDITC", "TXP", "TXDB", "ITCB", "DVT", "PSTK", "PSTKL", "PSTKRV"]
    !isnothing(variables) && append!(var_funda, uppercase.(variables))
    filters = isnothing(filter_variables) ? String[] : uppercase.(string.(keys(filter_variables)))

    # Validate variables against actual schema (falls back to hardcoded list)
    valid_cols = _get_funda_columns(wrds_conn)
    invalid = setdiff(filters, valid_cols)
    isempty(invalid) || throw(ArgumentError("Unknown comp.funda filter columns: $(join(invalid, ", "))"))
    append!(var_funda, filters)
    var_check = setdiff(var_funda, valid_cols)
    !isempty(var_check) && (@warn "Queried variables not in comp.funda: $(join(var_check, ", "))")
    filter!(in(valid_cols), var_funda)

    # filter_variables run on the server (issue #55): `COL = value OR COL IS NULL` (missing is
    # kept). Column names were validated against the schema above; values are query parameters.
    filter_sql = String[]
    filter_values = Any[]
    if !isnothing(filter_variables)
        for (key, value) in filter_variables
            col = uppercase(string(key))
            push!(filter_values, value)
            push!(filter_sql, "AND ($col = \$$(2 + length(filter_values)) OR $col IS NULL)")
        end
    end

    # set up the query for funda (dates parameterized to prevent SQL injection)
    postgre_query_funda = """
        SELECT $(join(unique(var_funda), ","))
            FROM comp.funda
            WHERE INDFMT = 'INDL' AND DATAFMT = 'STD' AND CONSOL = 'C' AND POPSRC = 'D'
                AND DATADATE >= \$1
                AND DATADATE <= \$2
                $(join(filter_sql, "\n                "))
    """
    df_funda = _wrds_dataframe(wrds_conn, postgre_query_funda,
        vcat(Any[date_range[1], date_range[2]], filter_values))

    # clean up the dataframe
    _convert_integer_columns!(df_funda)
    df_funda[!, :gvkey] .= parse.(Int, df_funda[!, :gvkey])

    return df_funda

end

function import_Funda(; user::AbstractString = "", password::AbstractString = "", kwargs...)
    with_wrds_connection(conn -> import_Funda(conn; kwargs...); user=user, password=password)
end
# ------------------------------------------------------------------------------------------




# ------------------------------------------------------------------------------------------
"""
    build_Funda!(df_funda::DataFrame; clean_cols=false, logging_level=:none)

Clean up the compustat funda file download from crsp (see `import_Funda`)

# Arguments
- `df_funda::DataFrame`: A standard dataframe with compustat data (minimum variables are in `import_Funda`)

# Keywords
- `clean_cols::Bool`: convert `Decimal` (and other non-`Float64` floating-point) columns to
  `Float64`. Imports since v0.6 already return `Float64`; this serves data downloaded with older
  versions. Default `false`.
- `logging_level::Symbol`: progress messages at `:none` (default), `:info` or `:debug`
  (`verbose=true` is deprecated: use `logging_level=:info`)

# Returns
- `df_funda::DataFrame`: DataFrame with compustat funda file "cleaned"
"""
function build_Funda!(df::DataFrame;
    clean_cols::Bool=false,
    logging_level::Symbol=:none,
    verbose::Union{Nothing,Bool}=nothing
)

    level = _build_logging_level(logging_level, verbose, :build_Funda!)
    _import_progress(level, "--- Creating clean funda panel")

    # define book equity value
    _import_progress(level, ". Creating book equity")
    transform!(df, 
        AsTable([:seq, :ceq, :pstk, :at, :lt, :txditc, :txdb, :itcb, :pstkrv, :pstkl]) =>
        ByRow(r -> begin
            be = coalesce(r.seq, r.ceq + r.pstk, r.at - r.lt) +
                 coalesce(r.txditc, r.txdb + r.itcb, 0) -
                 coalesce(r.pstkrv, r.pstkl, r.pstk, 0)
            # Compustat reports 3 decimals: rounding drops Float64 noise (a sum that is exactly
            # zero can come out as ±1e-11 and flip the sign test below); `+ 0.0` turns -0.0 into 0.0
            be isa Float64 && (be = round(be; digits=6) + 0.0)
            # negative book equity is set to missing here: assigning `missing` afterwards fails
            # when the column has no missing values (issue #37)
            isless(be, 0) ? missing : be
        end) =>
        :be)
    transform!(df, :datadate => ByRow(year) => :datey)
    sort!(df, [:gvkey, :datey, :datadate])
    unique!(df, [:gvkey, :datey], keep=:last) # last obs

    _import_progress(level, ". Cleaning superfluous columns INDFMT, etc.")
    select!(df, Not(intersect(names(df), ["indfmt", "datafmt", "consol", "popsrc", "curcd"])))

    if clean_cols
        _import_progress(level, ". Converting decimal type columns to Float64.")
        _float64_columns!(df)
    end

    return df
end

"""
    build_Funda(df_funda::DataFrame; clean_cols=false, logging_level=:none)

Like [`build_Funda!`](@ref), on a copy: `df_funda` is left unchanged.
"""
function build_Funda(df::DataFrame;
    clean_cols::Bool=false,
    logging_level::Symbol=:none,
    verbose::Union{Nothing,Bool}=nothing
)

    df_ret = copy(df)
    build_Funda!(df_ret, clean_cols=clean_cols, logging_level=logging_level, verbose=verbose)

    return df_ret
    
end

# ------------------------------------------------------------------------------------------


# ------------------------------------------------------------------------------------------
# Session cache for funda columns — reuse only for the same connection, falls back to hardcoded list
const _funda_columns_cache = Ref{Union{Nothing,Tuple{WeakRef,Vector{String}}}}(nothing)

"""
    _get_funda_columns(wrds_conn) -> Vector{String}

Get valid column names for comp.funda. Queries the schema at runtime and caches
for the current connection. Falls back to the hardcoded `compd_funda` list on error.
"""
function _get_funda_columns(wrds_conn)
    cached = _funda_columns_cache[]
    if !isnothing(cached) && cached[1].value === wrds_conn
        return cached[2]
    end
    try
        cols = _get_postgres_columns("comp", "funda"; wrds_conn=wrds_conn)
        _funda_columns_cache[] = (WeakRef(wrds_conn), cols)
        return cols
    catch e
        @warn "Could not query comp.funda schema, using hardcoded variable list" exception=(e, catch_backtrace())
        return compd_funda
    end
end
# ------------------------------------------------------------------------------------------


# ------------------------------------------------------------------------------------------
# Hardcoded fallback list of comp.funda columns (last verified: 2025-02)
const compd_funda = [
    "GVKEY", "DATADATE", "FYEAR", "INDFMT", "CONSOL", "POPSRC", "DATAFMT", "TIC", "CUSIP", "CONM", 
    "ACCTCHG", "ACCTSTD", "ACQMETH", "ADRR", "AJEX", "AJP", "BSPR", "COMPST", "CURCD", "CURNCD", 
    "CURRTR", "CURUSCN", "FINAL", "FYR", "ISMOD", "LTCM", "OGM", "PDDUR", "SCF", "SRC", "STALT", 
    "UDPL", "UPD", "APDEDATE", "FDATE", "PDATE", "ACCHG", "ACCO", "ACCRT", "ACDO", "ACO", "ACODO", 
    "ACOMINC", "ACOX", "ACOXAR", "ACQAO", "ACQCSHI", "ACQGDWL", "ACQIC",
    "ACQINTAN", "ACQINVT", "ACQLNTAL", "ACQNIINTC", "ACQPPE", "ACQSC", "ACT", "ADPAC", "AEDI", "AFUDCC", "AFUDCI", "ALDO", "AM", "AMC", "AMDC", "AMGW", "ANO",
    "AO", "AOCIDERGL", "AOCIOTHER", "AOCIPEN", "AOCISECGL", "AODO", "AOL2", "AOLOCH", "AOX", "AP", "APALCH", "APB", "APC", "APOFS", "AQA", "AQC", "AQD", "AQEPS",
    "AQI", "AQP", "AQPL1", "AQS", "ARB", "ARC", "ARCE", "ARCED", "ARCEEPS", "ARTFS", "AT", "AUL3", "AUTXR", "BALR", "BANLR", "BAST", "BASTR", "BATR", "BCEF", "BCLR",
    "BCLTBL", "BCNLR", "BCRBL", "BCT", "BCTBL", "BCTR", "BILLEXCE", "BKVLPS", "BLTBL", "CA", "CAPR1", "CAPR2", "CAPR3", "CAPS", "CAPSFT", "CAPX", "CAPXV", "CB", "CBI",
    "CDPAC", "CDVC", "CEIEXBILL", "CEQ", "CEQL", "CEQT", "CFBD", "CFERE", "CFO", "CFPDO", "CGA", "CGRI", "CGTI", "CGUI", "CH", "CHE", "CHECH", "CHS", "CI", "CIBEGNI",
    "CICURR", "CIDERGL", "CIMII", "CIOTHER", "CIPEN", "CISECGL", "CITOTAL", "CLD2", "CLD3", "CLD4", "CLD5", "CLFC", "CLFX", "CLG", "CLIS", "CLL", "CLLC", "CLO", "CLRLL",
    "CLT", "CMP", "CNLTBL", "COGS", "CPCBL", "CPDOI", "CPNLI", "CPPBL", "CPREI", "CRV", "CRVNLI", "CSHFD", "CSHI", "CSHO", "CSHPRI", "CSHR", "CSHRC", "CSHRP", "CSHRSO",
    "CSHRT", "CSHRW", "CSTK", "CSTKCV", "CSTKE", "DBI", "DC", "DCLO", "DCOM", "DCPSTK", "DCS", "DCVSR", "DCVSUB", "DCVT", "DD", "DD1", "DD2", "DD3", "DD4", "DD5", "DEPC",
    "DERAC", "DERALT", "DERHEDGL", "DERLC", "DERLLT", "DFPAC", "DFS", "DFXA", "DILADJ", "DILAVX", "DLC", "DLCCH", "DLTIS", "DLTO", "DLTP", "DLTR", "DLTSUB", "DLTT", "DM",
    "DN", "DO", "DONR", "DP", "DPACB", "DPACC", "DPACLI", "DPACLS", "DPACME", "DPACNR", "DPACO", "DPACRE", "DPACT", "DPC", "DPDC", "DPLTB", "DPRET", "DPSC", "DPSTB", "DPTB",
    "DPTC", "DPTIC", "DPVIEB", "DPVIO", "DPVIR", "DRC", "DRCI", "DRLT", "DS", "DT", "DTEA", "DTED", "DTEEPS", "DTEP", "DUDD", "DV", "DVC", "DVDNP", "DVINTF", "DVP", "DVPA",
    "DVPD", "DVPDP", "DVPIBB", "DVRPIV", "DVRRE", "DVSCO", "DVT", "DXD2", "DXD3", "DXD4", "DXD5", "EA", "EBIT", "EBITDA", "EIEA", "EMOL", "EMP", "EPSFI", "EPSFX", "EPSPI",
    "EPSPX", "ESOPCT", "ESOPDLT", "ESOPNR", "ESOPR", "ESOPT", "ESUB", "ESUBC", "EXCADJ", "EXRE", "FATB", "FATC", "FATD", "FATE", "FATL", "FATN", "FATO", "FATP", "FCA", "FDFR",
    "FEA", "FEL", "FFO", "FFS", "FIAO", "FINACO", "FINAO", "FINCF", "FINCH", "FINDLC", "FINDLT", "FINIVST", "FINLCO", "FINLTO", "FINNP", "FINRECC", "FINRECLT", "FINREV", "FINXINT",
    "FINXOPR", "FOPO", "FOPOX", "FOPT", "FSRCO", "FSRCT", "FUSEO", "FUSET", "GBBL", "GDWL", "GDWLAM", "GDWLIA", "GDWLID", "GDWLIEPS", "GDWLIP", "GEQRV", "GLA", "GLCEA", "GLCED",
    "GLCEEPS", "GLCEP", "GLD", "GLEPS", "GLIV", "GLP", "GOVGR", "GOVTOWN", "GP", "GPHBL", "GPLBL", "GPOBL", "GPRBL", "GPTBL", "GWO", "HEDGEGL", "IAEQ", "IAEQCI", "IAEQMI", "IAFICI",
    "IAFXI", "IAFXMI", "IALI", "IALOI", "IALTI", "IAMLI", "IAOI", "IAPLI", "IAREI", "IASCI", "IASMI", "IASSI", "IASTI", "IATCI", "IATI", "IATMI", "IAUI", "IB", "IBADJ", "IBBL",
    "IBC", "IBCOM", "IBKI", "IBMII", "ICAPT", "IDIIS", "IDILB", "IDILC", "IDIS", "IDIST", "IDIT", "IDITS", "IIRE", "INITB", "INTAN", "INTANO", "INTC", "INTPN", "INVCH", "INVFG",
    "INVO", "INVOFS", "INVREH", "INVREI", "INVRES", "INVRM", "INVT", "INVWIP", "IOBD", "IOI", "IORE", "IP", "IPABL", "IPC", "IPHBL", "IPLBL", "IPOBL", "IPTBL", "IPTI", "IPV",
    "IREI", "IRENT", "IRII", "IRLI", "IRNLI", "IRSI", "ISEQ", "ISEQC", "ISEQM", "ISFI", "ISFXC", "ISFXM", "ISGR", "ISGT", "ISGU", "ISLG", "ISLGC", "ISLGM", "ISLT", "ISNG",
    "ISNGC", "ISNGM", "ISOTC", "ISOTH", "ISOTM", "ISSC", "ISSM", "ISSU", "IST", "ISTC", "ISTM", "ISUT", "ITCB", "ITCC", "ITCI", "IVACO", "IVAEQ", "IVAO", "IVCH", "IVGOD",
    "IVI", "IVNCF", "IVPT", "IVST", "IVSTCH", "LCABG", "LCACL", "LCACR", "LCAG", "LCAL", "LCALT", "LCAM", "LCAO", "LCAST", "LCAT", "LCO", "LCOX", "LCOXAR", "LCOXDR", "LCT",
    "LCUACU", "LI", "LIF", "LIFR", "LIFRP", "LLOML", "LLOO", "LLOT", "LLRCI", "LLRCR", "LLWOCI", "LLWOCR", "LNO", "LO", "LOL2", "LOXDR", "LQPL1", "LRV", "LS", "LSE", "LST",
    "LT", "LUL3", "MIB", "MIBN", "MIBT", "MII", "MRC1", "MRC2", "MRC3", "MRC4", "MRC5", "MRCT", "MRCTA", "MSA", "MSVRV", "MTL", "NAT", "NCO", "NFSR", "NI", "NIADJ", "NIECI",
    "NIINT", "NIINTPFC", "NIINTPFP", "NIIT", "NIM", "NIO", "NIPFC", "NIPFP", "NIT", "NITS", "NOPI", "NOPIO", "NP", "NPANL", "NPAORE", "NPARL", "NPAT", "NRTXT", "NRTXTD",
    "NRTXTEPS", "OANCF", "OB", "OIADP", "OIBDP", "OPEPS", "OPILI", "OPINCAR", "OPINI", "OPIOI", "OPIRI", "OPITI", "OPREPSX", "OPTCA", "OPTDR", "OPTEX", "OPTEXD", "OPTFVGR",
    "OPTGR", "OPTLIFE", "OPTOSBY", "OPTOSEY", "OPTPRCBY", "OPTPRCCA", "OPTPRCEX", "OPTPRCEY", "OPTPRCGR", "OPTPRCWA", "OPTRFR", "OPTVOL", "PALR", "PANLR", "PATR", "PCL",
    "PCLR", "PCNLR", "PCTR", "PDVC", "PI", "PIDOM", "PIFO", "PLL", "PLTBL", "PNCA", "PNCAD", "PNCAEPS", "PNCIA", "PNCID", "PNCIEPS", "PNCIP", "PNCWIA", "PNCWID", "PNCWIEPS",
    "PNCWIP", "PNLBL", "PNLI", "PNRSHO", "POBL", "PPCBL", "PPEGT", "PPENB", "PPENC", "PPENLI", "PPENLS", "PPENME", "PPENNR", "PPENO", "PPENT", "PPEVBB", "PPEVEB", "PPEVO",
    "PPEVR", "PPPABL", "PPPHBL", "PPPOBL", "PPPTBL", "PRC", "PRCA", "PRCAD", "PRCAEPS", "PREBL", "PRI", "PRODV", "PRSHO", "PRSTKC", "PRSTKCC", "PRSTKPC", "PRVT", "PSTK",
    "PSTKC", "PSTKL", "PSTKN", "PSTKR", "PSTKRV", "PTBL", "PTRAN", "PVCL", "PVO", "PVON", "PVPL", "PVT", "PWOI", "RADP", "RAGR", "RARI", "RATI", "RCA", "RCD", "RCEPS",
    "RCL", "RCP", "RDIP", "RDIPA", "RDIPD", "RDIPEPS", "RDP", "RE", "REA", "REAJO", "RECCH", "RECCO", "RECD", "RECT", "RECTA", "RECTR", "RECUB", "RET", "REUNA", "REUNR",
    "REVT", "RIS", "RLL", "RLO", "RLP", "RLRI", "RLT", "RMUM", "RPAG", "RRA", "RRD", "RREPS", "RRP", "RSTCHE", "RSTCHELT", "RVBCI", "RVBPI", "RVBTI", "RVDO", "RVDT",
    "RVEQT", "RVLRV", "RVNO", "RVNT", "RVRI", "RVSI", "RVTI", "RVTXR", "RVUPI", "RVUTX", "SAA", "SAL", "SALE", "SALEPFC", "SALEPFP", "SBDC", "SC", "SCO", "SCSTKC",
    "SECU", "SEQ", "SEQO", "SETA", "SETD", "SETEPS", "SETP", "SIV", "SPCE", "SPCED", "SPCEEPS", "SPI", "SPID", "SPIEPS", "SPIOA", "SPIOP", "SPPE", "SPPIV", "SPSTKC",
    "SRET", "SRT", "SSNP", "SSTK", "STBO", "STIO", "STKCO", "STKCPA", "TDC", "TDSCD", "TDSCE", "TDSG", "TDSLG", "TDSMM", "TDSNG", "TDSO", "TDSS", "TDST", "TEQ", "TF",
    "TFVA", "TFVCE", "TFVL", "TIE", "TII", "TLCF", "TRANSA", "TSA", "TSAFC", "TSO", "TSTK", "TSTKC", "TSTKME", "TSTKN", "TSTKP", "TXACH", "TXBCO", "TXBCOF", "TXC",
    "TXDB", "TXDBA", "TXDBCA", "TXDBCL", "TXDC", "TXDFED", "TXDFO", "TXDI", "TXDITC", "TXDS", "TXEQA", "TXEQII", "TXFED", "TXFO", "TXNDB", "TXNDBA", "TXNDBL", "TXNDBR",
    "TXO", "TXP", "TXPD", "TXR", "TXS", "TXT", "TXTUBADJUST", "TXTUBBEGIN", "TXTUBEND", "TXTUBMAX", "TXTUBMIN", "TXTUBPOSDEC", "TXTUBPOSINC", "TXTUBPOSPDEC", "TXTUBPOSPINC",
    "TXTUBSETTLE", "TXTUBSOFLIMIT", "TXTUBTXTR", "TXTUBXINTBS", "TXTUBXINTIS", "TXVA", "TXW", "UAOLOCH", "UAOX", "UAPT", "UCAPS", "UCCONS", "UCEQ", "UCUSTAD", "UDCOPRES",
    "UDD", "UDFCC", "UDMB", "UDOLT", "UDPCO", "UDPFA", "UDVP", "UFRETSD", "UGI", "UI", "UINVT", "ULCM", "ULCO", "UNIAMI", "UNL", "UNNP", "UNNPL", "UNOPINC", "UNWCC",
    "UOIS", "UOPI", "UOPRES", "UPDVP", "UPMCSTK", "UPMPF", "UPMPFS", "UPMSUBP", "UPSTK", "UPSTKC", "UPSTKSF", "URECT", "URECTR", "UREVUB", "USPI", "USTDNC", "USUBDVP",
    "USUBPSTK", "UTFDOC", "UTFOSC", "UTME", "UTXFED", "UWKCAPC", "UXINST", "UXINTD", "VPAC", "VPO", "WCAP", "WCAPC", "WCAPCH", "WDA", "WDD", "WDEPS", "WDP", "XACC",
    "XAD", "XAGO", "XAGT", "XCOM", "XCOMI", "XDEPL", "XDP", "XDVRE", "XEQO", "XI", "XIDO", "XIDOC", "XINDB", "XINDC", "XINS", "XINST", "XINT", "XINTD", "XINTOPT",
    "XIVI", "XIVRE", "XLR", "XNBI", "XNF", "XNINS", "XNITB", "XOBD", "XOI", "XOPR", "XOPRAR", "XOPTD", "XOPTEPS", "XORE", "XPP", "XPR", "XRD", "XRDP", "XRENT", "XS",
    "XSGA", "XSTF", "XSTFO", "XSTFWS", "XT", "XUW", "XUWLI", "XUWNLI", "XUWOI", "XUWREI", "XUWTI", "IID", "EXCHG", "CIK", "COSTAT", "FIC", "NAICSH", "SICH", "CSHTR_C",
    "DVPSP_C", "DVPSX_C", "PRCC_C", "PRCH_C", "PRCL_C", "ADJEX_C", "CSHTR_F", "DVPSP_F", "DVPSX_F", "MKVALT", "PRCC_F", "PRCH_F", "PRCL_F", "ADJEX_F", "RANK", "AU",
    "AUOP", "AUOPIC", "CEOSO", "CFOSO"]
