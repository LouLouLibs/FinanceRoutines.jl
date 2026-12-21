@testset "Z.1 Financial Accounts" begin

    import Dates: Date
    import DataFrames: metadata
    import PeriodicalDates: QuarterlyDate
    ZipFile = FinanceRoutines.ZipFile

    fixtures = joinpath(@__DIR__, "..", "fixtures", "z1")
    new_zip = joinpath(fixtures, "z1_20261210_excerpt.zip")   # layout from June 2026 on
    old_zip = joinpath(fixtures, "z1_20260319_excerpt.zip")   # earlier layout

    # write a synthetic release: table => (csv text, dictionary text)
    function synthetic_zip(tables::Dict)
        path = tempname() * ".zip"
        w = ZipFile.Writer(path)
        for (name, (csv, dict)) in tables
            f = ZipFile.addfile(w, "csv/$name.csv"); write(f, csv)
            f = ZipFile.addfile(w, "data_dictionary/$name.txt"); write(f, dict)
        end
        close(w)
        return path
    end
    dict_row(code, desc; units="Millions of dollars; amounts outstanding end of period, not seasonally adjusted",
        line=1) = "$code\t$desc\tLine $line\tT.1 Test table\t$units"

    z1 = z1_release(new_zip)
    z1_old = z1_release(old_zip)

    @testset "Reading a release" begin
        @test z1 isa Z1Release
        @test z1.reference_quarter == QuarterlyDate(2026, 3)
        @test z1_old.reference_quarter == QuarterlyDate(2025, 4)
        @test z1.release === nothing                      # a local file
        @test occursin("data through 2026-Q3", sprint(show, z1))
        @test_throws ArgumentError z1_release(joinpath(fixtures, "no_such_file.zip"))
        @test_throws ArgumentError z1_release(:latest)
        # not a zip at all
        bad = tempname(); write(bad, "<html>Not found</html>")
        @test_throws ErrorException z1_release(bad)
        rm(bad)
    end

    @testset "Values as published" begin
        df = import_Z1(z1, "FL152090005")
        @test names(df) == ["series", "name", "dateq", "value"]
        @test eltype(df.dateq) == QuarterlyDate
        @test eltype(df.value) == Union{Missing, Float64}
        @test all(df.series .== "FL152090005.Q")
        @test df.value[df.dateq .== QuarterlyDate(2026, 3)] == [196262455.0]
        @test issorted(df.dateq)
        # quarterly data start with fourth quarters only, every quarter from 1952
        @test df.dateq[1:8] == [QuarterlyDate.(1945:1951, 4); QuarterlyDate(1952, 1)]

        # -999 and -9999 are real values, not missing codes; ND is missing
        q = import_Z1(z1, "FU714010005"; date_range=(Date(2013, 1, 1), Date(2013, 3, 31)))
        @test q.value == [-999.0]
        q = import_Z1(z1, "FU654091203"; date_range=(Date(2004, 4, 1), Date(2004, 6, 30)))
        @test q.value == [-9999.0]
        @test any(ismissing, import_Z1(z1, "FU714010005").value)

        # transactions: unadjusted quarterly amount vs seasonally adjusted annual rate
        @test last(import_Z1(z1, "FU103164105").value) == -136954.0
        @test last(import_Z1(z1, "FA103164105").value) == -547816.0
    end

    @testset "Frequencies" begin
        a = import_Z1(z1, "FU103164105.A")
        @test names(a) == ["series", "name", "datey", "value"]
        @test eltype(a.datey) == Int
        @test a.series[1] == "FU103164105.A"
        @test isequal(import_Z1(z1, "FU103164105"; frequency=:annual), a)
        # one frequency per call
        @test_throws ArgumentError import_Z1(z1, ["FU103164105.A", "FU103164105.Q"])
        @test_throws ArgumentError import_Z1(z1, "FU103164105.A"; frequency=:quarterly)
        @test_throws ArgumentError import_Z1(z1, "FU103164105"; frequency=:monthly)
        # a frequency the series does not have: the error names the one it has
        err = try import_Z1(z1, "FL664090005.A"); nothing catch e; e end
        @test err isa ArgumentError && occursin("quarterly frequency only", err.msg)
    end

    @testset "Codes, names and formats" begin
        @test isequal(import_Z1(z1, "fl152090005.q"), import_Z1(z1, "FL152090005"))
        @test_throws ArgumentError import_Z1(z1, "152090005")
        @test_throws ArgumentError import_Z1(z1, "FL15209000")
        @test_throws ArgumentError import_Z1(z1, String[])
        # an unknown code: error that points to z1_search and the code changes
        err = try import_Z1(z1, "FL999999995"); nothing catch e; e end
        @test err isa ArgumentError && occursin("z1_search", err.msg) && occursin("code_changes", err.msg)
        @test_logs (:warn,) match_mode=:any begin
            df = import_Z1(z1, ["FL152090005", "FL999999995"]; allow_missing=true)
            @test unique(df.series) == ["FL152090005.Q"]
        end

        w = import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"]; format=:wide)
        @test names(w) == ["dateq", "net_worth", "equities"]
        l = import_Z1(z1, [:net_worth => "FL152090005", :equities => "LM153064105"])
        @test unique(l.name) == ["net_worth", "equities"]
        # long and wide hold the same observations
        for n in ("net_worth", "equities")
            sub = l[l.name .== n, :]
            @test isequal(w[indexin(sub.dateq, w.dateq), n], sub.value)
        end
        # names must be unique and must not clash with the date column
        @test_throws ArgumentError import_Z1(z1, [:a => "FL152090005", :a => "LM153064105"])
        @test_throws ArgumentError import_Z1(z1, [:dateq => "FL152090005"]; format=:wide)
        @test_throws ArgumentError import_Z1(z1, "FL152090005"; format=:tidy)

        r = import_Z1(z1, "FL152090005"; date_range=(Date(2020, 1, 1), Date(2020, 12, 31)))
        @test r.dateq == QuarterlyDate.(2020, 1:4)
        # a reversed range is swapped with a warning, as everywhere in the package
        rev = @test_logs (:warn, r"Start date after end date") import_Z1(z1, "FL152090005";
            date_range=(Date(2020, 12, 31), Date(2020, 1, 1)))
        @test rev.dateq == QuarterlyDate.(2020, 1:4)

        md = metadata(w)
        @test md["release"] == "local file"
        @test md["reference_quarter"] == "2026-Q3"
        @test md["source"] == new_zip
    end

    @testset "Series in several tables" begin
        # LM893064105 appears twice in the same table (repeated column)
        @test count(==("LM893064105.Q"), z1.dictionary.series) == 2
        @test nrow(import_Z1(z1, "LM893064105")) == 306
        # FL152090005.A: table b101h starts in 1945, table s2a in 1960; both are combined
        a = import_Z1(z1_old, "FL152090005.A")
        @test first(a.datey) == 1945
        @test last(a.datey) == 2025
        @test allunique(a.datey)
    end

    @testset "Old layout" begin
        # all_sectors_levels_q headers lack the ".Q" suffix; the dictionary supplies it
        @test "FL144090005.Q" in z1_old.dictionary.series
        q = import_Z1(z1_old, "FL154090005")
        @test last(q.dateq) == QuarterlyDate(2025, 4)
        @test length(unique(z1_old.dictionary.table[z1_old.dictionary.series .== "FL154090005.Q"])) == 2
    end

    @testset "Metadata and search" begin
        meta = z1_metadata(z1)
        @test allunique(meta.series)
        row = only(eachrow(meta[meta.series .== "FL152090005.Q", :]))
        @test row.prefix == "FL"
        @test row.sector_code == "15"
        @test row.instrument_code == "20900"
        @test row.frequency == :quarterly
        @test row.unit == "millions of dollars"
        @test row.scale == 1e6
        @test row.measure == "level"
        @test row.seasonally_adjusted == false
        # some FL series are percentages: the unit string decides, not the prefix
        pct = only(eachrow(meta[meta.series .== "FL152090006.Q", :]))
        @test pct.unit == "percent"
        fa = only(eachrow(meta[meta.series .== "FA103164105.Q", :]))
        @test fa.annual_rate == true && fa.seasonally_adjusted == true
        # the dictionary row with an extra tab is read correctly
        odd = only(eachrow(meta[meta.series .== "FL623064163.Q", :]))
        @test odd.unit == "millions of dollars"
        @test occursin("Line 30", only(odd.tables))
        @test length(only(eachrow(meta[meta.series .== "LM893064105.Q", :])).tables) == 2

        s = z1_search(z1, "BROKERS AND DEALERS")
        @test Set(s.series) == Set(["FL664090005.Q", "FL664190005.Q", "LM663064105.Q"])
        @test z1_search(z1, "corporate equities"; prefix="FL").prefix |> unique == ["FL"]
        @test nrow(z1_search(z1, r"^Households.*net worth$")) == 1
        @test all(==(:annual), z1_search(z1, "corporate"; frequency=:annual).frequency)
    end

    @testset "Curated sets" begin
        sets = z1_curated_sets()
        @test Set(sets.set) == Set([:household_balance_sheet, :nonfinancial_corporate_balance_sheet,
            :corporate_equity_holdings_by_sector])
        @test all(c -> !isnothing(match(r"^[A-Z]{2}\d{9}$", c)), sets.code)
        @test_throws ArgumentError z1_curated_set(:no_such_set)
        s = z1_curated_set(:household_balance_sheet)
        push!(s, :x => "FL152090006")
        @test length(z1_curated_set(:household_balance_sheet)) == 6    # a fresh copy each time

        hh = import_Z1(z1, :household_balance_sheet; format=:wide)
        @test names(hh) == ["dateq", "total_assets", "nonfinancial_assets", "financial_assets",
            "corporate_equities", "liabilities", "net_worth"]
        # balance sheet identity: assets - liabilities = net worth
        r = hh[hh.dateq .== QuarterlyDate(2026, 3), :]
        @test r.total_assets[1] - r.liabilities[1] ≈ r.net_worth[1]

        # the holders of corporate equities sum to the total in every quarter
        eq = import_Z1(z1, :corporate_equity_holdings_by_sector; format=:wide)
        holders = setdiff(names(eq), ["dateq", "total"])
        @test length(holders) == 22
        @test all(eachrow(eq)) do row
            ismissing(row.total) || sum(skipmissing(row[holders])) == row.total
        end
        @test eq.total[end] == 124960319.0

        # four holders are new in 2026; older releases need allow_missing
        @test_throws ArgumentError import_Z1(z1_old, :corporate_equity_holdings_by_sector)

        # the published equity share matches its components (within rounding)
        sh = import_Z1(z1, [:eq => "LM153064475", :fa => "FL154090005", :share => "FL153064486"]; format=:wide)
        r = sh[end, :]
        @test isapprox(100 * r.eq / r.fa, r.share; atol=1e-4)
    end

    @testset "Strict parsing (synthetic releases)" begin
        ok_dict = dict_row("FL100000005.Q", "Test sector; asset")
        # header and dictionary disagree
        p = synthetic_zip(Dict("T1" => ("date,FL100000015.Q\n2026:Q1,1\n", ok_dict)))
        @test_throws ErrorException z1_release(p)
        # more columns than dictionary rows
        p = synthetic_zip(Dict("T1" => ("date,FL100000005.Q,FL100000015.Q\n2026:Q1,1,2\n", ok_dict)))
        @test_throws ErrorException z1_release(p)
        # an unexpected token in the data
        p = synthetic_zip(Dict("T1" => ("date,FL100000005.Q\n2026:Q1,n.a.\n", ok_dict)))
        @test_throws ErrorException import_Z1(z1_release(p), "FL100000005")
        # the same series disagrees across two tables
        p = synthetic_zip(Dict(
            "T1" => ("date,FL100000005.Q\n2026:Q1,1\n2026:Q2,2\n", ok_dict),
            "T2" => ("date,FL100000005.Q\n2026:Q2,3\n", ok_dict)))
        @test_throws ErrorException import_Z1(z1_release(p), "FL100000005")
        # ... but missing in one table and present in the other is fine
        p = synthetic_zip(Dict(
            "T1" => ("date,FL100000005.Q\n2026:Q1,1\n2026:Q2,ND\n", ok_dict),
            "T2" => ("date,FL100000005.Q\n2026:Q2,3\n", ok_dict)))
        @test import_Z1(z1_release(p), "FL100000005").value == [1.0, 3.0]
        # an unknown unit string leaves the unit columns missing, with a warning
        p = synthetic_zip(Dict("T1" => ("date,FL100000005.Q\n2026:Q1,1\n",
            dict_row("FL100000005.Q", "Test sector; asset"; units="Billions of euros"))))
        meta = @test_logs (:warn,) z1_metadata(z1_release(p))
        @test ismissing(only(meta.unit))
    end

    @testset "Shared downloader" begin
        url = "file://" * abspath(new_zip)
        check = FinanceRoutines._check_zip(["csv/", "data_dictionary/"])
        dir = mktempdir()
        dest = joinpath(dir, "sub", "z1.zip")
        @test FinanceRoutines._fetch(url; path=dest, check=check) == dest
        @test isfile(dest)
        # an existing file is reused, unless refresh=true
        write(dest, "stale")
        @test read(FinanceRoutines._fetch(url; path=dest), String) == "stale"
        FinanceRoutines._fetch(url; path=dest, refresh=true, check=check)
        @test filesize(dest) == filesize(new_zip)
        # a file that fails the check is not kept
        html = joinpath(dir, "page.html"); write(html, "<html>Not found</html>")
        bad_dest = joinpath(dir, "bad.zip")
        @test_throws ErrorException FinanceRoutines._fetch("file://" * html; path=bad_dest, check=check)
        @test !isfile(bad_dest)
        # a failed request keeps the URL in the message
        err = try FinanceRoutines._fetch("file://" * joinpath(dir, "absent.zip")); nothing catch e; e end
        @test err isa ErrorException && occursin("absent.zip", err.msg)
    end

    # Live: the current release from the Fed (skipped with FINANCEROUTINES_TEST_NETWORK=false)
    if run_network
        @testset "Current release (network)" begin
            dir = mktempdir()
            live = z1_release(; dir=dir)
            @test live.release === :current
            @test !isnothing(live.reference_quarter)
            @test isfile(live.saved_path)
            @test nrow(z1_metadata(live)) > 5000
            hh = import_Z1(live, :household_balance_sheet; format=:wide)
            @test nrow(hh) > 250
            @test all(n -> n in names(hh), ["total_assets", "net_worth"])
            # the saved copy reads offline and matches
            @test isequal(import_Z1(z1_release(live.saved_path), :household_balance_sheet; format=:wide), hh)
        end
    end
end
