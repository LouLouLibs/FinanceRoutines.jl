@testset verbose=true "WRDS tests ... downloads and build" begin

    import Dates: Date, year, day
    import LibPQ: Connection, execute
    import Tables: columntable

    wrds_conn = FinanceRoutines.open_wrds_pg(
        get(ENV, "WRDS_USERNAME", ""),
        get(ENV, "WRDS_PWD", ""))
    @test typeof(wrds_conn) == Connection

    date_range_test        = (Date("2000-01-01"), Date("2002-01-01"))
    date_range_test_recent = (Date("2025-01-01"), Date("2025-03-01"))
    date_range_test_daily  = (Date("2002-02-01"), Date("2002-02-05"))

    # ----------------------------------------------------------------------------------------- #
    @testset "CRSP MSF" begin
        println("\033[1m\033[32m    → running\033[0m: CRSP MSF")
        df_msf = import_MSF(wrds_conn; date_range = date_range_test);
        build_MSF!(df_msf; clean_cols=true);

        @test minimum(skipmissing(df_msf.date)) >= Date("2000-01-01")
        @test maximum(skipmissing(df_msf.date)) <= Date("2002-01-01")
        @test nrow(df_msf) > 100_000
    end


    # ----------------------------------------------------------------------------------------- #
    @testset "CRSP MSF V2" begin
        println("\033[1m\033[32m    → running\033[0m: CRSP MSF V2")

        # new version CIZ of crsp msf
        @test try
            import_MSF_v2(wrds_conn; date_range = date_range_test_recent, logging_level=:info)
            true
        catch e
            @error e
            false
        end

        df_msf_v2 = import_MSF_v2(wrds_conn; date_range = date_range_test, logging_level=:info)


        # @test subset(df_msf_v2, [:mthcaldt, :mthprcdt] => (x,y) -> isequal.(x, y) ) |> nrow > 0
        @test subset(df_msf_v2, :mthprc => ByRow(x -> !isequal(x, abs(x))) ) |> nrow == 0
        @test subset(df_msf_v2, :mthcap => (x -> isequal.(x, 0) ) ) |> nrow == 0

        @test minimum(skipmissing(df_msf_v2.mthcaldt)) >= Date("2000-01-01")
        @test maximum(skipmissing(df_msf_v2.mthcaldt)) <= Date("2002-01-01")
        @test nrow(df_msf_v2) > 100_000

        # discrepancy in nrow with df_msf_v2 ...

        # -- delisting columns
        @test all(c -> c in names(df_msf_v2),
            ["mthdelflg", "mthretflg", "delret", "delactiontype", "delreasontype"])

        # mthdelflg only ever takes CRSP's six documented values
        @test isempty(setdiff(unique(skipmissing(df_msf_v2.mthdelflg)),
                              ["A","G","M","N","P","V"]))

        # the stkdelists join is 1:1 and must not duplicate rows
        df_nodelist = import_MSF_v2(wrds_conn; date_range = date_range_test, delisting = false)
        @test nrow(df_nodelist) == nrow(df_msf_v2)
        @test !("delret" in names(df_nodelist))
        @test "mthdelflg" in names(df_nodelist)
        @test "datem" in names(df_nodelist)

        # -- delisting adjustment
        build_MSF_v2!(df_msf_v2)

        # untouched wherever CRSP already handled it
        ok = subset(df_msf_v2, :mthret_adj_src => ByRow(==(:crsp)))
        @test all(isequal.(ok.mthret, ok.mthret_adj))

        # permno 87232 delisted 2001-01 with MthDelFlg 'G': mthret is +1.0, delret is -0.684427
        g = subset(df_msf_v2, :permno => ByRow(==(87232)),
                              :mthdelflg => ByRow(isequal("G")))
        @test nrow(g) == 1
        @test g.mthret_adj_src[1] == :delret
        @test !isequal(g.mthret[1], g.mthret_adj[1])
        @test Float64(g.mthret_adj[1]) ≈ -0.368854 atol=1e-5

    end


    # ----------------------------------------------------------------------------------------- #
    @testset "CRSP DSF" begin
        println("\033[1m\033[32m    → running\033[0m: CRSP DSF")
        df_dsf = import_DSF(wrds_conn; date_range = date_range_test_daily)

        @test nrow(df_dsf) > 20_000
        @test size(unique(day.(df_dsf.date)), 1) > 1
        @test all(map(s -> s in names(df_dsf),
            lowercase.(["PERMNO", "DATE", "RET", "PRC", "SHROUT", "VOL"])))
    end


    # ----------------------------------------------------------------------------------------- #
    @testset "CRSP DSF V2" begin
        println("\033[1m\033[32m    → running\033[0m: CRSP DSF V2")
        df_dsf_v2 = import_DSF_v2(wrds_conn; date_range = date_range_test_daily)

        @test nrow(df_dsf_v2) > 20_000
        @test size(unique(day.(df_dsf_v2.dlycaldt)), 1) > 1
        @test all(map(s -> s in names(df_dsf_v2),
            lowercase.(["PERMNO", "DLYCALDT", "DLYRET", "DLYPRC", "DLYVOL", "DLYCAP"])))

        # -- delisting visibility
        @test all(c -> c in names(df_dsf_v2), ["dlydelflg", "dlyretmissflg"])
        @test isempty(setdiff(unique(skipmissing(df_dsf_v2.dlydelflg)), ["Y", "N"]))
        @test all(c -> c in names(df_dsf_v2), ["delret", "delactiontype", "delreasontype"])

        # opt-out drops the event columns but keeps the flag, and does not change row count
        df_nodelist = import_DSF_v2(wrds_conn; date_range = date_range_test_daily,
                                    delisting = false)
        @test nrow(df_nodelist) == nrow(df_dsf_v2)
        @test "dlydelflg" in names(df_nodelist)
        @test !("delret" in names(df_nodelist))
    end



    # ----------------------------------------------------------------------------------------- #
    @testset "Compustat FUNDA" begin
        println("\033[1m\033[32m    → running\033[0m: Compustat FUNDA")
        df_funda = import_Funda(wrds_conn;
            date_range = date_range_test,
            variables=["PPENT", "NAICSH", "NAICS"])
        build_Funda!(df_funda; clean_cols=true)

        # check basic properties of the DataFrame (mainly that it has downloaded)
        @test minimum(skipmissing(df_funda.datey)) >= year(Date("2000-01-01"))
        @test maximum(skipmissing(df_funda.datey)) <= year(Date("2002-01-01"))
        @test nrow(df_funda) > 20_000

        # check that the variables are downloaded and in the dataframe
        @test all(map(s -> s in names(df_funda), lowercase.(["PPENT", "NAICSH"])))

    end


    # ----------------------------------------------------------------------------------------- #
    @testset "CRSP-Compustat LINK" begin
        println("\033[1m\033[32m    → running\033[0m: CRSP-Compustat LINK")

        df_linktable = FinanceRoutines.import_ccm_link(wrds_conn)
        # test on table itself
        @test all(map(s -> s in names(df_linktable),
                  lowercase.(["GVKEY", "LINKPRIM", "LIID", "LINKTYPE", "PERMNO", "LPERMCO",
                              "LINKDT", "LINKENDDT"])))
        @test isempty(setdiff(unique(df_linktable.linktype), ["LU", "LC", "LS"]))
        @test isempty(setdiff(unique(df_linktable.linkprim), ["P", "C"]))

        # test on the linking
        df_msf_v2 = import_MSF_v2(wrds_conn; date_range = date_range_test, logging_level=:info)
        df_msf_v2 = select(df_msf_v2, :permno, :mthcaldt=>:date, :datem, :mthret=>:ret, :mthcap)

        df_funda  =  @p import_Funda(wrds_conn; date_range = date_range_test,
            variables=["PPENT", "NAICSH"]) |>
            build_Funda(__; clean_cols=true)

        # permno onto Compustat: every funda column survives (issue #22)
        df_funda_permno = add_permno_to_funda(df_linktable, df_funda)
        @test issubset(names(df_funda), names(df_funda_permno))
        @test "permno" in names(df_funda_permno)
        @test all(!ismissing, df_funda_permno.permno)
        @test nrow(df_funda_permno) <= nrow(add_permno_to_funda(df_linktable, df_funda; keep_unmatched=true))

        df_msf_v2 = add_gvkey_to_msf(df_linktable, df_msf_v2) # merge gvkey on monthly stock file
        transform!(df_msf_v2, :date => ByRow(year) => :datey)
        @test @p df_msf_v2 |> unique(__, [:permno, :gvkey]) |>
            groupby(__, :permno) |> combine(__, nrow) |> __.nrow |> unique |>
            all( .<=(2) )

        df_ccm = innerjoin(df_msf_v2, df_funda, on = [:gvkey, :datey], matchmissing=:notequal)
        @test @p df_msf_v2 |> unique(__, [:permno, :gvkey, :date, :datey]) |>
            groupby(__, [:permno, :datey]) |> combine(__, nrow) |> __.nrow |> unique |>
            all( .<=(12) )

        @test all(map(s -> s in names(df_ccm), lowercase.(["PPENT", "NAICSH"])))

    end




end
