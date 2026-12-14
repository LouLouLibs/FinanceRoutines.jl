# --------------------------------------------------------------------------------------------------
# WRDS imports against an in-memory stand-in for the WRDS server (no network, no Duo)
#
# `MockWRDS` answers the package's queries from small DataFrames: schema lookups from `schema`,
# data queries from `tables` (keyed by the first `FROM schema.table` of the query, holding the rows
# the server would return after its joins and filters). It checks that every selected column
# exists, applies the date-range and permno-range parameters, emulates ORDER BY, and records each
# query so the tests can inspect the SQL. Columns are Union{Missing, T}, as LibPQ returns them.
# --------------------------------------------------------------------------------------------------

import Dates: Date, Month, today
import DataFrames: DataFrame, nrow, names, select, sort, subset

mutable struct MockWRDS <: FinanceRoutines.AbstractWRDSConnection
    tables::Dict{String, DataFrame}
    schema::Dict{String, Vector{String}}
    datecol::Dict{String, Symbol}
    queries::Vector{Tuple{String, Tuple}}
    closed::Bool
end
MockWRDS(tables, schema, datecol) = MockWRDS(tables, schema, datecol, Tuple{String, Tuple}[], false)
Base.close(c::MockWRDS) = (c.closed = true; nothing)

function FinanceRoutines._wrds_dataframe(c::MockWRDS, query::AbstractString, params = ())
    params = Tuple(params)
    push!(c.queries, (String(query), params))
    if occursin("information_schema.columns", query)
        return DataFrame(column_name = Union{Missing, String}[c.schema[join(params, ".")]...])
    end
    table = lowercase(match(r"FROM\s+(\w+\.\w+)"i, query).captures[1])
    df = c.tables[table]
    select_list = strip(match(r"SELECT\s+(.*?)\s+FROM"is, query).captures[1])
    distinct = startswith(uppercase(select_list), "DISTINCT ")
    distinct && (select_list = select_list[10:end])
    cols = select_list == "*" ? names(df) :
        [lowercase(replace(strip(x), r"^\w+\." => "")) for x in split(select_list, ",")]
    missing_cols = setdiff(cols, names(df))
    isempty(missing_cols) || error("query selects columns $table does not have: $missing_cols")
    out = df
    # The mock receives pre-joined MSF rows. Check positional bindings separately
    # and exercise the additional Compustat filters against the fixture.
    placeholders = [parse(Int, m.captures[1]) for m in eachmatch(r"\$(\d+)", query)]
    sort(unique(placeholders)) == collect(1:length(params)) || error("incorrect SQL bindings")
    if table == "comp.funda"
        for m in eachmatch(r"AND \((\w+) = \$(\d+) OR \1 IS NULL\)", query)
            col, idx = lowercase(m.captures[1]), parse(Int, m.captures[2])
            out = filter(col => x -> ismissing(x) || x == params[idx], out)
        end
    end
    if haskey(c.datecol, table) && length(params) >= 2 && params[1] isa Date
        d = c.datecol[table]
        out = out[coalesce.((out[!, d] .>= params[1]) .& (out[!, d] .<= params[2]), false), :]
    end
    if occursin("permno >= \$3", query)                    # permno range of a daily chunk
        out = out[(out.permno .>= params[3]) .& (out.permno .<= params[4]), :]
    end
    if occursin("ORDER BY", uppercase(query)) && haskey(c.datecol, table)
        out = sort(out, [:permno, c.datecol[table]])
    end
    out = select(out, cols)
    return distinct ? unique(out) : out
end


@testset verbose=true "WRDS imports against a mock server (no WRDS)" begin

    U(v) = Vector{Union{Missing, eltype(v)}}(v)     # LibPQ-style column
    Ustr(v...) = Union{Missing, String}[v...]
    UF(v...) = Union{Missing, Float64}[v...]
    UI(v...) = Union{Missing, Int32}[v...]
    sql_of(c, needle) = first(q for (q, _) in c.queries if occursin(needle, q))
    params_of(c, needle) = first(p for (q, p) in c.queries if occursin(needle, q))

    # Restore the connection opener even if a test fails.
    function with_mock_connector(f, mock)
        seen = Tuple{String, String}[]
        old = FinanceRoutines._WRDS_CONNECTOR[]
        FinanceRoutines._WRDS_CONNECTOR[] = (u, p) -> (push!(seen, (u, p)); mock)
        try
            f(seen)
        finally
            FinanceRoutines._WRDS_CONNECTOR[] = old
        end
    end

    dr = (Date("2000-01-01"), Date("2001-12-31"))


    # ------------------------------------------------------------------------------------------
    # legacy SIZ monthly file
    msf_result = DataFrame(       # crsp.msf joined with msenames and msedelist, as the server returns it
        permno = UI(10001, 10001, 10001, 10002, 10002),
        date   = Union{Missing, Date}[Date("2000-01-31"), Date("2000-02-29"), Date("2003-01-31"),
                                      Date("2000-01-31"), Date("2000-02-29")],
        ret    = UF(0.01, 0.10, 0.05, missing, 0.02),
        retx   = UF(0.01, 0.09, 0.05, missing, 0.02),
        shrout = UF(1000.0, 1000.0, 1000.0, 500.0, 500.0),
        prc    = UF(10.0, 11.0, 12.0, -5.0, 5.1),
        altprc = UF(10.0, 11.0, 12.0, 5.0, 5.1),
        cfacpr = UF(1.0, 1.0, 1.0, 1.0, 1.0),
        exchcd = UI(1, 1, 1, 3, 3),
        siccd  = UI(3890, 3990, 3990, 2834, 2834),
        hsiccd = UI(3990, 3990, 3990, 2834, 2834),
        naics  = Ustr(missing, missing, missing, missing, missing),   # all missing (v0.6.0 CI bug)
        shrcd  = UI(10, 10, 10, 11, 11),
        dlret  = UF(missing, -0.20, missing, missing, missing),
        dlpdt  = Union{Missing,Date}[missing, Date(2000,2,14), missing, missing, missing],
        dlamt  = UF(missing, 1.25, missing, missing, missing),
        dlstdt = Union{Missing,Date}[missing, Date(2000,2,15), missing, missing, Date(2000,2,22)],
        dlstcd = UI(missing, 231, missing, missing, 574))
    msf_schema = Dict(
        "crsp.msf"      => ["permno", "date", "ret", "retx", "shrout", "prc", "altprc", "cfacpr"],
        "crsp.msenames" => ["permno", "namedt", "nameendt", "shrcd", "exchcd", "hsiccd", "siccd", "naics"])
    mock_msf() = MockWRDS(Dict("crsp.msf" => msf_result), msf_schema, Dict("crsp.msf" => :date))

    @testset "import_MSF" begin
        c = mock_msf()
        df = @test_logs (:warn, r"NOSUCH") import_MSF(c; date_range = dr,
            variables = ["CFACPR", "shrcd", "nosuch"])
        @test names(df) == ["permno", "date", "datem", "ret", "retx", "shrout", "prc", "altprc",
            "exchcd", "hsiccd", "naics", "dlret", "dlstcd", "cfacpr", "shrcd"]
        @test nrow(df) == 4                                    # 2003 row outside date_range
        @test eltype(df.permno) == Int && eltype(df.exchcd) == Int
        @test eltype(df.naics) == Union{Missing, String}       # all-missing column keeps its type
        @test eltype(df.ret) == Union{Missing, Float64}
        @test df.datem[2] == FinanceRoutines.MonthlyDate(2000, 2)
        q = sql_of(c, "crsp.msf AS m")
        # variables are routed to the table that has them; filters and joins run in SQL (#40, #55)
        @test occursin("m.CFACPR", q) && occursin("n.SHRCD", q)
        @test occursin("n.shrcd IN (10, 11) AND n.exchcd IN (1, 2, 3)", q)
        @test occursin("LEFT JOIN crsp.msedelist", q) && occursin("ORDER BY m.permno, m.date", q)
        @test params_of(c, "crsp.msf AS m") == dr
        @test occursin("m.permno = n.permno AND m.date BETWEEN n.namedt AND n.nameendt", q)
        @test occursin("m.permno = d.permno", q)
        @test occursin("date_trunc('month', d.dlstdt) = date_trunc('month', m.date)", q)
        hist = import_MSF(c; date_range=dr, variables=["DLSTDT", "dlpdt", "DLAMT", "siccd"])
        @test hist.dlstdt[2] == Date(2000,2,15)
        @test hist.dlpdt[2] == Date(2000,2,14) && hist.dlamt[2] == 1.25
        @test occursin("n.SICCD, d.DLRET, d.DLSTCD, d.DLSTDT, d.DLPDT, d.DLAMT", last(c.queries)[1])
        build_MSF!(hist; trim_cols=true)
        @test hist.siccd[1] == 3890 && hist.hsiccd[1] == 3990
        duplicated = mock_msf()
        duplicated.tables["crsp.msf"] = vcat(msf_result, msf_result[1:1, :])
        @test_throws ArgumentError import_MSF(duplicated; date_range=dr)

        # defaults: no extra variables, nothing unknown to warn about
        df0 = @test_logs import_MSF(c; date_range = dr)
        @test !("cfacpr" in names(df0))
    end

    @testset "build_MSF with a connection" begin
        df = build_MSF(mock_msf(); date_range = dr, variables = ["shrcd"], trim_cols = true)
        @test issubset(["permno", "datem", "ret", "ret_adj", "mktcap", "l1m_mktcap"], names(df))
        @test !("dlret" in names(df))                          # trim_cols reached build_MSF!
        r = subset(df, :permno => ByRow(==(10001)))
        @test r.ret_adj[2] ≈ 1.10 * 0.80 - 1                  # compounded delisting return (#38)
        @test r.mktcap[1] ≈ 10_000.0 && r.l1m_mktcap[2] ≈ 10_000.0
        # keywords reach build_MSF!: no imputation, no trimming
        df2 = build_MSF(mock_msf(); date_range = dr, missing_delisting_return = nothing)
        @test "dlret" in names(df2)
        @test df.ret_adj[end] ≈ 1.02 * 0.70 - 1
        @test df2.ret_adj[end] ≈ 0.02
    end


    # ------------------------------------------------------------------------------------------
    # CIZ monthly file
    # Independent expectations for the predicates sent to PostgreSQL.
    common_predicates = ["SHARETYPE = 'NS'", "SECURITYTYPE = 'EQTY'", "SECURITYSUBTYPE = 'COM'",
        "USINCFLG = 'Y'", "ISSUERTYPE IN ('ACOR', 'CORP')", "PRIMARYEXCH IN ('N', 'A', 'Q')",
        "CONDITIONALTYPE = 'RW'", "TRADINGSTATUSFLG = 'A'"]
    ciz_filter_cols = ["sharetype", "securitytype", "securitysubtype", "usincflg", "issuertype",
        "primaryexch", "conditionaltype", "tradingstatusflg"]
    msf_v2 = DataFrame(
        permno     = UI(20002, 20001, 20001, 20001),
        mthcaldt   = Union{Missing, Date}[Date("2000-01-31"), Date("2000-01-31"), Date("2000-02-29"), Date("2000-03-31")],
        mthprc     = UF(20.0, 10.0, 9.0, 8.0),
        mthret     = UF(0.05, 0.01, -0.10, missing),
        mthcap     = UF(2000.0, 1000.0, 900.0, 800.0),
        shrout     = UF(100.0, 100.0, 100.0, 100.0),
        mthretx    = UF(0.05, 0.01, -0.10, missing),
        mthprevcap = UF(1900.0, 990.0, 1000.0, 900.0),
        mthdelflg  = Ustr("N", "N", "G", "M"),
        mthretflg  = Ustr("NS", "NS", "DE", "DE"),
        mthvol     = UF(1.0, 2.0, 3.0, 4.0),
        hdrcusip   = Ustr("B", "A", "A", "A"))
    stkdelists = DataFrame(
        permno = UI(20001, 20001), delistingdt = Union{Missing, Date}[Date("2000-02-15"), Date("2000-03-20")],
        delret = UF(-0.50, missing), delactiontype = Ustr("GDR", "GDR"), delreasontype = Ustr("BKPY", "BKPY"),
        delstatustype = Ustr("X", "X"), delretmisstype = Ustr(missing, "NA"))
    secinfo = DataFrame(
        permno = UI(20001, 20002, 20003), secinfostartdt = Union{Missing, Date}[Date("1990-01-01"), Date("1990-01-01"), Date("1990-01-01")],
        secinfoenddt = Union{Missing, Date}[Date("2099-12-31"), Date("2099-12-31"), Date("2099-12-31")],
        naics = Ustr("0", "325412", "511210"), siccd = UI(3990, 2834, 7372), issuernm = Ustr("ACME", "BETA", "GAMMA"))
    for (col, value) in zip(ciz_filter_cols, ["NS", "EQTY", "COM", "Y", "CORP", "N", "RW", "A"])
        secinfo[!, col] = Ustr(fill(value, 3)...)
        msf_v2[!, col] = Ustr(fill(value, 4)...)
    end
    ciz_schema = Dict(
        "crsp.msf_v2" => names(msf_v2) ∪ ["permco", "mthprevprc"],
        "crsp.stksecurityinfohist" => names(secinfo),
        "crsp.stkdlysecuritydata" => ["permno", "dlycaldt", "dlyret", "dlyprc", "dlyvol", "dlycap",
                                      "dlydelflg", "dlyretmissflg"])

    @testset "import_MSF_v2" begin
        c = MockWRDS(Dict("crsp.msf_v2" => msf_v2, "crsp.stkdelists" => stkdelists,
            "crsp.stksecurityinfohist" => secinfo), ciz_schema, Dict("crsp.msf_v2" => :mthcaldt))
        df = @test_logs (:warn, r"NOSUCH") import_MSF_v2(c; date_range = dr,
            variables = ["MTHVOL", "hdrcusip", "IssuerNm", "nosuch"])
        @test issorted(df, [:permno, :mthcaldt]) && nrow(df) == 4
        @test all(in(names(df)), ["datem", "delret", "delactiontype", "siccd", "naics",
            "mthvol", "hdrcusip", "issuernm"])                 # variables come back lowercase (#39)
        @test !any(in(names(df)), ["permco", "mthprevprc", "secinfostartdt"])   # not downloaded (#55)
        @test ismissing(df.naics[1])                          # NAICS "0" is missing
        @test df.delret[2] ≈ -0.50 && ismissing(df.delret[1])
        q = sql_of(c, "FROM crsp.msf_v2")
        @test occursin("SHARETYPE = 'NS'", q) && occursin("ORDER BY PERMNO, MTHCALDT", q)
        @test !occursin("PERMCO", q)
        @test occursin(join(common_predicates, " AND "), q)
        empty_msf = import_MSF_v2(c; date_range=(Date(2001,1,1), Date(2001,1,2)),
            variables=["MTHVOL", "hdrcusip", "IssuerNm"])
        @test isempty(empty_msf) && names(empty_msf) == names(df)
        overlap = MockWRDS(copy(c.tables), ciz_schema, c.datecol)
        overlap.tables["crsp.stksecurityinfohist"] = vcat(secinfo, secinfo[1:1, :])
        @test_throws ArgumentError import_MSF_v2(overlap; date_range=dr)
        # the stkdelists event on 2000-02 lands on the G month; build_MSF_v2! compounds it
        FinanceRoutines.build_MSF_v2!(df)
        g = subset(df, :mthdelflg => ByRow(isequal("G")))
        @test g.mthret_adj[1] ≈ 0.90 * 0.50 - 1 && g.mthret_adj_src[1] == :delret
        m = subset(df, :mthdelflg => ByRow(isequal("M")))
        @test m.mthret_adj[1] ≈ -0.30 && m.mthret_adj_src[1] == :imputed     # missing mthret (#51)

        # universe filter off, no delisting events
        c2 = MockWRDS(c.tables, ciz_schema, c.datecol)
        df2 = import_MSF_v2(c2; date_range = dr, delisting = false, common_stock_only = false)
        @test !occursin("SHARETYPE", sql_of(c2, "FROM crsp.msf_v2"))
        @test !("delret" in names(df2)) && "datem" in names(df2)
        @test !any(q -> occursin("stkdelists", q[1]), c2.queries)
    end


    # ------------------------------------------------------------------------------------------
    # CIZ daily file
    days = [Date("2002-02-01"), Date("2002-02-04"), Date("2002-02-05")]
    dsf_v2 = DataFrame(
        permno = UI(repeat([20003, 20001, 20002], inner = 3)...),
        dlycaldt = Union{Missing, Date}[repeat(days, 3)...],
        dlyret = UF((0.001:0.001:0.009)...), dlyprc = UF(fill(10.0, 9)...), dlyvol = UF(fill(100.0, 9)...),
        dlycap = UF(fill(1000.0, 9)...), dlydelflg = Ustr(fill("N", 9)...), dlyretmissflg = Ustr(fill(missing, 9)...))
    dsf_v2.dlydelflg[6] = "Y"
    delist_daily = DataFrame(permno = UI(20001), delistingdt = Union{Missing, Date}[Date("2002-02-05")],
        delret = UF(-0.25), delactiontype = Ustr("GDR"), delreasontype = Ustr("BKPY"),
        delstatustype = Ustr("X"), delretmisstype = Ustr(missing))
    mock_dsf() = MockWRDS(Dict("crsp.stkdlysecuritydata" => dsf_v2, "crsp.stkdelists" => delist_daily,
        "crsp.stksecurityinfohist" => secinfo), ciz_schema, Dict("crsp.stkdlysecuritydata" => :dlycaldt))
    dr_d = (Date("2002-02-01"), Date("2002-02-28"))

    @testset "import_DSF_v2" begin
        c = mock_dsf()
        df = import_DSF_v2(c; date_range = dr_d)
        @test nrow(df) == 9 && issorted(df, [:permno, :dlycaldt])
        @test eltype(df.permno) == Int && eltype(df.dlycaldt) == Date
        @test df.delret[3] ≈ -0.25 && count(!ismissing, df.delret) == 1   # event on its date
        q = sql_of(c, "FROM crsp.stkdlysecuritydata")
        @test occursin("EXISTS", q) && occursin("s.SHARETYPE = 'NS'", q)   # universe filter (#50)
        @test occursin("s.permno = d.permno", q)
        @test occursin("d.dlycaldt BETWEEN s.secinfostartdt AND s.secinfoenddt", q)
        @test occursin(join("s." .* common_predicates, " AND "), q)
        @test occursin("d.permno >= \$3 AND d.permno <= \$4", q)
        @test params_of(c, "FROM crsp.stkdlysecuritydata") == (dr_d..., 0, typemax(Int32))
        @test_logs (:info, r"Downloading daily") match_mode=:any import_DSF_v2(mock_dsf(); date_range=dr_d, logging_level=:info)
        @test_throws ArgumentError import_DSF_v2(mock_dsf(); logging_level=:bad)

        # many small chunks give the same table (#54)
        c2 = mock_dsf()
        df2 = import_DSF_v2(c2; date_range = dr_d, rows_per_chunk = 20)
        @test count(q -> occursin("FROM crsp.stkdlysecuritydata", q[1]), c2.queries) == 3
        @test isequal(df2, df)

        c3 = mock_dsf()
        df3 = import_DSF_v2(c3; date_range = dr_d, delisting = false, common_stock_only = false)
        @test !occursin("EXISTS", sql_of(c3, "FROM crsp.stkdlysecuritydata"))
        @test !("delret" in names(df3)) && nrow(df3) == 9
        @test_throws ArgumentError import_DSF_v2(c3; date_range = dr_d, rows_per_chunk = 0)
    end

    @testset "import_DSF (legacy)" begin
        dsf = DataFrame(permno = UI(1, 2), date = Union{Missing, Date}[Date("2002-02-01"), Date("2002-02-04")],
            ret = UF(0.01, missing), prc = UF(10.0, -5.0), shrout = UF(100.0, 200.0), vol = UF(5.0, missing))
        c = MockWRDS(Dict("crsp.dsf" => dsf), Dict{String, Vector{String}}(), Dict("crsp.dsf" => :date))
        df = import_DSF(c; date_range = dr_d)
        @test names(df) == ["permno", "date", "ret", "prc", "shrout", "vol"]
        @test eltype(df.permno) == Int && eltype(df.shrout) == Int
        @test eltype(df.vol) == Union{Missing, Int} && eltype(df.ret) == Union{Missing, Float64}
    end


    # ------------------------------------------------------------------------------------------
    # Compustat
    funda = DataFrame(
        gvkey = Ustr("001000", "002000"), datadate = Union{Missing, Date}[Date("2000-12-31"), Date("2001-12-31")],
        sich = UI(missing, 3990), fyr = UI(12, 12), fyear = UI(2000, 2001),
        curcd = Ustr("USD", missing), ppent = UF(5.0, 6.0))
    for col in ["at", "lt", "sale", "ebitda", "capx", "ni", "dv", "ceq", "ceql", "seq", "txditc",
                "txp", "txdb", "itcb", "dvt", "pstk", "pstkl", "pstkrv"]
        funda[!, col] = UF(10.5, 20.25)
    end
    mock_funda() = MockWRDS(Dict("comp.funda" => funda), Dict("comp.funda" => names(funda)),
        Dict("comp.funda" => :datadate))

    @testset "import_Funda" begin
        FinanceRoutines._funda_columns_cache[] = nothing
        try
            c = mock_funda()
            df = @test_logs (:warn, r"NOSUCH") import_Funda(c; date_range = dr, variables = ["ppent", "nosuch"])
            @test df.gvkey == [1000, 2000] && eltype(df.gvkey) == Int
            @test "ppent" in names(df) && "curcd" in names(df)
            @test eltype(df.at) == Union{Missing, Float64} && eltype(df.fyear) == Int
            q = sql_of(c, "FROM comp.funda")
            @test occursin("(CURCD = \$3 OR CURCD IS NULL)", q)          # filter in SQL (#55)
            @test params_of(c, "FROM comp.funda") == (dr[1], dr[2], "USD")
            # the schema is looked up once and cached
            import_Funda(c; date_range = dr)
            @test count(q -> occursin("information_schema", q[1]), c.queries) == 1

            c2 = mock_funda()
            df2 = import_Funda(c2; date_range = dr, filter_variables = nothing)
            @test !occursin("CURCD", sql_of(c2, "FROM comp.funda")) && !("curcd" in names(df2))
            @test count(q -> occursin("information_schema", q[1]), c2.queries) == 1
            invalid = mock_funda()
            @test_throws ArgumentError import_Funda(invalid; filter_variables=Dict(:curdc => "USD"))
            @test !any(q -> occursin("FROM comp.funda", q[1]), invalid.queries)

            # Exercise both filter bindings, including the NULL exception.
            c3 = mock_funda()
            df3 = import_Funda(c3; date_range=dr, filter_variables=Dict(:curcd => "CAD", :fyr => 12))
            @test df3.gvkey == [2000]
            q3 = sql_of(c3, "FROM comp.funda")
            @test occursin("\$3", q3) && occursin("\$4", q3) && !occursin("\$5", q3) && !occursin("NOPE =", q3)
            @test length(params_of(c3, "FROM comp.funda")) == 4

            # schema lookup failure falls back to the hardcoded column list
            FinanceRoutines._funda_columns_cache[] = nothing
            broken = MockWRDS(Dict("comp.funda" => funda), Dict{String, Vector{String}}(), Dict{String, Symbol}())
            @test (@test_logs (:warn, r"hardcoded") match_mode=:any FinanceRoutines._get_funda_columns(broken)) ==
                FinanceRoutines.compd_funda
        finally
            FinanceRoutines._funda_columns_cache[] = nothing
        end
    end

    @testset "import_ccm_link" begin
        lnk = DataFrame(gvkey = Ustr("001000", "002000", "003000", "004000"),
            linkprim = Ustr("P", "C", "P", "J"), liid = Ustr("01", "01", "02", "01"),
            linktype = Ustr("LC", "LU", "NR", "LC"), lpermno = UF(10001.0, 10002.0, 10003.0, 10004.0),
            lpermco = UF(1.0, 2.0, 3.0, 4.0),
            linkdt = Union{Missing, Date}[Date("1990-01-01"), Date("1995-01-01"), Date("1990-01-01"), Date("1990-01-01")],
            linkenddt = Union{Missing, Date}[Date("2000-12-31"), missing, missing, missing])
        c = MockWRDS(Dict("crsp.ccmxpf_lnkhist" => lnk), Dict{String, Vector{String}}(), Dict{String, Symbol}())
        df = FinanceRoutines.import_ccm_link(c)
        @test df.gvkey == [1000, 2000]                         # NR link type and J linkprim dropped
        @test df.permno == [10001, 10002] && eltype(df.permno) == Int
        @test df.linkenddt == [Date("2000-12-31"), today()]    # open-ended link runs to today
        @test eltype(df.linktype) == FinanceRoutines.String3
    end


    # ------------------------------------------------------------------------------------------
    # connection-free forms: credentials go to the connector, keywords to the import, and the
    # connection is closed afterwards
    @testset "connection-free wrappers forward keywords" begin
        cases = [
            (:import_MSF,    mock_msf,   (date_range = dr, variables = ["shrcd"])),
            (:build_MSF,     mock_msf,   (date_range = dr, trim_cols = true, missing_delisting_return = nothing)),
            (:import_MSF_v2, () -> MockWRDS(Dict("crsp.msf_v2" => msf_v2, "crsp.stkdelists" => stkdelists,
                    "crsp.stksecurityinfohist" => secinfo), ciz_schema, Dict("crsp.msf_v2" => :mthcaldt)),
                (date_range = dr, delisting = false, common_stock_only = false)),
            (:import_DSF_v2, mock_dsf,   (date_range = dr_d, rows_per_chunk = 20, delisting = false)),
            (:import_Funda,  mock_funda, (date_range = dr, filter_variables = nothing, variables = ["ppent"])),
        ]
        for (name, make_mock, kw) in cases
            f = getfield(FinanceRoutines, name)
            FinanceRoutines._funda_columns_cache[] = nothing
            expected = f(make_mock(); kw...)
            mock = make_mock()
            FinanceRoutines._funda_columns_cache[] = nothing
            got = with_mock_connector(mock) do seen
                r = f(; user = "alice", password = "s3cret", kw...)
                @test seen == [("alice", "s3cret")]
                r
            end
            @test isequal(got, expected)
            if name == :import_DSF_v2
                @test count(q -> occursin("FROM crsp.stkdlysecuritydata", q[1]), mock.queries) == 3
            elseif name == :import_MSF_v2
                @test !occursin("SHARETYPE", sql_of(mock, "FROM crsp.msf_v2"))
            elseif name == :build_MSF
                @test got.ret_adj[end] ≈ 0.02
            end
            @test mock.closed
        end
        FinanceRoutines._funda_columns_cache[] = nothing

        lnk_mock() = MockWRDS(Dict("crsp.ccmxpf_lnkhist" => DataFrame(gvkey = Ustr("001000"), linkprim = Ustr("P"),
            liid = Ustr("01"), linktype = Ustr("LC"), lpermno = UF(1.0), lpermco = UF(1.0),
            linkdt = Union{Missing, Date}[Date("1990-01-01")], linkenddt = Union{Missing, Date}[missing])),
            Dict{String, Vector{String}}(), Dict{String, Symbol}())
        mock = lnk_mock()
        @test with_mock_connector(_ -> FinanceRoutines.import_ccm_link(; user = "u", password = "p"), mock).gvkey == [1000]
        @test mock.closed

        dsf_mock = MockWRDS(Dict("crsp.dsf" => DataFrame(permno = UI(1), date = Union{Missing, Date}[Date("2002-02-01")],
            ret = UF(0.01), prc = UF(1.0), shrout = UF(1.0), vol = UF(1.0))), Dict{String, Vector{String}}(),
            Dict("crsp.dsf" => :date))
        dsf = @test_logs (:info, r"daily stock file") with_mock_connector(dsf_mock) do _
            import_DSF(; user="u", password="p", date_range=dr_d, logging_level=:info)
        end
        @test nrow(dsf) == 1
        @test dsf_mock.closed

        # an unknown keyword is an error, not silently dropped (the bug class of #41)
        @test_throws MethodError with_mock_connector(_ -> import_MSF(; user = "u", password = "p", nonsense = 1), mock_msf())
    end

    @testset "with_wrds_connection" begin
        mock = mock_msf()
        # the connection is closed even when the function throws
        @test_throws ErrorException with_mock_connector(mock) do _
            FinanceRoutines.with_wrds_connection(_ -> error("boom"); user = "u", password = "p")
        end
        @test mock.closed
        @test FinanceRoutines._WRDS_CONNECTOR[] === FinanceRoutines._open_wrds_connection   # restored
    end

end
