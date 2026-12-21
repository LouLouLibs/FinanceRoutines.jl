# Cut the small Z.1 test fixtures from two real releases.
#
#   julia --project=. test/fixtures/z1/make_fixtures.jl OLD_ZIP NEW_ZIP
#
# OLD_ZIP: the release of 2026-03-19 (old table layout)
#   https://www.federalreserve.gov/releases/z1/20260319/z1_csv_files.zip
# NEW_ZIP: the release of 2026-12-10 (layout introduced in June 2026)
#   https://www.federalreserve.gov/releases/z1/current/z1_csv_files.zip (as of December 2026)
#
# Each fixture keeps a few tables, and in each table only the columns of the listed series, with
# every row and every occurrence of a series (dictionary rows are copied verbatim, so the
# irregularities of the source survive).

using FinanceRoutines
const ZipFile = FinanceRoutines.ZipFile

const NEW_TABLES = Dict(
    "S1M_b"      => ["FL152000005.Q", "LM152010005.Q", "FL154090005.Q", "LM153064105.Q",
                     "FL154190005.Q", "FL152090005.Q", "FL152090006.Q"],
    "S1M_e_b"    => ["FL154090005.Q", "LM153064475.Q", "FL153064486.Q"],
    "F51_1_s"    => ["LM893064105.Q", "LM153064105.Q", "LM103064103.Q", "LM313064105.Q",
                     "LM213064103.Q", "FL713064103.Q", "LM763064103.Q", "FL753064103.Q",
                     "LM513064105.Q", "LM543064105.Q", "LM573064105.Q", "LM343064105.Q",
                     "LM223064145.Q", "LM653064100.Q", "LM553064103.Q", "LM563064100.Q",
                     "LM453064103.Q", "LM463064105.Q", "LM623064105.Q", "LM443064100.Q",
                     "LM663064105.Q", "FL503064105.Q", "LM263064105.Q", "LM103164105.Q"],
    "S11_1_b"    => ["FL102000005.Q", "LM102010005.Q", "FL104090005.Q", "FL104190005.Q",
                     "FL102090005.Q"],
    "F2_1_t_tu"  => ["FU714010005.Q"],                    # -999 in 2013:Q1
    "S124_1_t_tu" => ["FU654091203.Q"],                   # -9999 in 2004:Q2
    "F51_1_t"    => ["FA103164105.Q"],
    "F51_1_t_tu" => ["FU103164105.Q"],
    "S11_1_i_a"  => ["FU103164105.A"],
    "S124_7_f_s" => ["FL623064163.Q"],                    # dictionary row with an extra tab
    "S125s3_s"   => ["FL664090005.Q", "FL664190005.Q"],
)

const OLD_TABLES = Dict(
    "b101h"                => ["FL152090005.A"],          # annual from 1945
    "s2a"                  => ["FL152090005.A"],          # annual from 1960
    "b101"                 => ["FL152090005.Q", "FL154090005.Q"],
    "all_sectors_levels_q" => ["FL154090005.Q", "FL144090005.Q"],   # headers lack ".Q"
)

function cut(src::String, dst::String, tables::Dict)
    entries = Dict{String, String}()
    r = ZipFile.Reader(src)
    for f in r.files
        entries[f.name] = read(f, String)
    end
    close(r)

    w = ZipFile.Writer(dst)
    for (table, keep) in sort!(collect(tables))
        dict_rows = [l for l in split(entries["data_dictionary/$table.txt"], '\n') if !isempty(strip(l))]
        lines = [l for l in split(entries["csv/$table.csv"], '\n') if !isempty(strip(l))]
        codes = [uppercase(strip(first(split(l, '\t')))) for l in dict_rows]
        cols = findall(in(keep), codes)
        missing_codes = setdiff(keep, codes)
        isempty(missing_codes) || error("$table: $(missing_codes) not found")
        csv = join([join(split(l, ',')[[1; cols .+ 1]], ',') for l in lines], '\n') * '\n'
        dict = join(dict_rows[cols], '\n') * '\n'
        f = ZipFile.addfile(w, "csv/$table.csv"; method=ZipFile.Deflate); write(f, csv)
        f = ZipFile.addfile(w, "data_dictionary/$table.txt"; method=ZipFile.Deflate); write(f, dict)
    end
    close(w)
    println("wrote $dst")
end

old_zip, new_zip = ARGS
here = @__DIR__
cut(old_zip, joinpath(here, "z1_20260319_excerpt.zip"), OLD_TABLES)
cut(new_zip, joinpath(here, "z1_20261210_excerpt.zip"), NEW_TABLES)
