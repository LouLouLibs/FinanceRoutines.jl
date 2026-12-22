# Make the images of the README (docs/images/), from real output. Run from the repository root:
#
#   julia --project=docs docs/scripts/readme_images.jl
#
# It downloads the Fama-French factors and the GSW curve (no WRDS).

using FinanceRoutines, DataFrames, Dates, PeriodicalDates
include(joinpath(@__DIR__, "..", "figtheme.jl"))

const IMAGES = joinpath(@__DIR__, "..", "images")
mkpath(IMAGES)

# --- terminal card: `import_FF3()` ---------------------------------------------------------------
# GitHub's palette for dark terminals, as in the BazerData.jl README
const TERM = (bg = "#0d1117", border = "#30363d", text = "#f0f6fc", prompt = "#7ee787",
              rule = "#d29922", rowid = "#56d4dd", muted = "#8b949e", number = "#fdb374")

xml(s) = replace(s, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")

function terminal_card(command, output_lines; file, alt, char_w = 9.0, line_h = 22, font = 15)
    width = round(Int, 2 * 26 + char_w * maximum(length, [command; output_lines]) + 8)
    height = 66 + 14 + line_h * length(output_lines) + 18
    out = IOBuffer()
    println(out, """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $width $height" width="$width" height="$height" role="img" aria-label="$(xml(alt))">""")
    println(out, """<rect x=".5" y=".5" width="$(width-1)" height="$(height-1)" rx="10" fill="$(TERM.bg)" stroke="$(TERM.border)"/>""")
    println(out, """<circle cx="24" cy="21" r="6" fill="#cb3c33"/><circle cx="44" cy="21" r="6" fill="#389826"/><circle cx="64" cy="21" r="6" fill="#9558b2"/>""")
    println(out, """<g font-family="ui-monospace,SFMono-Regular,Menlo,Consolas,'DejaVu Sans Mono',monospace" font-size="$font" xml:space="preserve">""")
    # one <text> per run of non-blank characters, placed at its column: keeps the alignment even
    # where the font lacks a glyph (⋮, box drawing) and falls back to a wider one
    function text(col, y, s, color; bold = false)
        buf = ""
        for m in eachmatch(r"\S+", s)
            x = 26 + char_w * (col + length(s[1:prevind(s, m.offset)]))
            buf *= """<text x="$(round(x; digits=1))" y="$y" textLength="$(round(char_w * length(m.match); digits=1))" fill="$color"$(bold ? " font-weight=\"700\"" : "")>$(xml(m.match))</text>\n"""
        end
        return buf
    end
    print(out, text(0, 66, "julia>", TERM.prompt; bold = true))
    print(out, text(7, 66, command, TERM.text))
    for (i, line) in enumerate(output_lines)
        y = 66 + 14 + line_h * i
        if occursin('─', line)                      # the rule under the header
            print(out, text(0, y, line, TERM.rule))
        elseif occursin('│', line)
            left, right = split(line, '│'; limit = 2)
            header = i == 2
            print(out, text(0, y, left, header ? TERM.prompt : TERM.rowid; bold = true))
            print(out, text(length(left), y, "│", TERM.rule))
            print(out, text(length(left) + 1, y, right, header ? TERM.prompt : TERM.text; bold = header))
        else                                        # "1204×5 DataFrame", "rows omitted"
            print(out, text(0, y, line, TERM.muted))
        end
    end
    println(out, "</g>\n</svg>")
    write(file, String(take!(out)))
end

ff = import_FF3()
io = IOBuffer()
show(IOContext(io, :displaysize => (15, 80), :limit => true), ff; eltypes = false, summary = true)
lines = rstrip.(split(String(take!(io)), '\n'))
terminal_card("ff = import_FF3()", lines; file = joinpath(IMAGES, "import_ff3.svg"),
    alt = "import_FF3() returns the monthly Fama-French factors as a DataFrame, from July 1926")
println.(lines)
println("wrote docs/images/import_ff3.svg")

# --- figure: Treasury yields since 1961 ----------------------------------------------------------
# Uses the plotting code of the yield curve guide (its hidden setup block), so both stay the same.
page = read(joinpath(@__DIR__, "..", "src", "man", "yield_curve_gsw.md"), String)
setup = match(r"```@setup gsw\n(.*?)\n```"s, page).captures[1]
include_string(Main, replace(setup, r"^include\(.*figtheme.jl\"\)\)$"m => ""))

published = [:SVENY01, :SVENY05, :SVENY10, :SVENY30]
gsw = import_gsw_parameters(additional_variables = published)
gsw.month = MonthlyDate.(gsw.date)
monthend = combine(groupby(dropmissing(gsw, :BETA0), :month), last)
filter!(row -> row.month < MonthlyDate(today()), monthend)
gsw_add_yields!(monthend, [1, 5, 10, 30])
for (k, p) in zip((1, 5, 10, 30), published)            # plot only what the Fed publishes
    col = Symbol("yield_$(k)y")
    monthend[!, col] = ifelse.(ismissing.(monthend[!, p]), missing, monthend[!, col])
end
cd(() -> plot_yields(monthend), IMAGES)
println("wrote docs/images/gsw_yields_{light,dark}.svg")
