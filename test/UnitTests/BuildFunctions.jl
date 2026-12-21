# --------------------------------------------------------------------------------------------------
# build_MSF! / build_Funda! on synthetic data (no WRDS)
#
# Reach MonthlyDate through FinanceRoutines, since it is a package dep and not a test-target dep.
# --------------------------------------------------------------------------------------------------

import Dates: Date

import Decimals
const _BDec = Decimals.Decimal   # a test-only dependency: what LibPQ returns for NUMERIC
const _MD   = FinanceRoutines.MonthlyDate

@testset verbose=true "build_MSF! / build_Funda! (no WRDS)" begin

    # two firms; permno 2 skips 2020-03, permno 1 has a zero price in 2020-04
    function synthetic_msf()
        dates = [Date(2020, 1, 31), Date(2020, 2, 29), Date(2020, 3, 31), Date(2020, 4, 30)]
        DataFrame(
            permno = [1, 1, 1, 1, 2, 2, 2],
            date   = vcat(dates, dates[[1, 2, 4]]),
            datem  = _MD.(vcat(dates, dates[[1, 2, 4]])),
            shrout = [100.0, 100.0, 110.0, 110.0, 50.0, 50.0, 50.0],
            prc    = [10.0, -11.0, 12.0, 0.0, 20.0, 21.0, 22.0],   # negative = bid/ask midpoint
            ret    = [0.01, 0.10, 0.09, 0.0, 0.02, 0.05, 0.04],
            retx   = [0.01, 0.10, 0.09, 0.0, 0.02, 0.05, 0.04],
            dlstcd = Union{Missing, Int}[missing, missing, missing, missing, missing, missing, 100],
            dlret  = Union{Missing, Float64}[missing, missing, missing, missing, missing, missing, missing],
            naics  = fill("334", 7),
            hsiccd = fill(3571, 7))
    end

    @testset "build_MSF! with no missing prices (no crash)" begin
        # issue #37: no missing prc used to make `.= missing` throw on a Float64 mktcap column
        df = build_MSF!(synthetic_msf())
        sort!(df, [:permno, :datem])
        @test isequal(df.mktcap, [1000.0, 1100.0, 1320.0, missing, 1000.0, 1050.0, 1100.0])
        # lag follows calendar months: permno 2 has no 2020-03 row, so 2020-04 has no lag
        @test isequal(df.l1m_mktcap, [missing, 1000.0, 1100.0, 1320.0, missing, 1000.0, missing])
        # no delisting (or dlstcd 100 with no dlret) keeps ret
        @test df.ret_adj == df.ret
    end

    @testset "build_MSF! trim_cols keeps ret_adj and datem" begin
        df = build_MSF!(synthetic_msf(); trim_cols=true)
        @test "ret_adj" in names(df)
        @test "datem" in names(df)
        @test issubset(["permno", "date", "ret", "mktcap", "l1m_mktcap"], names(df))
        @test !("shrout" in names(df))
    end

    @testset "build_MSF! clean_cols converts Decimal to Float64" begin
        df = synthetic_msf()
        df.shrout = _BDec.(df.shrout)
        df.prc = _BDec.(df.prc)
        build_MSF!(df; clean_cols=true)
        @test eltype(df.shrout) == Float64
        @test eltype(df.mktcap) == Union{Missing, Float64}
    end

    @testset "build_MSF! errors on missing required columns" begin
        @test_throws ArgumentError build_MSF!(select(synthetic_msf(), Not(:dlret)))
    end

    # --------------------------------------------------------------------------------------------
    function synthetic_funda()
        DataFrame(
            gvkey    = [1, 1, 1, 2],
            datadate = [Date(2019, 12, 31), Date(2020, 6, 30), Date(2020, 12, 31), Date(2020, 12, 31)],
            seq      = [100.0, 110.0, 120.0, 10.0],
            ceq      = [90.0, 100.0, 110.0, 8.0],
            pstk     = [5.0, 5.0, 5.0, 0.0],
            at       = [300.0, 310.0, 320.0, 50.0],
            lt       = [200.0, 200.0, 200.0, 45.0],
            txditc   = [3.0, 3.0, 3.0, 0.0],
            txdb     = [2.0, 2.0, 2.0, 0.0],
            itcb     = [1.0, 1.0, 1.0, 0.0],
            pstkrv   = [4.0, 4.0, 4.0, 20.0],
            pstkl    = [4.5, 4.5, 4.5, 20.0],
            indfmt   = fill("INDL", 4),
            curcd    = fill("USD", 4))
    end

    @testset "build_Funda! with no missing inputs (no crash)" begin
        # issue #37: same `.= missing` crash on a book-equity column with no missing values
        df = build_Funda!(synthetic_funda())
        sort!(df, [:gvkey, :datey])
        # one row per gvkey-year, keeping the last datadate of the year
        @test df.gvkey == [1, 1, 2]
        @test df.datadate == [Date(2019, 12, 31), Date(2020, 12, 31), Date(2020, 12, 31)]
        # be = seq + txditc - pstkrv; negative book equity (gvkey 2: 10 + 0 - 20) becomes missing
        @test isequal(df.be, [99.0, 119.0, missing])
        @test df.datey == [2019, 2020, 2020]
        @test !("indfmt" in names(df)) && !("curcd" in names(df))
    end

    @testset "build_Funda! book equity ignores Float64 rounding noise" begin
        # with Float64 inputs (issue #52) a book equity that is exactly zero in decimal can come
        # out as ±1e-16; it must stay 0.0 rather than flip to missing
        df = synthetic_funda()[1:2, :]
        df.datadate = [Date(2019, 12, 31), Date(2020, 12, 31)]
        df.seq = [1.1, 0.3]; df.txditc = [2.2, 0.0]; df.pstkrv = [3.3, 0.1 + 0.2]
        @test 1.1 + 2.2 - 3.3 != 0 && 0.3 - (0.1 + 0.2) < 0     # the noise this guards against
        df = build_Funda!(df)
        @test isequal(df.be, [0.0, 0.0])
        @test !any(x -> x === -0.0, df.be)
    end


    @testset "logging_level (verbose is a deprecated alias)" begin
        ciz = DataFrame(mthret = [0.1], mthdelflg = ["N"])
        @test_logs build_MSF_v2!(copy(ciz))                       # quiet by default
        @test_logs (:info, r"Delisting treatment") match_mode=:any build_MSF_v2!(copy(ciz); logging_level = :info)
        @test_deprecated build_MSF_v2!(copy(ciz); verbose = true)
        @test_throws ArgumentError build_MSF_v2!(copy(ciz); logging_level = :loud)
        @test_logs build_MSF!(synthetic_msf())
        @test_throws ArgumentError build_MSF!(synthetic_msf(); logging_level = :loud)
    end

    @testset "clean_cols: Decimal and other floats become Float64" begin
        df = DataFrame(a = _BDec.([1.5, 2.0]), b = Union{Missing, _BDec}[_BDec(3.25), missing],
            c = Float32[1.0, 2.0], d = [1.0, 2.0], e = ["x", "y"], f = [1, 2])
        FinanceRoutines._float64_columns!(df)
        @test eltype(df.a) == Float64 && df.a == [1.5, 2.0]
        @test eltype(df.b) == Union{Missing, Float64} && isequal(df.b, [3.25, missing])
        @test eltype(df.c) == Float64
        @test eltype(df.d) == Float64 && eltype(df.e) == String && eltype(df.f) == Int
    end

    @testset "build_MSF! / build_MSF_v2! / build_Funda! save and clean_cols" begin
        mktempdir() do dir
            df = build_MSF!(synthetic_msf(); save = dir)
            @test isfile(joinpath(dir, "msf.csv.gz"))
            @test_throws ArgumentError build_MSF!(synthetic_msf(); save = joinpath(dir, "nope"))

            ciz = DataFrame(mthret = Union{Missing, _BDec}[_BDec(0.1), missing],
                mthdelflg = Union{Missing, String}["N", "M"])
            out = @test_logs (:info, r"Delisting treatment") (:info, r"No delisting event columns") (:info, r"Converting") match_mode=:any build_MSF_v2!(copy(ciz);
                logging_level = :info, clean_cols = true, save = dir)
            @test isfile(joinpath(dir, "msf_v2.csv.gz"))
            @test eltype(out.mthret) == Union{Missing, Float64}
            @test out.mthret_adj_src == [:crsp, :unavailable]      # no event columns: no imputation
            @test_throws ArgumentError build_MSF_v2!(copy(ciz); save = joinpath(dir, "nope"))
            # the non-mutating version leaves its input alone
            ciz2 = copy(ciz)
            res = FinanceRoutines.build_MSF_v2(ciz2; missing_delisting_return = nothing)
            @test "mthret_adj" in names(res) && !("mthret_adj" in names(ciz2))
        end
        fd = synthetic_funda()
        fd.at = _BDec.(fd.at)                                   # plain Decimal column (no missing)
        fd.seq = Vector{Union{Missing, _BDec}}(_BDec.(fd.seq))
        out = build_Funda!(fd; clean_cols = true, logging_level = :info)
        @test eltype(out.at) == Float64 && eltype(out.seq) == Union{Missing, Float64}
        @test isequal(FinanceRoutines.build_Funda(synthetic_funda()).be, build_Funda!(synthetic_funda()).be)
    end

end

@testset "Market cap widens integer inputs before arithmetic" begin
    df = DataFrame(permno=1, datem=[_MD(2023,1), _MD(2023,2)], shrout=Int32[5_000_000, 1],
        prc=Int32[-500, typemin(Int32)], ret=[0.0, 0.02], dlstcd=missing, dlret=missing)
    build_MSF!(df)
    @test df.mktcap == [2_500_000_000, 2_147_483_648]
    @test df.l1m_mktcap[2] == 2_500_000_000
    vw = calculate_portfolio_returns(df, :ret, :datem; weight_col=:l1m_mktcap)
    @test vw.port_ret[2] ≈ 0.02
end
