@testset "Importing Fama-French factors from Ken French library" begin

        import Dates

        df_FF3_annual = FinanceRoutines.import_FF3(frequency=:annual)
        @test names(df_FF3_annual) == ["datey", "mktrf", "smb", "hml",  "rf"]
        @test nrow(df_FF3_annual) >= Dates.year(Dates.today() - Dates.Month(1)) - 1926 - 1
        # issue #48: annual year is an Int (not a padded string), consecutive from 1927
        @test eltype(df_FF3_annual.datey) == Int
        @test df_FF3_annual.datey[1] == 1927
        @test all(diff(df_FF3_annual.datey) .== 1)

        df_FF3_monthly = FinanceRoutines.import_FF3(frequency=:monthly);
        @test names(df_FF3_monthly) == ["datem", "mktrf", "smb", "hml",  "rf"]
        @test nrow(df_FF3_monthly) >= (Dates.year(Dates.today()) - 1926 - 1) * 12

        df_FF3_daily = FinanceRoutines.import_FF3(frequency=:daily);
        @test names(df_FF3_daily) == ["date", "mktrf", "smb", "hml",  "rf"]
        @test nrow(df_FF3_daily) >= 25_900 & nrow(df_FF3_daily) <= 26_500
    


        # offline: unknown frequency fails before downloading; a file without an annual section
        @test_throws ErrorException FinanceRoutines._import_ff_factors(:weekly, "", "", nothing;
            col_names_monthly = [], col_names_annual = [], col_names_daily = [])
        @test_throws ErrorException FinanceRoutines._parse_ff_annual(IOBuffer("header\n199001,1,2,3,4\n"))

end
