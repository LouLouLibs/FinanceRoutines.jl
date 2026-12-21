@testset "GSW Treasury Yields" begin

    import Dates: Dates, Date, Day, year
    import DataFrames: dropmissing
    import Statistics: mean, std

    # download the Fed's file once and read it from disk in every test below
    gsw_url = "https://www.federalreserve.gov/data/yield-curve-tables/feds200628.csv"
    gsw_file = run_network ? FinanceRoutines._fetch(gsw_url) : nothing


    # Test data import and basic structure
    run_network && @testset "Data Import and Basic Structure" begin
        # Test with original function name (backward compatibility)
        df_GSW = import_gsw_parameters(path=gsw_file, date_range = (Date("1970-01-01"), Date("1989-12-31")),
            additional_variables=[:SVENF05, :SVENF06, :SVENF07, :SVENF99])
        
        @test names(df_GSW) == ["date", "BETA0", "BETA1", "BETA2", "BETA3", "TAU1", "TAU2", "SVENF05", "SVENF06", "SVENF07"]
        @test nrow(df_GSW) > 0
        @test all(df_GSW.date .>= Date("1970-01-01"))
        @test all(df_GSW.date .<= Date("1989-12-31"))
        
        # Test date range validation
        @test_logs (:warn, r"Start date after end date") match_mode=:any import_gsw_parameters(path=gsw_file, date_range = (Date("1990-01-01"), Date("1980-01-01")));
        
        # Test missing data handling (-999 flags)
        @test any(ismissing, df_GSW.TAU2)  # Should have some missing τ₂ values in this period
    end

    # Test GSWParameters struct
    @testset "GSWParameters Struct" begin
        
        # Test normal construction
        params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        @test params.β₀ == 5.0
        @test params.β₁ == -2.0
        @test params.τ₁ == 2.5
        @test params.τ₂ == 0.5
        
        # Test 3-factor model (missing τ₂, β₃)
        params_3f = GSWParameters(5.0, -2.0, 1.5, missing, 2.5, missing)
        @test ismissing(params_3f.β₃)
        @test ismissing(params_3f.τ₂)
        @test FinanceRoutines.is_three_factor_model(params_3f)
        @test !FinanceRoutines.is_three_factor_model(params)
        
        # Test validation
        @test_throws ArgumentError GSWParameters(5.0, -2.0, 1.5, 0.8, -1.0, 0.5)  # negative τ₁
        @test_throws ArgumentError GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, -0.5)  # negative τ₂
        
        # Test DataFrame row construction
        df_GSW = run_network ? import_gsw_parameters(path=gsw_file, date_range = (Date("1985-01-01"), Date("1985-01-31"))) : DataFrame()
        if nrow(df_GSW) > 0
            params_from_row = GSWParameters(df_GSW[20, :])
            @test params_from_row isa GSWParameters
        end

    end

    # Test core calculation functions
    @testset "Core Calculation Functions" begin

        params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        params_3f = GSWParameters(5.0, -2.0, 1.5, missing, 2.5, missing)
        
        # Test yield calculations
        yield_4f = gsw_yield(10.0, params)
        yield_3f = gsw_yield(10.0, params_3f)
        yield_scalar = gsw_yield(10.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        @test yield_4f isa Float64
        @test yield_3f isa Float64
        @test yield_scalar ≈ yield_4f
        
        # Test price calculations
        price_4f = gsw_price(10.0, params)
        price_3f = gsw_price(10.0, params_3f)
        price_scalar = gsw_price(10.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        @test price_4f isa Float64
        @test price_3f isa Float64
        @test price_scalar ≈ price_4f
        @test price_4f < 1.0  # Price should be less than face value for positive yields
        
        # Test forward rates
        fwd_4f = gsw_forward_rate(2.0, 3.0, params)
        fwd_scalar = gsw_forward_rate(2.0, 3.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        @test fwd_4f ≈ fwd_scalar
        
        # Test vectorized functions
        maturities = [0.25, 0.5, 1, 2, 5, 10, 30]
        yields = gsw_yield_curve(maturities, params)
        prices = gsw_price_curve(maturities, params)
        
        @test length(yields) == length(maturities)
        @test length(prices) == length(maturities)
        @test all(y -> y isa Float64, yields)
        @test all(p -> p isa Float64, prices)
        
        # Test input validation
        @test_throws ArgumentError gsw_yield(-1.0, params)  # negative maturity
        @test_throws ArgumentError gsw_price(-1.0, params)  # negative maturity
        @test_throws ArgumentError gsw_forward_rate(3.0, 2.0, params)  # invalid maturity order
    end

    # Test return calculations
    @testset "Return Calculations" begin

        params_t = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        params_t_minus_1 = GSWParameters(4.9, -1.9, 1.4, 0.9, 2.4, 0.6)
        
        # Test return calculation with structs
        ret_struct = gsw_return(10.0, params_t, params_t_minus_1)
        ret_scalar = gsw_return(10.0, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5,
                                     4.9, -1.9, 1.4, 0.9, 2.4, 0.6)
        
        @test ret_struct ≈ ret_scalar
        @test ret_struct isa Float64
        
        # Test different return types
        ret_log = gsw_return(10.0, params_t, params_t_minus_1, return_type=:log)
        ret_arith = gsw_return(10.0, params_t, params_t_minus_1, return_type=:arithmetic)
        
        @test ret_log ≠ ret_arith  # Should be different
        @test ret_log isa Float64
        @test ret_arith isa Float64
        
        # Test excess returns
        excess_ret = gsw_excess_return(10.0, params_t, params_t_minus_1)
        @test excess_ret isa Float64

    end

    # Test DataFrame wrapper functions (original API)
    run_network && @testset "DataFrame Wrappers - Original API Tests" begin

        df_GSW = import_gsw_parameters(path=gsw_file, date_range = (Date("1970-01-01"), Date("1989-12-31")))
        
        # Test original functions with new names
        gsw_add_yields!(df_GSW, 1.0)
        gsw_add_prices!(df_GSW, 1.0)
        gsw_add_returns!(df_GSW, 2.0, frequency=:daily, return_type=:log)

        
        # Verify columns were created
        @test "yield_1y" in names(df_GSW)
        @test "price_1y" in names(df_GSW)
        @test "ret_2y_daily" in names(df_GSW)
        
        # Test the original statistical analysis
        transform!(df_GSW, :date => (x -> year.(x) .÷ 10 * 10) => :date_decade)
        df_stats = combine(
            groupby(df_GSW, :date_decade),
            :yield_1y => ( x -> mean(skipmissing(x)) ) => :mean_yield,
            :yield_1y => ( x -> sqrt(std(skipmissing(x))) ) => :vol_yield,
            :price_1y => ( x -> mean(skipmissing(x)) ) => :mean_price,
            :price_1y => ( x -> sqrt(std(skipmissing(x))) ) => :vol_price,
            :ret_2y_daily => ( x -> mean(skipmissing(x)) ) => :mean_ret_2y_daily,
            :ret_2y_daily => ( x -> sqrt(std(skipmissing(x))) ) => :vol_ret_2y_daily
        )
        
        # Original tests - should still pass
        @test df_stats[1, :mean_yield] < df_stats[2, :mean_yield]
        @test df_stats[1, :vol_yield] < df_stats[2, :vol_yield]
        @test df_stats[1, :mean_price] > df_stats[2, :mean_price]
        @test df_stats[1, :vol_price] < df_stats[2, :vol_price]
        @test df_stats[1, :mean_ret_2y_daily] < df_stats[2, :mean_ret_2y_daily]
        @test df_stats[1, :vol_ret_2y_daily] < df_stats[2, :vol_ret_2y_daily]
    end

    # Test enhanced DataFrame wrapper functions
    run_network && @testset "DataFrame Wrappers - Enhanced API" begin

        df_GSW = import_gsw_parameters(path=gsw_file, date_range = (Date("1980-01-01"), Date("1985-12-31")))
        
        # Test multiple maturities at once
        gsw_add_yields!(df_GSW, [0.5, 1, 2, 5, 10])
        expected_yield_cols = ["yield_0.5y", "yield_1y", "yield_2y", "yield_5y", "yield_10y"]
        @test all(col -> col in names(df_GSW), expected_yield_cols)
        
        # Test multiple prices
        gsw_add_prices!(df_GSW, [1, 5, 10], face_value=100.0)
        expected_price_cols = ["price_1y", "price_5y", "price_10y"]
        @test all(col -> col in names(df_GSW), expected_price_cols)
        
        # Test different frequencies
        gsw_add_returns!(df_GSW, 5, frequency=:monthly, return_type=:arithmetic)
        @test "ret_5y_monthly" in names(df_GSW)
        
        # Test excess returns
        gsw_add_excess_returns!(df_GSW, 10, risk_free_maturity=0.25)
        @test "excess_ret_10y_daily" in names(df_GSW)
        
        # Test that calculations work with missing data
        @test any(!ismissing, df_GSW.yield_1y)
        @test any(!ismissing, df_GSW.price_1y)
    end

    # Test convenience functions
    @testset "Convenience Functions" begin

        params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        # Test curve snapshot with struct
        curve_struct = FinanceRoutines.gsw_curve_snapshot(params)
        @test names(curve_struct) == ["maturity", "yield", "price"]
        @test nrow(curve_struct) == 7  # default maturities
        
        # Test curve snapshot with scalars
        curve_scalar = FinanceRoutines.gsw_curve_snapshot(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        @test curve_struct.yield ≈ curve_scalar.yield
        @test curve_struct.price ≈ curve_scalar.price
        
        # Test custom maturities
        custom_maturities = [1, 3, 5, 7, 10]
        curve_custom = FinanceRoutines.gsw_curve_snapshot(params, maturities=custom_maturities)
        @test nrow(curve_custom) == length(custom_maturities)
        @test curve_custom.maturity == custom_maturities
    end

    # Test edge cases and robustness
    @testset "Edge Cases and Robustness" begin
        # Test very short and very long maturities
        params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        yield_short = gsw_yield(0.001, params)  # Very short maturity
        yield_long = gsw_yield(100.0, params)   # Very long maturity
        @test yield_short isa Float64
        @test yield_long isa Float64
        
        # Test with extreme parameter values
        params_extreme = GSWParameters(0.0, 0.0, 0.0, 0.0, 10.0, 20.0)
        yield_extreme = gsw_yield(1.0, params_extreme)
        @test yield_extreme ≈ 0.0  # Should be zero with all β parameters = 0
        
        # Test missing data handling in calculations
        df_with_missing = DataFrame(
            date = [Date("2020-01-01")],
            BETA0 = [5.0], BETA1 = [-2.0], BETA2 = [1.5],
            BETA3 = [missing], TAU1 = [2.5], TAU2 = [missing]
        )
        
        gsw_add_yields!(df_with_missing, 10.0)
        @test !ismissing(df_with_missing.yield_10y[1])  # Should work with 3-factor model
    end

    # Test performance and consistency
    @testset "Performance and Consistency" begin
        
        params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        # Test that struct and scalar APIs give identical results
        maturities = [0.25, 0.5, 1, 2, 5, 10, 20, 30]
        
        yields_struct = gsw_yield.(maturities, Ref(params))
        yields_scalar = gsw_yield.(maturities, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        @test yields_struct ≈ yields_scalar
        
        prices_struct = gsw_price.(maturities, Ref(params))
        prices_scalar = gsw_price.(maturities, 5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        
        @test prices_struct ≈ prices_scalar
        
        # Test yield curve monotonicity assumptions don't break
        @test all(diff(yields_struct) .< 5.0)  # No huge jumps in yield curve
    end

    # Test 3-factor vs 4-factor model compatibility
    @testset "3-Factor vs 4-Factor Model Compatibility" begin
        # Create both model types
        params_4f = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        params_3f = GSWParameters(5.0, -2.0, 1.5, missing, 2.5, missing)
        
        # Test that 3-factor model gives reasonable results
        yield_4f = gsw_yield(10.0, params_4f)
        yield_3f = gsw_yield(10.0, params_3f)
        
        @test abs(yield_4f - yield_3f) < 2.0  # Should be reasonably close
        
        # Test DataFrame with mixed model periods
        df_mixed = DataFrame(
            date = [Date("2020-01-01"), Date("2020-01-02")],
            BETA0 = [5.0, 5.1], BETA1 = [-2.0, -2.1], BETA2 = [1.5, 1.4],
            BETA3 = [0.8, missing], TAU1 = [2.5, 2.4], TAU2 = [0.5, missing]
        )
        
        gsw_add_yields!(df_mixed, 10.0)
        @test !ismissing(df_mixed.yield_10y[1])  # 4-factor period
        @test !ismissing(df_mixed.yield_10y[2])  # 3-factor period
    end

    @testset "Estimation of Yields (Excel function)" begin

        # Test basic bond_yield calculation
        @test FinanceRoutines.bond_yield(950, 1000, 0.05, 3.5, 2) ≈ 0.0663 atol=1e-3
        # Test bond at par (price = face_value should yield ≈ coupon_rate)
        @test FinanceRoutines.bond_yield(1000, 1000, 0.06, 5.0, 2) ≈ 0.06 atol=1e-4
        # Test premium bond (price > face_value should yield < coupon_rate)
        ytm_premium = FinanceRoutines.bond_yield(1050, 1000, 0.05, 10.0, 2)
        @test ytm_premium < 0.05

        # Test Excel API with provided example
        settlement = Date(2008, 2, 15)
        maturity = Date(2016, 11, 15)
        ytm_excel = FinanceRoutines.bond_yield_excel(settlement, maturity, 0.0575, 95.04287, 100.0, 
                                     frequency=2, basis=0)
        @test ytm_excel ≈ 0.065 atol=5e-4 # Excel YIELD returns 0.065 (6.5%)

        # Test Excel API consistency with direct bond_yield
        years = 8.75  # exact 30/360 years between 2008-02-15 and 2016-11-15 (17.5 periods)
        ytm_direct = FinanceRoutines.bond_yield(95.04287, 100.0, 0.0575, years, 2)
        @test ytm_excel ≈ ytm_direct atol=1e-4

        # Test quarterly frequency
        @test FinanceRoutines.bond_yield(980, 1000, 0.04, 2.0, 4) > 0.04  # discount bond
        # Test annual frequency
        @test FinanceRoutines.bond_yield(1020, 1000, 0.03, 5.0, 1) < 0.03  # premium bond
        # Test case where Brent initially failed due to non-bracketing intervals
        @test FinanceRoutines.bond_yield_excel(Date("2014-04-24"), Date("2015-12-01"), 0.04, 105.46, 100.0, frequency=2) ≈ 0.0057 atol=5e-4
        # Two tests with fractional years
        @test FinanceRoutines.bond_yield_excel(Date("2013-10-08"), Date("2020-09-01"), 0.05, 116.76, 100.0; frequency=2) ≈ 0.0235 atol=5e-4
        @test FinanceRoutines.bond_yield_excel(Date("2014-07-31"), Date("2032-05-15"), 0.05, 114.083, 100.0; frequency=2) ≈ 0.0389 atol=5e-4

        # Fractional periods in bond_yield (issue #21): N = ceil(periods) coupons remain, and
        # accrued interest covers the elapsed part of the current period
        # less than one period left: one coupon + principal remain (QuantLib: 0.01)
        @test FinanceRoutines.bond_yield(100.0, 100.0, 0.01, 0.325, 2) ≈ 0.01 atol=5e-4
        # par bonds yield their coupon rate whatever the time to maturity
        for T in (1.25, 2.6, 7.75)
            @test FinanceRoutines.bond_yield(100.0, 100.0, 0.05, T, 2) ≈ 0.05 atol=1e-3
        end
        # agrees with Excel YIELD when maturity is not a whole number of periods (≥ 1 period left)
        for settle in (Date(2029, 3, 15), Date(2022, 9, 15))   # 1.25 and 7.75 years (30/360)
            maturity_frac = Date(2030, 6, 15)
            T = FinanceRoutines._day_count_days(settle, maturity_frac, 0) / 360
            @test FinanceRoutines.bond_yield(97.0, 100.0, 0.05, T, 2) ≈
                FinanceRoutines.bond_yield_excel(settle, maturity_frac, 0.05, 97.0, 100.0; frequency=2, basis=0) atol=1e-6
        end
    end

    # Reference values computed with LibreOffice Calc YIELD (same conventions as Excel), issue #43:
    # day-count bases 0-4, month-end maturities (coupon dates stay at month-end), negative yields,
    # and the final coupon period. Columns: settlement, maturity, rate, price, frequency, basis, YIELD
    @testset "bond_yield_excel against spreadsheet YIELD (bases, month-end, negative)" begin
        ref = [
            (Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 2, 0, 0.0650000068807552),   # excel-doc
            (Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 2, 1, 0.0650018206055472),   # excel-doc
            (Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 2, 2, 0.0649500552855422),   # excel-doc
            (Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 2, 3, 0.0650145923637552),   # excel-doc
            (Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 2, 4, 0.0650000068807552),   # excel-doc
            (Date(2019, 1, 15), Date(2020, 8, 31), 0.04, 99, 2, 0, 0.0464322017360365),   # month-end-aug31
            (Date(2019, 1, 15), Date(2020, 8, 31), 0.04, 99, 2, 1, 0.0464459974295411),   # month-end-aug31
            (Date(2019, 1, 15), Date(2020, 8, 31), 0.04, 99, 2, 2, 0.0463709648635837),   # month-end-aug31
            (Date(2019, 1, 15), Date(2020, 8, 31), 0.04, 99, 2, 3, 0.0465571373814098),   # month-end-aug31
            (Date(2019, 1, 15), Date(2020, 8, 31), 0.04, 99, 2, 4, 0.0464322017360365),   # month-end-aug31
            (Date(2019, 3, 10), Date(2020, 2, 29), 0.03, 98.5, 2, 0, 0.0459427422245797),   # month-end-feb29
            (Date(2019, 3, 10), Date(2020, 2, 29), 0.03, 98.5, 2, 1, 0.0459331492702854),   # month-end-feb29
            (Date(2019, 3, 10), Date(2020, 2, 29), 0.03, 98.5, 2, 3, 0.0457397187476922),   # month-end-feb29
            (Date(2020, 3, 1), Date(2022, 9, 15), 0.005, 102, 2, 0, -0.00284341077595474),   # negative-yield
            (Date(2020, 3, 1), Date(2022, 9, 15), 0.005, 102, 2, 1, -0.00284472082145736),   # negative-yield
            (Date(2024, 1, 15), Date(2029, 1, 15), 0.045, 98.5, 4, 1, 0.0483956155875352),   # quarterly
            (Date(2024, 3, 1), Date(2034, 3, 1), 0.0325, 102.25, 1, 3, 0.0298641420813494),   # annual
        ]
        for (settle, mat, rate, price, freq, basis, y_ref) in ref
            @test FinanceRoutines.bond_yield_excel(settle, mat, rate, price, 100.0;
                frequency=freq, basis=basis) ≈ y_ref atol=1e-8
        end

        # One coupon period or less to maturity: Excel's documented closed form (simple interest).
        # LibreOffice compounds here instead, so its values are not used for these cases.
        excel_last_period(rate, price, redemption, freq, A, E, DSR) =
            ((redemption / 100 + rate / freq) - (price / 100 + A / E * rate / freq)) /
            (price / 100 + A / E * rate / freq) * (freq * E / DSR)
        settle, mat = Date(2024, 6, 1), Date(2024, 9, 30)      # previous coupon 2024-03-31
        for (basis, A, E, DSR) in ((0, 61, 180, 119), (1, 62, 183, 121), (2, 62, 180, 121),
                                   (3, 62, 182.5, 121), (4, 61, 180, 119))
            @test FinanceRoutines.bond_yield_excel(settle, mat, 0.05, 99.8, 100.0;
                frequency=2, basis=basis) ≈ excel_last_period(0.05, 99.8, 100.0, 2, A, E, DSR) atol=1e-10
        end

        # bond_yield: negative and zero yields (zero-coupon priced above par for one year)
        @test FinanceRoutines.bond_yield(100.5, 100.0, 0.0, 1.0, 2) ≈ 2 * ((100 / 100.5)^(1 / 2) - 1) atol=1e-10
        @test FinanceRoutines.bond_yield(100.0, 100.0, 0.0, 2.0, 2) ≈ 0.0 atol=1e-10
        @test_throws ArgumentError FinanceRoutines.bond_yield(100.0, 100.0, 0.05, 2.0, 2; method=:newton)
    end

    @testset "Missing value flag handling" begin
        @test ismissing(FinanceRoutines._safe_parse_float(-999.99))
        @test ismissing(FinanceRoutines._safe_parse_float(-999.0))
        @test ismissing(FinanceRoutines._safe_parse_float(-9999.0))
        @test ismissing(FinanceRoutines._safe_parse_float(-99.99))
        @test !ismissing(FinanceRoutines._safe_parse_float(-5.0))  # legitimate negative
        @test FinanceRoutines._safe_parse_float(3.14) ≈ 3.14
        @test ismissing(FinanceRoutines._safe_parse_float(""))
        @test ismissing(FinanceRoutines._safe_parse_float(missing))
        @test FinanceRoutines._safe_parse_float("2.5") ≈ 2.5
        @test ismissing(FinanceRoutines._safe_parse_float("NA"))
        # anything else that is not a number is an error, not a silent missing
        @test_throws ErrorException FinanceRoutines._safe_parse_float("abc")
    end

    @testset "Reading a local GSW file (path)" begin
        dir = mktempdir()
        f = joinpath(dir, "feds200628.csv")
        preamble = join(["preamble line $i" for i in 1:9], "\n")
        header = "Date,BETA0,BETA1,BETA2,BETA3,SVENY10,TAU1,TAU2"
        rows = ["2020-01-02,5.0,-2.0,1.5,0.8,3.1,2.5,0.5",
                "2020-01-03,5.1,-2.1,1.4,-999.99,3.2,2.4,NA"]
        write(f, preamble * "\n" * header * "\n" * join(rows, "\n") * "\n")
        df = import_gsw_parameters(path=f, additional_variables=[:SVENY10])
        @test names(df) == ["date", "BETA0", "BETA1", "BETA2", "BETA3", "TAU1", "TAU2", "SVENY10"]
        @test df.BETA0 == [5.0, 5.1]
        @test ismissing(df.BETA3[2]) && ismissing(df.TAU2[2])
        @test df.SVENY10 == [3.1, 3.2]
        @test nrow(import_gsw_parameters(path=f, date_range=(Date(2020, 1, 3), Date(2020, 1, 31)))) == 1
        # an unreadable value is an error
        write(f, preamble * "\n" * header * "\n" * rows[1] * "\n2020-01-03,5.1,oops,1.4,0.8,3.2,2.4,0.5\n")
        @test_throws ErrorException import_gsw_parameters(path=f)
        @test_throws ArgumentError import_gsw_parameters(path=joinpath(dir, "absent.csv"))
    end

    # GSW zero yields are continuously compounded: P(t) = exp(-y t), and the forward rate is the
    # Svensson instantaneous forward f(t) = β₀ + β₁e^{-t/τ₁} + β₂(t/τ₁)e^{-t/τ₁} + β₃(t/τ₂)e^{-t/τ₂}
    @testset "Continuous compounding (prices and forwards)" begin
        params = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        for t in (0.5, 1.0, 2.0, 5.0, 10.0, 30.0)
            @test gsw_price(t, params) ≈ exp(-gsw_yield(t, params) / 100 * t) rtol=1e-12
            @test gsw_price(t, params; face_value=100.0) ≈ 100 * exp(-gsw_yield(t, params) / 100 * t) rtol=1e-12
        end
        svensson_forward(t) = 5.0 - 2.0 * exp(-t / 2.5) + 1.5 * (t / 2.5) * exp(-t / 2.5) +
                              0.8 * (t / 0.5) * exp(-t / 0.5)
        for t in (1.0, 2.0, 5.0, 10.0)
            # gsw_forward_rate returns percent, like gsw_yield (issue #47)
            @test gsw_forward_rate(t - 1e-4, t + 1e-4, params) ≈ svensson_forward(t) atol=1e-6
        end
        # discrete forward between two maturities: (y₂t₂ - y₁t₁)/(t₂ - t₁)
        @test gsw_forward_rate(9.0, 10.0, params) ≈
            (10 * gsw_yield(10.0, params) - 9 * gsw_yield(9.0, params)) atol=1e-10
    end

    run_network && @testset "Consistency with Fed published SVENY / SVENF" begin
        df_fed = import_gsw_parameters(path=gsw_file, date_range=(Date("2023-01-01"), Date("2023-03-31")),
            additional_variables=[:SVENY10, :SVENF10])
        df_fed = dropmissing(df_fed, [:BETA0, :SVENY10, :SVENF10])
        p = GSWParameters.(eachrow(df_fed))
        # Fed publishes 4 decimals (in percent)
        @test maximum(abs.(gsw_yield.(10.0, p) .- df_fed.SVENY10)) < 1e-3
        @test maximum(abs.(gsw_forward_rate.(10.0 - 1e-4, 10.0 + 1e-4, p) .- df_fed.SVENF10)) < 1e-3
    end

    # Excess returns subtract a risk-free return known at the start of the period: the
    # risk_free_maturity yield at the lag date, accrued over the holding period (issue #47)
    @testset "Excess returns: risk-free leg known at the start" begin
        p_lag = GSWParameters(5.0, 0.0, 0.0, 0.0, 2.0, 5.0)    # flat 5% curve
        p_now = GSWParameters(6.0, 0.0, 0.0, 0.0, 2.0, 5.0)    # flat 6% curve
        h, m = 1 / 12, 10.0
        r_bond = gsw_return(m, p_now, p_lag; holding_period=h)
        @test r_bond ≈ -0.06 * (m - h) + 0.05 * m
        @test gsw_excess_return(m, p_now, p_lag; holding_period=h) ≈ r_bond - 0.05 * h
        r_arith = gsw_return(m, p_now, p_lag; holding_period=h, return_type=:arithmetic)
        @test gsw_excess_return(m, p_now, p_lag; holding_period=h, return_type=:arithmetic) ≈
            r_arith - (exp(0.05 * h) - 1)
        # an unchanged flat curve earns exactly the risk-free rate
        @test gsw_excess_return(m, p_lag, p_lag; holding_period=h) ≈ 0.0 atol=1e-14
        # risk_free_maturity picks the point on the lag-date curve
        p_slope = GSWParameters(5.0, -2.0, 0.0, 0.0, 2.0, 5.0)
        @test gsw_excess_return(m, p_slope, p_slope; holding_period=h, risk_free_maturity=1.0) ≈
            gsw_return(m, p_slope, p_slope; holding_period=h) - gsw_yield(1.0, p_slope) / 100 * h
    end

    # Synthetic business-day panel: lags must follow trading days, not calendar days
    @testset "gsw_add_returns! / gsw_add_excess_returns! lag by observation" begin
        bdays = [d for d in Date(2023, 1, 2):Day(1):Date(2023, 6, 30) if Dates.dayofweek(d) <= 5]
        n = length(bdays)
        df_syn = DataFrame(date = bdays,
            BETA0 = 4.0 .+ 0.3 .* sin.(1:n), BETA1 = -1.0 .+ 0.1 .* cos.(1:n),
            BETA2 = fill(1.0, n), BETA3 = fill(0.5, n), TAU1 = fill(2.0, n), TAU2 = fill(8.0, n))
        par(i) = GSWParameters(df_syn[i, :BETA0], df_syn[i, :BETA1], df_syn[i, :BETA2],
                               df_syn[i, :BETA3], df_syn[i, :TAU1], df_syn[i, :TAU2])

        # daily: only the first row has no lag; Monday uses Friday, aged by 3 calendar days
        d = copy(df_syn)
        gsw_add_returns!(d, 10.0; frequency=:daily)
        @test ismissing(d.ret_10y_daily[1])
        @test all(!ismissing, d.ret_10y_daily[2:end])
        i_mon = findfirst(x -> Dates.dayofweek(x) == 1, d.date[2:end]) + 1
        @test d.ret_10y_daily[i_mon] ≈ gsw_return(10.0, par(i_mon), par(i_mon - 1);
            frequency=:daily, holding_period=3 / 365.25)

        de = copy(df_syn)
        gsw_add_excess_returns!(de, 10.0; frequency=:daily)
        @test all(!ismissing, de.excess_ret_10y_daily[2:end])
        @test de.excess_ret_10y_daily[i_mon] ≈ gsw_excess_return(10.0, par(i_mon), par(i_mon - 1);
            frequency=:daily, holding_period=3 / 365.25)

        # monthly on month-end rows: Feb 28 lags to Jan 31, only the first month is missing
        me_idx = [findlast(x -> Dates.yearmonth(x) == ym, bdays) for ym in unique(Dates.yearmonth.(bdays))]
        dm = df_syn[me_idx, :]
        gsw_add_returns!(dm, 5.0; frequency=:monthly)
        @test ismissing(dm.ret_5y_monthly[1])
        @test all(!ismissing, dm.ret_5y_monthly[2:end])
        @test dm.ret_5y_monthly[2] ≈ gsw_return(5.0, par(me_idx[2]), par(me_idx[1]);
            frequency=:monthly, holding_period=Dates.value(bdays[me_idx[2]] - bdays[me_idx[1]]) / 365.25)

        # monthly on daily rows: rolling one-month returns, missing only during the first month
        dd = copy(df_syn)
        gsw_add_returns!(dd, 5.0; frequency=:monthly)
        first_full = findfirst(x -> x >= Date(2023, 2, 2), dd.date)
        @test all(!ismissing, dd.ret_5y_monthly[first_full:end])
        @test all(ismissing, dd.ret_5y_monthly[dd.date .< Date(2023, 1, 18)])

        # holiday rows (dates with missing parameters, as in the Fed file) are skipped as lags:
        # Tuesday after a Monday holiday uses Friday
        dh = copy(df_syn)
        allowmissing!(dh, :BETA0)
        dh.BETA0[i_mon] = missing
        gsw_add_returns!(dh, 10.0; frequency=:daily)
        @test ismissing(dh.ret_10y_daily[i_mon])
        @test dh.ret_10y_daily[i_mon + 1] ≈ gsw_return(10.0, par(i_mon + 1), par(i_mon - 1);
            frequency=:daily, holding_period=4 / 365.25)

        # a gap longer than half a period leaves the monthly return missing
        dg = df_syn[me_idx[[1, 2, 4, 5]], :]     # March month-end removed
        gsw_add_returns!(dg, 5.0; frequency=:monthly)
        @test ismissing(dg.ret_5y_monthly[3])    # April has no month-earlier row
        @test !ismissing(dg.ret_5y_monthly[4])
    end

    @testset "argument checks and edge cases (coverage)" begin
        import Dates: Date, Day
        p = GSWParameters(5.0, -2.0, 1.5, 0.8, 2.5, 0.5)
        p3 = GSWParameters(5.0, -2.0, 1.5, missing, 2.5, missing)

        @test_throws ArgumentError gsw_price(10.0, p; face_value = 0)
        @test_throws ArgumentError gsw_price(-1.0, p)
        @test gsw_price(10.0, p3) ≈ exp(-gsw_yield(10.0, p3) / 100 * 10)      # 3-factor period
        @test gsw_forward_rate(2.0, 3.0, p3) isa Float64
        for (kw, err) in [((frequency = :weekly,), ArgumentError), ((return_type = :simple,), ArgumentError),
                          ((holding_period = 0.0,), ArgumentError)]
            @test_throws err gsw_return(10.0, p, p; kw...)
            @test_throws err gsw_excess_return(10.0, p, p; kw...)
        end
        @test_throws ArgumentError gsw_return(-1.0, p, p)
        # scalar methods: daily / monthly / annual default holding periods
        @test gsw_return(10.0, p, p; frequency = :annual) ≈ gsw_return(10.0, p, p; holding_period = 1.0)
        @test gsw_excess_return(10.0, p, p; frequency = :monthly) ≈
              gsw_excess_return(10.0, p, p; holding_period = 1 / 12)

        df = DataFrame(date = [Date("2020-01-02"), Date("2020-01-03")],
            BETA0 = [5.0, 5.1], BETA1 = [-2.0, -2.0], BETA2 = [1.5, 1.5], BETA3 = [0.8, 0.8],
            TAU1 = [2.5, 2.5], TAU2 = [0.5, 0.5])
        @test_throws ArgumentError gsw_add_yields!(copy(df), [0.0, 1.0])
        @test_throws ArgumentError gsw_add_prices!(copy(df), 1.0; face_value = -1)
        @test_throws ArgumentError gsw_add_prices!(copy(df), [-1.0])
        for f in (gsw_add_returns!, gsw_add_excess_returns!)
            @test_throws ArgumentError f(copy(df), -1.0)
            @test_throws ArgumentError f(copy(df), 10.0; frequency = :weekly)
            @test_throws ArgumentError f(copy(df), 10.0; return_type = :simple)
            @test_throws ArgumentError f(select(df, Not(:date)), 10.0)          # needs a date
            @test_throws ArgumentError f(select(df, Not(:TAU2)), 10.0)          # missing parameter
            @test_throws ArgumentError f(df[1:0, :], 10.0)                      # empty
        end
        # gsw_add_returns! keeps the column order and appends the return column
        out = gsw_add_returns!(copy(df), 10.0)
        @test names(out) == vcat(names(df), "ret_10y_daily")

        # raw GSW file cleaning and validation
        sp = FinanceRoutines._safe_parse_float
        @test ismissing(sp("")) && ismissing(sp("NA")) && ismissing(sp(-999.99)) && ismissing(sp(nothing))
        @test_throws ErrorException sp("abc")
        @test sp(" 1.5 ") == 1.5 && sp(2) == 2.0
        vd = FinanceRoutines._validate_gsw_data
        @test_throws ArgumentError vd(df[1:0, :])
        @test_throws ArgumentError vd(select(df, Not(:BETA3)))
        df_gap = vcat(df, DataFrame(date = [Date("2020-03-02")], BETA0 = [5.0], BETA1 = [-2.0],
            BETA2 = [1.5], BETA3 = [0.8], TAU1 = [2.5], TAU2 = [0.5]))
        @test_logs (:warn, r"gaps larger than 7 days") vd(df_gap)
        df_nan = transform(df, :BETA3 => (x -> Union{Missing, Float64}[missing, missing]) => :BETA3)
        @test_logs (:warn, r"only missing") vd(df_nan)
    end

    @testset "bond yields: input checks and solver fallback (coverage)" begin
        import Dates: Date
        @test_throws ArgumentError FinanceRoutines.bond_yield(-1.0, 1000, 0.05, 1.0, 2)
        @test_throws ArgumentError FinanceRoutines.bond_yield(950, 0, 0.05, 1.0, 2)
        @test_throws ArgumentError FinanceRoutines.bond_yield(950, 1000, 0.05, 0.0, 2)
        @test_throws ArgumentError FinanceRoutines.bond_yield(950, 1000, 0.05, 1.0, 0)
        s, m = Date(2024, 7, 15), Date(2025, 1, 15)
        @test_throws ArgumentError FinanceRoutines.bond_yield_excel(m, s, 0.05, 99.0, 100.0)
        @test_throws ArgumentError FinanceRoutines.bond_yield_excel(s, m, 0.05, 0.0, 100.0)
        @test_throws ArgumentError FinanceRoutines.bond_yield_excel(s, m, 0.05, 99.0, -100.0)

        # a yield outside Brent's bracket: warns, then the derivative-free solver finds it
        y = @test_logs (:warn, r"Brent failed") FinanceRoutines.bond_yield(450.0, 1000, 0.05, 1.0, 2)
        @test y ≈ FinanceRoutines.bond_yield(450.0, 1000, 0.05, 1.0, 2; bracket = (0.5, 2.0)) atol = 1e-8
        # Excel: one coupon left, settlement on a coupon date: YIELD = (1 + c/f - P/100) / (P/100) * f
        y = FinanceRoutines.bond_yield_excel(s, m, 0.05, 20.0, 100.0)
        @test y ≈ (1.025 - 0.20) / 0.20 * 2 atol = 1e-8
    end

    @testset "Deprecated add_*! names" begin
        df_dep = DataFrame(date = [Date(2020, 1, 2), Date(2020, 1, 3)], BETA0 = [5.0, 5.1],
            BETA1 = [-2.0, -2.1], BETA2 = [1.5, 1.4], BETA3 = [0.8, 0.8], TAU1 = [2.5, 2.4], TAU2 = [0.5, 0.5])
        old = @test_deprecated FinanceRoutines.add_yields!(copy(df_dep), 10)
        @test isequal(old, gsw_add_yields!(copy(df_dep), 10))
        @test_deprecated FinanceRoutines.add_prices!(copy(df_dep), 10)
        @test_deprecated FinanceRoutines.add_returns!(copy(df_dep), 10)
        @test_deprecated FinanceRoutines.add_excess_returns!(copy(df_dep), 10)
    end

    isnothing(gsw_file) || rm(gsw_file; force=true)
end  # @testset "GSW Extended Test Suite"

@testset "Maturity and coupon boundaries" begin
    import Dates: Date
    p0, p1 = GSWParameters(5, 0, 0, 0, 1, 1), GSWParameters(8, 0, 0, 0, 1, 1)
    @test gsw_return(1, p1, p0; holding_period=1) ≈ 0.05
    @test gsw_return(1, p1, p0; holding_period=1, return_type=:arithmetic) ≈ expm1(0.05)
    @test gsw_excess_return(1, p1, p0; risk_free_maturity=1, holding_period=1) ≈ 0 atol=1e-14
    @test gsw_return(1, p1, p0; holding_period=0.9995) ≈ 0.05 - 0.0005*0.08
    @test_throws ArgumentError gsw_return(1, p1, p0; holding_period=1.1)
    @test gsw_yield(1, 5, 0, 0, missing, 1, missing) == 5
    @test_throws ArgumentError gsw_yield(1, 5, 0, 0, 0, 0, 1)
    @test_throws ArgumentError gsw_yield(1, 5, 0, 0, 0, 1, -1)
    s, m = Date(2025, 1, 30), Date(2025, 1, 31)
    df = DataFrame(date=Union{Missing,Date}[s,m], BETA0=5., BETA1=0., BETA2=0.,
                   BETA3=0., TAU1=1., TAU2=1.)
    @test gsw_add_returns!(df, 1).ret_1y_daily[2] ≈ 0.05/365.25
    @test gsw_add_excess_returns!(df, 1).excess_ret_1y_daily[2] ≈ 0 atol=1e-14
    @test ismissing(gsw_add_returns!(df, 0.001)[2, "ret_0.001y_daily"])
    df.date[1] = missing
    @test_throws ArgumentError gsw_add_returns!(df, 1)
    excel = FinanceRoutines.bond_yield_excel
    for basis in (0, 4)
        @test_throws ArgumentError excel(s, m, 0.05, 100., 100.; basis=basis)
    end
    @test excel(s, m, 0., 100., 100.; basis=Int32(1)) == 0
    @test_throws ArgumentError excel(s, m, -0.01, 100., 100.; basis=1)
    @test FinanceRoutines.bond_yield(100., 100., -0.01, 1., 2) ≈ -0.01
end

@testset "GSW raw rows and daily gaps" begin
    import Dates: Date
    raw = (BETA0=-999., BETA1=0., BETA2=0., BETA3=0., TAU1=1., TAU2=1.)
    @test ismissing(GSWParameters(raw))
    @test ismissing(GSWParameters(DataFrame([raw])[1, :]))
    optional = merge(raw, (BETA0=5., BETA3="-999", TAU2=-999.))
    @test FinanceRoutines.is_three_factor_model(GSWParameters(optional))
    @test gsw_yield(1, GSWParameters(optional)) == 5
    dates = [Date(2020,1,1), Date(2020,1,8), Date(2020,1,15), Date(2020,1,16),
             Date(2020,9,1), Date(2020,9,2)]
    df = DataFrame(date=dates, BETA0=[5.,5.,-999.,5.,5.,5.], BETA1=0., BETA2=0.,
                   BETA3=0., TAU1=1., TAU2=1.)
    gsw_add_yields!(df, 5)
    @test ismissing(df.yield_5y[3])
    gsw_add_returns!(df, 5)
    gsw_add_excess_returns!(df, 5)
    # Seven days are allowed. The flagged row makes the next gap eight days.
    for values in (df.ret_5y_daily, df.excess_ret_5y_daily)
        @test ismissing.(values) == [true, false, true, true, true, false]
    end
    @test df.ret_5y_daily[2] ≈ 0.05 * 7 / 365.25
    @test df.ret_5y_daily[end] ≈ 0.05 / 365.25
end
