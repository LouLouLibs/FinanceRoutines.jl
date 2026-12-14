@testset "Event Study" begin

    import Dates: Dates, Date, Day   # `Dates` itself is needed for Dates.dayofweek below
    import Statistics: mean
    import Random: seed!

    seed!(42)  # deterministic random draws

    # Build synthetic daily returns panel: 2 firms, 300 trading days
    dates = Date("2010-01-04"):Day(1):Date("2011-04-01")
    # Remove weekends for realistic trading calendar
    trading_days = filter(d -> Dates.dayofweek(d) <= 5, dates)
    trading_days = trading_days[1:300]  # exactly 300 days

    n = length(trading_days)
    df_ret = DataFrame(
        permno = vcat(fill(1, n), fill(2, n)),
        date = vcat(trading_days, trading_days),
        ret = vcat(0.001 .+ 0.01 .* randn(n), 0.0005 .+ 0.015 .* randn(n)),
        mkt = vcat(repeat([0.0005 + 0.008 * randn()], n), repeat([0.0005 + 0.008 * randn()], n))
    )
    # Regenerate the market return properly (same market for both firms on same date)
    mkt_returns = 0.0005 .+ 0.008 .* randn(n)
    df_ret.mkt = vcat(mkt_returns, mkt_returns)

    # Inject a large positive event: +20% abnormal return on event day for firm 1
    # Must be large enough to dominate cumulative noise over the 21-day event window
    event_idx_firm1 = 270  # well within bounds for estimation window
    df_ret.ret[event_idx_firm1] += 0.20

    events = DataFrame(
        permno = [1, 2],
        event_date = [trading_days[event_idx_firm1], trading_days[280]]
    )

    # ---- Market-adjusted model ----
    @testset "Market-adjusted" begin
        result = event_study(events, df_ret; model=:market_adjusted)
        @test nrow(result) == 2
        @test "car" in names(result)
        @test "bhar" in names(result)
        @test "n_obs" in names(result)
        @test !ismissing(result.car[1])
        @test !ismissing(result.car[2])
        @test result.n_obs[1] == 21  # -10 to +10 inclusive
        # Firm 1 should have positive CAR (we injected +20%)
        @test result.car[1] > 0.10
    end

    # ---- Market model ----
    @testset "Market model" begin
        result = event_study(events, df_ret;
            model=:market_model,
            event_window=(-5, 5),
            estimation_window=(-250, -11))
        @test nrow(result) == 2
        @test !ismissing(result.car[1])
        @test result.n_obs[1] == 11  # -5 to +5
    end

    # ---- Mean-adjusted model ----
    @testset "Mean-adjusted" begin
        result = event_study(events, df_ret;
            model=:mean_adjusted,
            event_window=(-3, 3),
            estimation_window=(-200, -11))
        @test nrow(result) == 2
        @test !ismissing(result.car[1])
        @test result.n_obs[1] == 7  # -3 to +3
    end

    # ---- Edge cases ----
    @testset "Edge cases" begin
        # Entity not in returns
        events_missing = DataFrame(permno=[9999], event_date=[Date("2010-06-01")])
        result = event_study(events_missing, df_ret)
        @test ismissing(result.car[1])
        @test result.n_obs[1] == 0

        # Event too early for the complete event window
        events_early = DataFrame(permno=[1], event_date=[trading_days[5]])
        result = event_study(events_early, df_ret)
        @test ismissing(result.car[1])

        # Invalid model
        @test_throws ArgumentError event_study(events, df_ret; model=:foo)
        # windows must run forward
        @test_throws ArgumentError event_study(events, df_ret; event_window=(5, -5))
        @test_throws ArgumentError event_study(events, df_ret; estimation_window=(-20, -250))

        # Market models need the total market return; the error explains how to build it
        err = try event_study(events, select(df_ret, Not(:mkt))); catch e; e; end
        @test err isa ArgumentError
        @test occursin("total market return", sprint(showerror, err))

        # unsorted input gives the same result (sorting happens only when needed)
        shuffled = df_ret[reverse(1:nrow(df_ret)), :]
        @test isequal(event_study(events, shuffled), event_study(events, df_ret))
    end

    # ---- Exact CAR / BHAR definitions (issue #49) ----
    # BHAR = prod(1 + r) - prod(1 + benchmark) over the event window; CAR = sum(r - benchmark)
    @testset "CAR and BHAR definitions" begin
        days = filter(d -> Dates.dayofweek(d) <= 5, Date("2020-01-01"):Day(1):Date("2020-12-31"))[1:80]
        m = [0.001 * ((i % 7) - 3) for i in 1:80]                    # market return
        r = 0.0002 .+ 1.5 .* m                                        # exact market model: α, β
        r[70] += 0.05                                                 # event-day bump
        df = DataFrame(permno = fill(1, 80), date = days, ret = r, mkt = m)
        ev = DataFrame(permno = [1], event_date = [days[70]])
        w = 68:72                                                     # event window (-2, 2)
        kw = (event_window=(-2, 2), estimation_window=(-60, -5))

        res = event_study(ev, df; model=:market_adjusted, kw...)
        @test res.car[1] ≈ sum(r[w] .- m[w])
        @test res.bhar[1] ≈ prod(1 .+ r[w]) - prod(1 .+ m[w])

        res = event_study(ev, df; model=:market_model, kw...)
        normal = 0.0002 .+ 1.5 .* m[w]
        @test res.car[1] ≈ 0.05 atol=1e-12
        @test res.bhar[1] ≈ prod(1 .+ r[w]) - prod(1 .+ normal) atol=1e-12

        res = event_study(ev, df; model=:mean_adjusted, kw...)
        mu = mean(r[10:65])                                           # estimation window (-60, -5)
        @test res.car[1] ≈ sum(r[w] .- mu)
        @test res.bhar[1] ≈ prod(1 .+ r[w]) - (1 + mu)^5
    end

end

@testset "Event windows and identification" begin
    ev = DataFrame(permno=1, event_date=31)
    rets = DataFrame(permno=1, date=1:31, ret=0.1, mkt=0.01)
    one = rets[31:31, :]
    result = event_study(ev, one; event_window=(0, 0))
    @test result.car[1] ≈ 0.09
    @test result.bhar[1] ≈ 0.09
    @test result.n_obs == [1]
    @test ismissing(event_study(ev, one; event_window=(0, 0), model=:mean_adjusted).car[1])
    constant = event_study(ev, rets; model=:market_model, estimation_window=(-30, -1), event_window=(0, 0))
    @test ismissing(constant.car[1]) && ismissing(constant.bhar[1]) && constant.n_obs == [0]
    allowmissing!(rets, :date)
    rets.date[end] = missing
    @test event_study(ev, rets; event_window=(0, 0), estimation_window=(-30, -1)).n_obs == [0]
    car, bhar, n = FinanceRoutines._car_bhar(Float32[0.01], Float32[0.01000001])
    @test n == 1 && car != 0 && car ≈ bhar
end

@testset "One return per ID and date" begin
    ev = DataFrame(permno=1, event_date=2)
    rets = DataFrame(permno=[1, 1, 2, 1], date=[1, 2, 2, 3], ret=[0., .1, .9, .2], mkt=0.)
    result = event_study(ev, rets; event_window=(0, 1))
    @test result.car[1] ≈ .30
    @test result.bhar[1] ≈ .32
    # A duplicate from an earlier join must never displace day 3.
    dup = vcat(rets, rets[2:2, :])
    @test_throws ArgumentError event_study(ev, dup; event_window=(0, 1))
    dup.ret[end] = -0.5
    @test_throws ArgumentError event_study(ev, dup; event_window=(0, 1))
end
