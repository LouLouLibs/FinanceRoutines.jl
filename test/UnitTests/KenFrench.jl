@testset "Importing Fama-French factors from Ken French library" begin

        import Dates

    if run_network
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
        @test 25_900 <= nrow(df_FF3_daily) <= 26_500
    end


        # offline: unknown frequency fails before downloading; a file without an annual section
        @test_throws ArgumentError FinanceRoutines._import_ff_factors(:weekly, "", "", nothing;
            col_names_monthly = [], col_names_annual = [], col_names_daily = [])
        @test_throws ErrorException FinanceRoutines._parse_ff_annual(IOBuffer("header\n199001,1,2,3,4\n"))


        # offline: read zips already on disk (path), laid out like the data library's files
        ZipFile = FinanceRoutines.ZipFile
        function ff_zip(text)
            path = tempname() * ".zip"
            w = ZipFile.Writer(path); f = ZipFile.addfile(w, "F-F_Research_Data_Factors.csv")
            write(f, text); close(w)
            return path
        end
        monthly_annual = ff_zip("""
        This file was created using the 202611 CRSP database.

        ,Mkt-RF,SMB,HML,RF
        192607,    2.89,   -2.55,   -2.39,    0.22
        192608,    2.64,   -1.14,    3.81,    0.25
        192609,    0.38,  -99.99,    0.05,    0.23

         Annual Factors: January-December
        ,Mkt-RF,SMB,HML,RF
          1927,   29.47,   -2.04,   -4.54,    3.12
          1928,   35.39,    4.51,   -6.17,    3.56

        Copyright 2026 Eugene F. Fama and Kenneth R. French
        """)
        daily = ff_zip("""
        This file was created using the 202611 CRSP database.

        ,Mkt-RF,SMB,HML,RF
        19260701,    0.09,   -0.25,   -0.27,    0.01
        19260702,    0.45,   -0.33,   -0.06,    0.01

        Copyright 2026 Eugene F. Fama and Kenneth R. French
        """)
        m = import_FF3(frequency=:monthly, path=monthly_annual)
        @test names(m) == ["datem", "mktrf", "smb", "hml", "rf"]
        @test nrow(m) == 3
        @test m.mktrf[1] == 2.89
        @test ismissing(m.smb[3])                       # -99.99 is French's missing code
        a = import_FF3(frequency=:annual, path=monthly_annual)
        @test a.datey == [1927, 1928] && eltype(a.datey) == Int
        d = import_FF3(frequency=:daily, path=daily)
        @test d.date == [Dates.Date(1926, 7, 1), Dates.Date(1926, 7, 2)]
        @test_throws ArgumentError import_FF3(path=joinpath(tempdir(), "no_such_ff.zip"))
end
