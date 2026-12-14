@testset verbose=true "CRSP-Compustat link functions (no WRDS)" begin

    import Dates: Date
    import DataFrames: rename

    # gvkey 1 → permno 10 until 2009, then permno 11; gvkey 2 → permno 20; gvkey 3 has no link
    df_link = DataFrame(
        gvkey     = [1, 1, 2],
        permno    = [10, 11, 20],
        lpermco   = [100, 100, 200],
        linkdt    = [Date(2000, 1, 1), Date(2010, 1, 1), Date(2000, 1, 1)],
        linkenddt = [Date(2009, 12, 31), Date(2099, 12, 31), Date(2099, 12, 31)],
        linkprim  = ["P", "P", "C"],
        liid      = ["01", "01", "01"],
        linktype  = ["LC", "LU", "LC"])

    df_funda = DataFrame(
        gvkey    = [1, 1, 2, 3],
        datadate = [Date(2005, 12, 31), Date(2015, 12, 31), Date(2015, 12, 31), Date(2015, 12, 31)],
        at       = [1.0, 2.0, 3.0, 4.0],
        sale     = [0.5, 0.6, 0.7, 0.8])

    df_msf = DataFrame(
        permno = [10, 11, 20, 99],
        date   = [Date(2005, 6, 30), Date(2015, 6, 30), Date(2015, 6, 30), Date(2015, 6, 30)],
        ret    = [0.01, 0.02, 0.03, 0.04])

    sortfunda(df) = sort(df, [:gvkey, :datadate])
    sortmsf(df) = sort(df, [:permno, :date])

    @testset "add_permno_to_funda" begin
        df = sortfunda(add_permno_to_funda(df_link, df_funda))
        # issue #22: every Compustat column survives, permno is added
        @test names(df) == ["gvkey", "datadate", "at", "sale", "permno"]
        # link valid on datadate picks the right permno; unlinked gvkey 3 is dropped by default
        @test df.permno == [10, 11, 20]
        @test df.at == [1.0, 2.0, 3.0]

        df_all = sortfunda(add_permno_to_funda(df_link, df_funda; keep_unmatched=true))
        @test nrow(df_all) == 4
        @test isequal(df_all.permno, [10, 11, 20, missing])
        @test df_all.sale == df_funda.sale

        df_lv = sortfunda(add_permno_to_funda(df_link, df_funda; link_variables=[:linktype, :linkprim]))
        @test names(df_lv) == ["gvkey", "datadate", "at", "sale", "permno", "linktype", "linkprim"]
        @test df_lv.linktype == ["LC", "LU", "LC"]

        @test_throws ArgumentError add_permno_to_funda(df_link, df_funda; link_variables=[:not_a_column])
        @test_throws ArgumentError add_permno_to_funda(df_link, transform(df_funda, :gvkey => :permno))
    end

    @testset "add_gvkey_to_msf" begin
        empty_linked = add_gvkey_to_msf(df_link, df_msf[1:0, :]; link_variables=[:linktype])
        @test isempty(empty_linked)
        @test propertynames(empty_linked) == [:permno, :date, :ret, :gvkey, :linktype]
        @test eltype(empty_linked.gvkey) == Int
        # default keeps every CRSP row, gvkey missing where no valid link
        df = sortmsf(add_gvkey_to_msf(df_link, df_msf))
        @test names(df) == ["permno", "date", "ret", "gvkey"]
        @test isequal(df.gvkey, [1, 1, 2, missing])
        @test df.ret == df_msf.ret

        df_m = sortmsf(add_gvkey_to_msf(df_link, df_msf; keep_unmatched=false))
        @test df_m.permno == [10, 11, 20]
        @test df_m.gvkey == [1, 1, 2]

        df_lv = sortmsf(add_gvkey_to_msf(df_link, df_msf; link_variables=[:linktype]))
        @test names(df_lv) == ["permno", "date", "ret", "gvkey", "linktype"]
        @test isequal(df_lv.linktype, ["LC", "LU", "LC", missing])

        @test_throws ArgumentError add_gvkey_to_msf(df_link, transform(df_msf, :permno => :gvkey))
    end

    @testset "date column keyword (issue #45)" begin
        df_ref = sortmsf(add_gvkey_to_msf(df_link, df_msf))
        # CIZ output names its date mthcaldt: detected without renaming
        df_ciz = rename(df_msf, :date => :mthcaldt)
        df = sort(add_gvkey_to_msf(df_link, df_ciz), [:permno, :mthcaldt])
        @test names(df) == ["permno", "mthcaldt", "ret", "gvkey"]
        @test isequal(df.gvkey, df_ref.gvkey)
        # daily CIZ (dlycaldt) too, and an explicit column wins
        df_d = add_gvkey_to_msf(df_link, rename(df_msf, :date => :dlycaldt))
        @test "dlycaldt" in names(df_d)
        df_x = sort(add_gvkey_to_msf(df_link, rename(df_msf, :date => :obs_date); date_col=:obs_date),
            [:permno, :obs_date])
        @test isequal(df_x.gvkey, df_ref.gvkey)
        @test_throws ArgumentError add_gvkey_to_msf(df_link, rename(df_msf, :date => :obs_date))

        df_f = sortfunda(add_permno_to_funda(df_link, rename(df_funda, :datadate => :fdate); date_col=:fdate) |>
            x -> rename(x, :fdate => :datadate))
        @test df_f.permno == sortfunda(add_permno_to_funda(df_link, df_funda)).permno
    end

    @testset "Missing dates are unmatched in both directions" begin
        msf = DataFrame(permno=[10, 10], date=[missing, Date(2005,6,30)], ret=[.5, .1])
        out = sort(add_gvkey_to_msf(df_link, msf; link_variables=[:linktype]), :ret)
        @test isequal(out.gvkey, [1, missing])
        @test isequal(out.linktype, ["LC", missing])
        @test isequal(out.date, [Date(2005,6,30), missing])
        @test add_gvkey_to_msf(df_link, msf; keep_unmatched=false).ret == [.1]
        @test ismissing(msf.date[1])
        funda = DataFrame(gvkey=[1, 2], obs_date=[missing, missing])
        dropped = add_permno_to_funda(df_link, funda; date_col=:obs_date)
        @test isempty(dropped) && propertynames(dropped) == [:gvkey, :obs_date, :permno]
        kept = add_permno_to_funda(df_link, funda; date_col=:obs_date,
            keep_unmatched=true, link_variables=[:linktype])
        @test kept.gvkey == [1, 2]
        @test all(ismissing, kept.permno) && all(ismissing, kept.linktype)
        legacy = @test_deprecated link_MSF(df_link, msf)
        @test isequal(sort(legacy, :ret).datey, [2005, missing])
    end

    @testset "deprecated link_Funda / link_MSF" begin
        df_old = @test_deprecated link_Funda(df_link, df_funda)
        @test sortfunda(df_old) == sortfunda(add_permno_to_funda(df_link, df_funda))
        df_old = @test_deprecated link_Funda(df_link, df_funda, [:linktype])
        @test sortfunda(df_old) == sortfunda(add_permno_to_funda(df_link, df_funda; link_variables=[:linktype]))

        # link_MSF keeps its old extra :datey column
        df_old = sortmsf(@test_deprecated link_MSF(df_link, df_msf; variables=[:linktype]))
        @test df_old.datey == [2005, 2015, 2015, 2015]
        @test isequal(select(df_old, Not(:datey)),
            sortmsf(add_gvkey_to_msf(df_link, df_msf; link_variables=[:linktype])))
    end

end
