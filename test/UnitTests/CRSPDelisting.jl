# --------------------------------------------------------------------------------------------------
# CIZ delisting-return adjustment
#
# These tests are pure: the adjustment is a function of scalars, so no WRDS connection is needed
# and they run in CI. Reach the Decimal / inline-string types through FinanceRoutines rather than
# importing them directly, since they are package deps and not test-target deps.
# --------------------------------------------------------------------------------------------------

const _adj    = FinanceRoutines._adjust_delisting_return
const _Dec    = FinanceRoutines.Decimal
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

    @testset "missing mthret propagates as missing" begin
        @test ismissing(_adj(missing, "G", -0.5, "GDR", "BKPY")[1])
        @test ismissing(_adj(missing, "M", missing, "GDR", "BKPY")[1])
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

end
