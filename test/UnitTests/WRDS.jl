@testset verbose=true "WRDS tests ... downloads and build" begin

    import Dates: Date, year, month, day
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

        # issue #40: NYSE/AMEX/NASDAQ only (no halted, suspended or off-exchange months)
        @test all(in((1, 2, 3)), df_msf.exchcd)
        # msenames and msedelist joins do not duplicate rows; the output is sorted
        @test nrow(unique(df_msf, [:permno, :date])) == nrow(df_msf)
        @test issorted(df_msf, [:permno, :date])
        # issue #52: NUMERIC arrives as Float64, identifiers as Int
        @test eltype(df_msf.ret) <: Union{Missing, Float64}
        @test eltype(df_msf.permno) <: Union{Missing, Int}
        # issue #38: delisting returns compound with the trading return
        d = subset(df_msf, :dlret => ByRow(!ismissing), :ret => ByRow(!ismissing))
        @test nrow(d) > 0
        @test all(isapprox.(d.ret_adj, (1 .+ d.ret) .* (1 .+ d.dlret) .- 1))

        # issue #39: extra variables in any case, from msf or msenames
        df_vars = import_MSF(wrds_conn; date_range = date_range_test, variables = ["CFACPR", "shrcd"])
        @test all(c -> c in names(df_vars), ["cfacpr", "shrcd"])
        @test eltype(df_vars.naics) == Union{Missing, String}
        @test all(in((10, 11)), df_vars.shrcd)
        @test nrow(df_vars) == nrow(df_msf)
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

        @test nrow(unique(df_msf_v2, [:permno, :mthcaldt])) == nrow(df_msf_v2)
        @test eltype(df_msf_v2.mthret) <: Union{Missing, Float64}     # issue #52

        # issue #39: extra variables in any case, from msf_v2 or stksecurityinfohist
        df_vars = import_MSF_v2(wrds_conn; date_range = date_range_test,
            variables = ["MTHVOL", "hdrcusip", "IssuerNm"], delisting = false)
        @test all(c -> c in names(df_vars), ["mthvol", "hdrcusip", "issuernm"])
        @test nrow(df_vars) == nrow(df_msf_v2)

        # issue #50: the universe filter can be turned off
        df_all = import_MSF_v2(wrds_conn; date_range = date_range_test_recent,
            delisting = false, common_stock_only = false)
        df_common = import_MSF_v2(wrds_conn; date_range = date_range_test_recent, delisting = false)
        @test nrow(df_all) > nrow(df_common)
        @test issubset(Set(zip(df_common.permno, df_common.mthcaldt)),
                       Set(zip(df_all.permno, df_all.mthcaldt)))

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

        @test nrow(df_dsf_v2) > 15_000     # common stocks only (16,785 rows in Dec 2026)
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

        # sorted, one row per permno-day, NUMERIC as Float64 (issues #52, #54)
        @test issorted(df_dsf_v2, [:permno, :dlycaldt])
        @test nrow(unique(df_dsf_v2, [:permno, :dlycaldt])) == nrow(df_dsf_v2)
        @test eltype(df_dsf_v2.dlyret) <: Union{Missing, Float64}

        # issue #54: a download split into many permno chunks gives the same table
        df_chunked = import_DSF_v2(wrds_conn; date_range = date_range_test_daily, rows_per_chunk = 5_000)
        @test isequal(df_chunked, df_dsf_v2)

        # issue #50: common stocks only by default, same universe as import_MSF_v2
        df_all = import_DSF_v2(wrds_conn; date_range = date_range_test_daily,
            delisting = false, common_stock_only = false)
        @test nrow(df_all) > nrow(df_nodelist)
        @test issubset(Set(zip(df_nodelist.permno, df_nodelist.dlycaldt)),
                       Set(zip(df_all.permno, df_all.dlycaldt)))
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

        # issue #55: the currency filter runs in SQL (USD or missing kept)
        df_raw = import_Funda(wrds_conn; date_range = date_range_test)
        @test all(x -> ismissing(x) || x == "USD", df_raw.curcd)
        @test eltype(df_raw.at) <: Union{Missing, Float64}      # issue #52
        df_nofilter = import_Funda(wrds_conn; date_range = date_range_test, filter_variables = nothing)
        @test nrow(df_nofilter) > nrow(df_raw)
        @test !("curcd" in names(df_nofilter))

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

        transform!(df_msf_v2, :date => ByRow(d -> year(d) - (month(d) < 7)) => :link_year)
        transform!(df_funda, :datadate => ByRow(d -> year(d) + 1) => :link_year)
        df_ccm = innerjoin(df_msf_v2, df_funda, on=[:gvkey, :link_year],
            matchmissing=:notequal, makeunique=true, validate=(false, true))
        @test nrow(df_ccm) > 0
        @test nrow(unique(df_ccm, [:permno, :date, :gvkey])) == nrow(df_ccm)
        @test all(Date(year(r.datadate) + 1, 7, 1) <= r.date < Date(year(r.datadate) + 2, 7, 1)
                  for r in eachrow(df_ccm))

        @test all(map(s -> s in names(df_ccm), lowercase.(["PPENT", "NAICSH"])))

    end




end
