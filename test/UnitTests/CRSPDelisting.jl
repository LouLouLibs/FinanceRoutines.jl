# --------------------------------------------------------------------------------------------------
# CIZ delisting-return adjustment
#
# These tests are pure: the adjustment is a function of scalars, so no WRDS connection is needed
# and they run in CI. Reach the Decimal / inline-string types through FinanceRoutines rather than
# importing them directly, since they are package deps and not test-target deps.
# --------------------------------------------------------------------------------------------------

import DataFrames: DataFrame, Not

const _adj    = FinanceRoutines._adjust_delisting_return
import Decimals
const _Dec    = Decimals.Decimal
const _Str3   = FinanceRoutines.String3
const _Str7   = FinanceRoutines.String7

@testset "CIZ delisting return adjustment" begin

    @testset "pass-through: CRSP already correct" begin
        # no delisting at all
        @test _adj(0.05, missing, missing, missing, missing) == (0.05, :crsp)
        @test _adj(0.05, "N", missing, missing, missing)     == (0.05, :crsp)
        # delisting return already included by CRSP
        @test _adj(-0.10, "A", -0.04, "MER", "UNAV") == (-0.10, :crsp)
        @test _adj(-0.27, "P", -0.13, "GDR", "BKPY") == (-0.27, :crsp)
    end

    @testset "V: partial, already embedded" begin
        # delret is already inside mthret; compounding would double-count
        @test _adj(-0.000777, "V", -0.068685, "MER", "UNAV") == (-0.000777, :partial)
    end

    @testset "G: compound the known delisting return" begin
        # permno 67299, 1991-01: +50% reported, true delisting return -100%
        v, s = _adj(0.5, "G", -1.0, "GDR", "BKPY")
        @test s == :delret
        @test v ≈ -1.0
        # permno 87232, 2001-01: +100% reported, delisting return -0.684427
        v, s = _adj(1.0, "G", -0.684427, "GDR", "LP")
        @test s == :delret
        @test v ≈ -0.368854 atol=1e-6
        # G with no delret available cannot be adjusted
        @test _adj(0.02, "G", missing, "GDR", "BKPY") == (0.02, :unavailable)
    end

    @testset "M: impute for performance-related delistings" begin
        # all 11 SIZ-equivalent performance pairs impute
        for reason in ("UNAV","MVOT","SHLD","LP","INSC","INSF",
                       "CORQ","DERE","BKPY","DELQ","FING")
            v, s = _adj(0.0, "M", missing, "GDR", reason)
            @test s == :imputed
            @test v ≈ -0.30
        end
        # compounding, not substitution
        v, s = _adj(0.10, "M", missing, "GDR", "BKPY")
        @test s == :imputed
        @test v ≈ (1.10 * 0.70) - 1   # -0.23
    end

    @testset "M: pair matching, not reason alone" begin
        # UNAV is performance-related ONLY paired with GDR
        @test _adj(0.03, "M", missing, "MER", "UNAV") == (0.03, :unavailable)  # merger
        @test _adj(0.03, "M", missing, "GLI", "UNAV") == (0.03, :unavailable)  # liquidation
        @test _adj(0.03, "M", missing, "GEX", "UNAV") == (0.03, :unavailable)  # exchange move
        @test _adj(0.03, "M", missing, "GDR", "UNAV")[2] == :imputed           # dlstcd 500
        # dlstcd 550 and 582 sit outside the SIZ performance range
        @test _adj(0.03, "M", missing, "GDR", "MTMK")  == (0.03, :unavailable)
        @test _adj(0.03, "M", missing, "GDR", "EQRQ")  == (0.03, :unavailable)
        @test _adj(0.03, "M", missing, "GDR", "MVPAC") == (0.03, :unavailable)
    end

    @testset "missing_delisting_return keyword" begin
        # disable imputation entirely
        @test _adj(0.10, "M", missing, "GDR", "BKPY";
                   missing_delisting_return = nothing) == (0.10, :unavailable)
        # alternative value from the literature
        v, s = _adj(0.0, "M", missing, "GDR", "BKPY"; missing_delisting_return = -0.55)
        @test s == :imputed
        @test v ≈ -0.55
    end

    @testset "missing mthret" begin
        # issue #51: a delisting return applied to a month with no trading return is the
        # month's return (it used to give `missing` labelled :delret / :imputed)
        @test _adj(missing, "G", -0.5, "GDR", "BKPY") == (-0.5, :delret)
        v, s = _adj(missing, "M", missing, "GDR", "BKPY")
        @test s == :imputed
        @test v ≈ -0.30
        # nothing to apply: stays missing
        @test isequal(_adj(missing, "G", missing, "GDR", "BKPY"), (missing, :unavailable))
        @test isequal(_adj(missing, "M", missing, "MER", "UNAV"), (missing, :unavailable))
        @test ismissing(_adj(missing, "N", missing, missing, missing)[1])
    end

    @testset "Decimal inputs (as returned by LibPQ)" begin
        # Decimal(sign, coefficient, exponent); sign 1 is negative
        v, s = _adj(_Dec(0,25,-2), "G", _Dec(1,50,-2), "GDR", "BKPY")   # 0.25, -0.50
        @test s == :delret
        @test Float64(v) ≈ -0.375
        v, s = _adj(_Dec(0,10,-2), "M", missing, "GDR", "BKPY")         # 0.10
        @test s == :imputed
        @test Float64(v) ≈ -0.23
    end

    @testset "inline string types compare correctly" begin
        @test _adj(0.5, _Str3("G"), -1.0, _Str3("GDR"), _Str7("BKPY")) == (-1.0, :delret)
        @test _adj(0.03, _Str3("M"), missing, _Str3("MER"), _Str7("UNAV")) == (0.03, :unavailable)
    end

    @testset "build_MSF_v2!" begin

        df = DataFrame(
            permno        = [1, 2, 3, 4, 5, 6],
            mthret        = [0.05, 1.0, 0.10, -0.000777, 0.03, 0.02],
            mthdelflg     = ["N", "G", "M", "V", "M", "A"],
            delret        = [missing, -0.684427, missing, -0.068685, missing, -0.01],
            delactiontype = [missing, "GDR", "GDR", "MER", "MER", "MER"],
            delreasontype = [missing, "LP", "BKPY", "UNAV", "UNAV", "UNAV"],
        )

        build_MSF_v2!(df)

        @test "mthret_adj"     in names(df)
        @test "mthret_adj_src" in names(df)

        # mthret itself must be untouched
        @test df.mthret == [0.05, 1.0, 0.10, -0.000777, 0.03, 0.02]

        @test df.mthret_adj_src == [:crsp, :delret, :imputed, :partial, :unavailable, :crsp]
        @test df.mthret_adj[1] ≈ 0.05
        @test df.mthret_adj[2] ≈ -0.368854 atol=1e-6
        @test df.mthret_adj[3] ≈ -0.23
        @test df.mthret_adj[4] ≈ -0.000777
        @test df.mthret_adj[5] ≈ 0.03
        @test df.mthret_adj[6] ≈ 0.02

        # provenance is never missing and only takes documented values
        @test !any(ismissing, df.mthret_adj_src)
        @test isempty(setdiff(unique(df.mthret_adj_src),
                              [:crsp, :delret, :imputed, :partial, :unavailable]))

        # the documented SIZ-matching recipe works
        df2 = build_MSF_v2(df[:, Not([:mthret_adj, :mthret_adj_src])])
        df2.mthret_adj[df2.mthret_adj_src .== :unavailable] .= -1.0
        @test df2.mthret_adj[5] ≈ -1.0
        @test df2.mthret_adj[1] ≈ 0.05   # untouched

        # non-mutating variant leaves the input alone
        df3 = DataFrame(mthret = [0.5], mthdelflg = ["G"], delret = [-1.0],
                        delactiontype = ["GDR"], delreasontype = ["BKPY"])
        out = build_MSF_v2(df3)
        @test !("mthret_adj" in names(df3))
        @test out.mthret_adj[1] ≈ -1.0

        # works without the stkdelists columns (import_MSF_v2(delisting=false))
        df4 = DataFrame(mthret = [0.05, 0.10], mthdelflg = ["N", "M"])
        build_MSF_v2!(df4)
        @test df4.mthret_adj_src == [:crsp, :unavailable]
        @test df4.mthret_adj ≈ [0.05, 0.10]

        # the imputation value is configurable end to end
        df5 = build_MSF_v2(df[:, Not([:mthret_adj, :mthret_adj_src])];
                           missing_delisting_return = nothing)
        @test df5.mthret_adj_src[3] == :unavailable
        @test df5.mthret_adj[3] ≈ 0.10

        # missing required column is an error, with an actionable message
        @test_throws ArgumentError build_MSF_v2!(DataFrame(mthret = [0.1]))
    end

end


@testset "SIZ delisting return adjustment (build_MSF!, issue #38)" begin
    _siz = FinanceRoutines._adjust_siz_delisting_return

    # no delisting record, or still active (100) with no delisting return
    @test _siz(0.05, missing, missing) == 0.05
    @test _siz(0.05, 100, missing) == 0.05
    @test ismissing(_siz(missing, missing, missing))

    # a delisting return compounds with the month's trading return (it used to replace it)
    @test _siz(0.10, 231, -0.20) ≈ 1.10 * 0.80 - 1
    @test _siz(missing, 551, -0.40) ≈ -0.40          # no trade that month
    @test _siz(0.0, 331, 0.0) == 0.0

    # missing delisting return: impute only for performance-related delistings
    @test _siz(0.10, 552, missing) ≈ 1.10 * 0.70 - 1
    @test _siz(missing, 500, missing) ≈ -0.30
    @test _siz(0.02, 584, missing; missing_delisting_return = -0.55) ≈ 1.02 * 0.45 - 1
    @test _siz(0.02, 584, missing; missing_delisting_return = nothing) == 0.02
    # mergers, exchange moves and other codes keep ret (they used to get -100%)
    @test _siz(0.03, 233, missing) == 0.03
    @test _siz(0.03, 331, missing) == 0.03
    @test _siz(0.03, 450, missing) == 0.03
    @test ismissing(_siz(missing, 241, missing))

    # through build_MSF!
    df = DataFrame(permno = [1, 1, 2, 2], datem = FinanceRoutines.MonthlyDate.([2000, 2000, 2000, 2000], [1, 2, 1, 2]),
        shrout = [10.0, 10.0, 20.0, 20.0], prc = [5.0, 4.0, 3.0, 2.0],
        ret = Union{Missing,Float64}[0.01, 0.10, 0.02, missing],
        dlstcd = Union{Missing,Int}[missing, 231, missing, 560],
        dlret = Union{Missing,Float64}[missing, -0.20, missing, missing])
    FinanceRoutines.build_MSF!(df)
    @test df.ret_adj[1] == 0.01
    @test df.ret_adj[2] ≈ 1.10 * 0.80 - 1
    @test df.ret_adj[4] ≈ -0.30
    df2 = FinanceRoutines.build_MSF(select(df, Not([:mktcap, :l1m_mktcap, :ret_adj])); missing_delisting_return = nothing)
    @test ismissing(df2.ret_adj[4])
end

@testset "Delisting adjustments with partial schemas" begin
    g = build_MSF_v2(DataFrame(mthret=[0.1], mthdelflg=["G"], delret=[-0.8]))
    @test g.mthret_adj[1] ≈ -0.78 && g.mthret_adj_src == [:delret]
    m = build_MSF_v2(DataFrame(mthret=[missing], mthdelflg=["M"],
        delactiontype=["GDR"], delreasontype=["BKPY"]))
    @test m.mthret_adj[1] ≈ -0.3 && m.mthret_adj_src == [:imputed]
    @test FinanceRoutines._adjust_siz_delisting_return(0.1, missing, -0.8) ≈ -0.78
    empty_msf = DataFrame(permno=Int[], datem=FinanceRoutines.MonthlyDate[], shrout=Float64[],
        prc=Float64[], ret=Float64[], dlret=Float64[], dlstcd=Int[])
    out = build_MSF(empty_msf)
    @test isempty(out) && issubset([:ret_adj, :l1m_mktcap, :mktcap], propertynames(out))
end
