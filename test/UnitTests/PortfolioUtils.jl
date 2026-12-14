@testset "Portfolio Return Calculations" begin

    import Dates: Date, Month

    # Create test data: 3 stocks, 12 months
    dates = repeat(Date(2020,1,1):Month(1):Date(2020,12,1), inner=3)
    df = DataFrame(
        datem = dates,
        permno = repeat([1, 2, 3], 12),
        ret = rand(36) .* 0.1 .- 0.05,
        mktcap = repeat([100.0, 200.0, 300.0], 12)
    )

    # Equal-weighted returns
    df_ew = calculate_portfolio_returns(df, :ret, :datem; weighting=:equal)
    @test nrow(df_ew) == 12
    @test "port_ret" in names(df_ew)

    # Value-weighted returns
    df_vw = calculate_portfolio_returns(df, :ret, :datem;
                                         weighting=:value, weight_col=:mktcap)
    @test nrow(df_vw) == 12
    @test "port_ret" in names(df_vw)

    # Grouped portfolios (e.g., by size group)
    df.group = repeat([1, 1, 2], 12)
    df_grouped = calculate_portfolio_returns(df, :ret, :datem;
                                              weighting=:value, weight_col=:mktcap,
                                              groups=:group)
    @test nrow(df_grouped) == 24  # 12 months x 2 groups

    # values match hand-computed means (group 1 holds permnos 1 and 2, group 2 permno 3)
    sort!(df_grouped, [:datem, :group])
    jan = df[df.datem .== Date(2020, 1, 1), :]
    @test df_grouped.port_ret[1] ≈ (100 * jan.ret[1] + 200 * jan.ret[2]) / 300
    @test df_grouped.port_ret[2] ≈ jan.ret[3]
    @test sort(df_vw, :datem).port_ret[1] ≈ (100 * jan.ret[1] + 200 * jan.ret[2] + 300 * jan.ret[3]) / 600
    @test sort(df_ew, :datem).port_ret[1] ≈ sum(jan.ret) / 3
    # negative or NaN weights drop out
    df_bad = DataFrame(datem = [1, 1, 1, 1], ret = [0.1, 0.2, 0.3, 0.4], w = [1.0, -5.0, NaN, 3.0])
    @test calculate_portfolio_returns(df_bad, :ret, :datem; weight_col=:w).port_ret[1] ≈ (0.1 + 3 * 0.4) / 4

    # Error cases
    @test_throws ArgumentError calculate_portfolio_returns(df, :ret, :datem; weighting=:value)
    @test_throws ArgumentError calculate_portfolio_returns(df, :ret, :datem; weighting=:foo)

    # Missing handling
    allowmissing!(df, :ret)
    df.ret[1] = missing
    df_ew2 = calculate_portfolio_returns(df, :ret, :datem; weighting=:equal)
    @test nrow(df_ew2) == 12
    @test !ismissing(df_ew2.port_ret[1])  # should compute from non-missing stocks

    # issue #51: no usable observation gives `missing` (never NaN), whatever the weighting
    df_edge = DataFrame(
        datem = [1, 1, 2, 2, 3, 3],
        ret   = [missing, missing, 0.10, 0.20, 0.05, 0.15],
        w     = [1.0, 2.0, 0.0, 0.0, 1.0, missing])
    ew = calculate_portfolio_returns(df_edge, :ret, :datem; weighting=:equal)
    vw = calculate_portfolio_returns(df_edge, :ret, :datem; weighting=:value, weight_col=:w)
    @test ismissing(ew.port_ret[1])                 # all returns missing
    @test ew.port_ret[2] ≈ 0.15
    @test ismissing(vw.port_ret[1])                 # all returns missing
    @test ismissing(vw.port_ret[2])                 # zero total weight
    @test vw.port_ret[3] ≈ 0.05                     # missing weight dropped
    @test !any(x -> x isa Float64 && isnan(x), skipmissing(vcat(ew.port_ret, vw.port_ret)))

end

@testset "Default date ranges don't warn (issue #51)" begin
    import Dates: today
    @test_logs FinanceRoutines._validate_date_range((FinanceRoutines.CRSP_START, today()))
    @test_logs FinanceRoutines._validate_date_range((FinanceRoutines.COMPUSTAT_START, today());
        earliest=FinanceRoutines.COMPUSTAT_START)
end

@testset "Return arithmetic and invalid observations" begin
    df = DataFrame(date=1, ret=Int32[2], w=Int32[1_500_000_000])
    @test calculate_portfolio_returns(df, :ret, :date; weight_col=:w).port_ret == [2.0]
    df = DataFrame(date=[1, 1, 2], ret=[0.1, NaN, 0.2], w=[1., 1., Inf])
    @test isequal(calculate_portfolio_returns(df, :ret, :date; weight_col=:w).port_ret, [0.1, missing])
    @test calculate_portfolio_returns(df, :ret, :date; weighting=:equal).port_ret ≈ [0.1, 0.2]
end
