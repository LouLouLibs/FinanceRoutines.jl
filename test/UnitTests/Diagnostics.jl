@testset "Data Quality Diagnostics" begin

    import Dates: Date

    # Create test data with known issues
    df = DataFrame(
        permno = [1, 1, 1, 2, 2, 2],
        date = [Date(2020,1,1), Date(2020,2,1), Date(2020,2,1),  # duplicate for permno 1
                Date(2020,1,1), Date(2020,3,1), Date(2020,4,1)],  # gap for permno 2
        ret = [0.05, missing, 0.03, -1.5, 0.02, 150.0],  # suspicious: -1.5, 150.0
        prc = [10.0, 20.0, 20.0, -5.0, 30.0, 40.0]  # negative price
    )
    allowmissing!(df, :ret)

    report = diagnose(df)

    # Basic structure
    @test report[:nrow] == 6
    @test report[:ncol] == 4

    # Missing rates
    @test haskey(report, :missing_rates)
    @test report[:missing_rates][:ret] ≈ 1/6
    @test report[:missing_rates][:permno] == 0.0

    # Duplicates
    @test haskey(report, :duplicate_keys)
    @test report[:duplicate_keys] == 1  # one duplicate (permno=1, date=2020-02-01)

    @test diagnose(df; id_col=:auto)[:duplicate_keys] == 1
    # the default (:auto) finds gvkey as well: Compustat frames get the duplicate check
    report_gvkey = diagnose(rename!(copy(df), :permno => :gvkey))
    @test report_gvkey[:duplicate_keys] == 1
    @test report_gvkey[:columns_checked][:id] == :gvkey

    # the package's own period columns are detected, after the raw date columns
    df_m = select(df, :permno, :date => :datem, :ret, :prc)
    @test diagnose(df_m)[:columns_checked][:date] == :datem
    @test diagnose(df_m)[:duplicate_keys] == 1
    @test diagnose(rename!(copy(df_m), :datem => :dateq))[:columns_checked][:date] == :dateq
    @test diagnose(insertcols!(copy(df_m), :date => df.date))[:columns_checked][:date] == :date

    # Suspicious values
    @test haskey(report, :suspicious_values)
    # impossible (< -100%) and large (> +100%) returns are reported separately (issue #46)
    @test length(report[:suspicious_values]) == 3
    @test any(s -> occursin("1 returns below -100%", s), report[:suspicious_values])
    @test any(s -> occursin("1 returns above +100%", s), report[:suspicious_values])
    @test any(s -> occursin("negative prices", s), report[:suspicious_values])
    @test report[:columns_checked] == Dict(:id => :permno, :date => :date, :ret => :ret, :price => :prc)

    # Test with custom columns / no ret/prc
    report2 = diagnose(df; ret_col=nothing, price_col=nothing)
    @test isempty(report2[:suspicious_values])
    @test isnothing(report2[:columns_checked][:ret])

    # CIZ column names are detected (issue #46): mthcaldt, mthret, mthprc
    df_ciz = DataFrame(permno = df.permno, mthcaldt = df.date, mthret = df.ret, mthprc = df.prc)
    report_ciz = diagnose(df_ciz)
    @test report_ciz[:duplicate_keys] == 1
    @test length(report_ciz[:suspicious_values]) == 3
    @test report_ciz[:columns_checked] ==
        Dict(:id => :permno, :date => :mthcaldt, :ret => :mthret, :price => :mthprc)

    # a column asked for by name but absent is reported, not silently skipped
    @test_logs (:warn, r"ret_col = :retx not found") diagnose(df; ret_col=:retx)

end
