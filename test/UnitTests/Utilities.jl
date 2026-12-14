# --------------------------------------------------------------------------------------------------
# Utilities that don't need a WRDS connection
# --------------------------------------------------------------------------------------------------

import Dates: Date, Month, today

@testset verbose=true "Utilities (no WRDS)" begin

    @testset "WRDS connection string survives special characters (issue #42)" begin
        # parse the connection string with libpq itself (no network) and read the values back
        parsed(conninfo) = Dict(o.keyword => o.val for o in FinanceRoutines.LibPQ.conninfo(conninfo))
        for (user, password) in [("alice", "plain"), ("alice", "it's"), ("alice", "back\\slash"),
                                 ("alice", "a'b\\c'\\"), ("alice", "with space = x"), ("o'neil", "pw")]
            opts = parsed(FinanceRoutines._wrds_conninfo(user, password))
            @test opts["user"] == user
            @test opts["password"] == password
            @test opts["host"] == "wrds-pgdata.wharton.upenn.edu"
            @test opts["port"] == "9737"
            @test opts["dbname"] == "wrds"
            @test opts["sslmode"] == "require"
        end
    end


    @testset "CIZ daily download chunks (issue #54)" begin
        _ranges = FinanceRoutines._permno_ranges
        dr_year = (Date("2000-01-01"), Date("2000-12-31"))     # 366 days: ~253 trading days
        permnos = [10001, 10002, 10500, 11000, 12000, 15000, 90000]
        r = _ranges(permnos, dr_year, 600)                      # 2 permnos per chunk
        @test r == [(0, 10499), (10500, 11999), (12000, 89999), (90000, typemax(Int32))]
        # contiguous and covering: every permno lands in exactly one range
        @test all(r[i][2] + 1 == r[i+1][1] for i in 1:length(r)-1)
        @test all(p -> count(x -> x[1] <= p <= x[2], r) == 1, vcat(permnos, [1, 10499, 99999]))
        # a short range fits in one chunk; no permnos still yields one covering range
        @test _ranges(permnos, (Date("2000-01-03"), Date("2000-01-05")), 5_000_000) ==
            [(0, typemax(Int32))]
        @test _ranges(Int[], dr_year, 1000) == [(0, typemax(Int32))]
        @test length(_ranges(permnos, dr_year, 1)) == length(permnos)
    end

    @testset "CIZ common stock filter (issue #50)" begin
        f = FinanceRoutines._ciz_common_stock_filter
        @test occursin("SHARETYPE = 'NS' AND SECURITYTYPE = 'EQTY'", f())
        @test occursin("s.PRIMARYEXCH IN ('N', 'A', 'Q') AND s.CONDITIONALTYPE = 'RW'", f("s."))
        @test count("s.", f("s.")) == length(FinanceRoutines.CIZ_COMMON_STOCK_FILTER)
    end

    @testset "NUMERIC columns read as Float64 (issue #52)" begin
        @test FinanceRoutines.WRDS_TYPE_MAP[:numeric] == Float64
        df = DataFrame(a = [1.0, 2.0, missing], b = [1.5, 2.0, 3.0], c = ["x", "y", "z"])
        FinanceRoutines._convert_integer_columns!(df)
        @test eltype(df.a) == Union{Missing, Int}
        @test eltype(df.b) == Float64
        @test eltype(df.c) == String
        # entirely missing columns keep their type (CI failure on v0.6.0: msenames.naics is all
        # missing in 2000-2001 and came back typed `Missing`)
        df = DataFrame(s = Union{Missing, String}[missing, missing], f = Union{Missing, Float64}[missing, missing],
            i = Union{Missing, Float64}[1.0, missing])
        FinanceRoutines._convert_integer_columns!(df)
        @test eltype(df.s) == Union{Missing, String}
        @test eltype(df.f) == Union{Missing, Float64}
        @test eltype(df.i) == Union{Missing, Int}
    end


    @testset "date range validation" begin
        v = FinanceRoutines._validate_date_range
        d1, d2 = Date("2000-01-01"), Date("2001-01-01")
        @test (@test_logs v((d1, d2))) == (d1, d2)
        @test (@test_logs (:warn, r"swapping") v((d2, d1))) == (d1, d2)
        @test_logs (:warn, r"before earliest") v((Date("1900-01-01"), d2))
        @test_logs (:warn, r"in the future") v((d1, today() + Month(12)))
        @test_logs v((Date("1950-01-01"), d2); earliest = FinanceRoutines.COMPUSTAT_START)
    end

    @testset "connection opener" begin
        @test FinanceRoutines._WRDS_CONNECTOR[] === FinanceRoutines._open_wrds_connection
        @test FinanceRoutines.WRDSConnection == Union{FinanceRoutines.LibPQ.Connection,
                                                      FinanceRoutines.AbstractWRDSConnection}
    end

end

@testset "Offline factor parsing" begin
    daily = FinanceRoutines._parse_ff_daily(IOBuffer("20200103, -99.99, -999, -999.00, 0.02\n");
        col_names=[:date, :mktrf, :smb, :hml, :rf])
    @test all(ismissing, [daily.mktrf[1], daily.smb[1], daily.hml[1]])
    @test daily.rf == [0.02]
    files = "192701, -99.99\nAnnual Factors\n  1927, -999\n"
    @test ismissing(FinanceRoutines._parse_ff_monthly(IOBuffer(files); col_names=[:datem, :mom]).mom[1])
    @test ismissing(FinanceRoutines._parse_ff_annual(IOBuffer(files); col_names=[:datey, :mom]).mom[1])
end

# Exercise the LibPQ adapter without a server or a real LibPQ.Connection.
mutable struct OfflineResult
    closed::Bool
    fail::Bool
end
Base.close(r::OfflineResult) = (r.closed = true)
FinanceRoutines.columntable(r::OfflineResult) = r.fail ? error("parse failed") : (ret=[0.1],)
struct OfflineQuery <: FinanceRoutines.AbstractWRDSConnection
    result::OfflineResult
end
function FinanceRoutines.execute(c::OfflineQuery, query, args...; type_map)
    @test type_map[:numeric] === Float64
    @test args == () || args == ((1,),)
    return c.result
end
@testset "Query cleanup and NUMERIC type map" begin
    c = OfflineQuery(OfflineResult(false, false))
    @test FinanceRoutines._wrds_dataframe(c, "SELECT ret").ret == [0.1]
    @test c.result.closed
    c = OfflineQuery(OfflineResult(false, true))
    @test_throws ErrorException FinanceRoutines._wrds_dataframe(c, "SELECT ret WHERE id = \$1", (1,))
    @test c.result.closed
end
