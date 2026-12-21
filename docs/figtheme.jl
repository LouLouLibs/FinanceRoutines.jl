# Figures for the documentation: one look for every chart, in a light and a dark version.
#
# A page's hidden setup block includes this file; `figure` saves both versions next to the page
# and returns the markup that shows the one matching the reader's theme (CSS in
# docs/src/.vitepress/theme/style.css).
#
# Colors: a categorical palette checked for color-vision deficiency, stepped separately for the
# light (#ffffff) and dark (#1b1b1f) VitePress surfaces. Every light-mode color has at least 3:1
# contrast on white (5:1 or more for the first four); lines still carry direct labels.

using CairoMakie, Dates

const FIG_SERIES = (
    light = ["#205fa7", "#b44414", "#007559", "#906000", "#ab3973", "#514b98"],
    dark  = ["#338ced", "#e76624", "#00a888", "#d28e05", "#e24d8b", "#0aac23"],
)
const FIG_INK = (
    light = (text = "#3c3c43", muted = "#67676c", grid = "#e8e8ea", shade = "#ececee", surface = "#ffffff"),
    dark  = (text = "#dfdfd6", muted = "#98989f", grid = "#2c2c30", shade = "#26262b", surface = "#1b1b1f"),
)

# NBER business cycle peaks and troughs (months), https://www.nber.org/research/data/us-business-cycle-expansions-and-contractions
const NBER_RECESSIONS = [
    (Date(1926, 10), Date(1927, 11)), (Date(1929, 8), Date(1933, 3)), (Date(1937, 5), Date(1938, 6)),
    (Date(1945, 2), Date(1945, 10)), (Date(1948, 11), Date(1949, 10)), (Date(1953, 7), Date(1954, 5)),
    (Date(1957, 8), Date(1958, 4)), (Date(1960, 4), Date(1961, 2)), (Date(1969, 12), Date(1970, 11)),
    (Date(1973, 11), Date(1975, 3)), (Date(1980, 1), Date(1980, 7)), (Date(1981, 7), Date(1982, 11)),
    (Date(1990, 7), Date(1991, 3)), (Date(2001, 3), Date(2001, 11)), (Date(2007, 12), Date(2009, 6)),
    (Date(2020, 2), Date(2020, 4)),
]

"Decimal year of a date, for time axes (mid-month for month-end data is close enough)."
decimal_year(d::Date) = year(d) + (dayofyear(d) - 0.5) / daysinyear(d)

function fig_theme(mode::Symbol)
    ink = FIG_INK[mode]
    Theme(
        fontsize = 13,
        backgroundcolor = :transparent,
        textcolor = ink.text,
        palette = (color = FIG_SERIES[mode],),
        Axis = (
            backgroundcolor = :transparent,
            xgridvisible = false,
            ygridcolor = ink.grid,
            ygridwidth = 1,
            leftspinevisible = false, rightspinevisible = false, topspinevisible = false,
            bottomspinecolor = ink.muted,
            xtickcolor = ink.muted, ytickcolor = ink.muted, yticksize = 0,
            xticklabelcolor = ink.muted, yticklabelcolor = ink.muted,
            xlabelcolor = ink.muted, ylabelcolor = ink.muted,
            titlealign = :left, titlesize = 15, titlefont = :bold, titlecolor = ink.text,
            subtitlecolor = ink.muted, subtitlesize = 12,
        ),
        Lines = (linewidth = 2,),
        Legend = (framevisible = false, labelcolor = ink.text, bgcolor = :transparent),
    )
end

"Shade the NBER recessions between `from` and `to` (decimal years) on `ax`."
function shade_recessions!(ax, mode; from = -Inf, to = Inf)
    for (a, b) in NBER_RECESSIONS
        x0, x1 = decimal_year(a), decimal_year(b) + 1 / 12
        x1 < from || x0 > to || vspan!(ax, max(x0, from), min(x1, to); color = FIG_INK[mode].shade)
    end
end

"""
    end_labels!(ax, x, ys, labels, colors; gap = 0.045, log = false)

Label each line at its last point (direct labels: identity never rests on color alone). Labels
closer than `gap` (a share of the y range; of log10 range with `log = true`) are pushed apart.
"""
function end_labels!(ax, x, ys, labels, colors; gap = 0.045, log = false)
    t(v) = log ? log10(v) : v
    ends = [(x[findlast(!ismissing, y)], t(y[findlast(!ismissing, y)])) for y in ys]
    vals = [t(v) for y in ys for v in skipmissing(y) if !log || v > 0]
    step = gap * (maximum(vals) - minimum(vals))
    order = sortperm([e[2] for e in ends])
    pos = [e[2] for e in ends]
    for k in 2:length(order)  # push up from the bottom
        i, j = order[k], order[k-1]
        pos[i] = max(pos[i], pos[j] + step)
    end
    # a label moved away from the end of its line gets a short leader line back to it
    dx = 0.012 * (maximum(x) - minimum(x))
    for i in eachindex(ys)
        y_end = log ? 10^ends[i][2] : ends[i][2]
        y = log ? 10^pos[i] : pos[i]
        moved = abs(pos[i] - ends[i][2]) > step / 4
        moved && lines!(ax, [ends[i][1], ends[i][1] + dx], [y_end, y];
                        color = colors[i], linewidth = 0.8)
        text!(ax, ends[i][1] + dx, y; text = labels[i], color = colors[i],
            align = (:left, :center), offset = (3, 0), fontsize = 12, font = :bold)
    end
end

"Year ticks every `step` years on a decimal-year axis."
function year_ticks!(ax, from, to; step = 10)
    ax.xticks = collect(ceil(Int, from / step) * step:step:floor(Int, to))
    ax.xtickformat = vs -> string.(round.(Int, vs))
    return ax
end

"A tick label without a trailing `.0`: 1000.0 -> \"1,000\", 0.5 -> \"0.5\"."
function tick_number(v)
    isinteger(v) || return string(v)
    s = string(Int(v))
    n = length(s)
    return join([s[max(1, i - 2):i] for i in reverse(n:-3:1)], ",")
end

"""
    figure(build, name; alt, caption = "", size = (700, 380))

Draw `build(mode, colors, ink)` for both themes, save `name_light.svg` and `name_dark.svg` next to
the page, and return the Markdown (raw HTML) that shows the one matching the reader's theme.
"""
function figure(build, name; alt, caption = "", size = (700, 380))
    for mode in (:light, :dark)
        with_theme(fig_theme(mode)) do
            fig = Figure(; size = size)
            build(fig, mode, FIG_SERIES[mode], FIG_INK[mode])
            save("$(name)_$(mode).svg", fig)
        end
    end
    cap = isempty(caption) ? "" : "<figcaption>$(caption)</figcaption>"
    return DocFigure("""
        <figure class="fr-figure">
          <img class="fr-light" src="./$(name)_light.svg" alt="$(alt)">
          <img class="fr-dark" src="./$(name)_dark.svg" alt="$(alt)">
          $(cap)
        </figure>
        """)
end

# Shown only as Markdown: DocumenterVitepress writes it into the page as is, so VitePress bundles
# the two SVGs and rewrites their paths for the site's base. (HTML output would be injected at run
# time, and the images would not be part of the site.)
struct DocFigure
    markdown::String
end
Base.show(io::IO, ::MIME"text/markdown", f::DocFigure) = print(io, f.markdown)
Base.show(io::IO, f::DocFigure) = print(io, "DocFigure")

"""
    committed_figure(name, dir; alt, caption = "")

Show a figure made outside the docs build (e.g. from WRDS by `docs/scripts/wrds_figure.jl`) and
committed as `dir/name_light.svg` and `dir/name_dark.svg`, relative to the page. Shows nothing if
the files are not there, so the build does not depend on them.
"""
function committed_figure(name, dir; alt, caption = "", srcdir = joinpath(pkgdir(FinanceRoutines), "docs", "src"))
    files = [joinpath(srcdir, "assets", "$(name)_$(m).svg") for m in ("light", "dark")]
    all(isfile, files) || return nothing
    cap = isempty(caption) ? "" : "<figcaption>$(caption)</figcaption>"
    return DocFigure("""
        <figure class="fr-figure">
          <img class="fr-light" src="$(dir)/$(name)_light.svg" alt="$(alt)">
          <img class="fr-dark" src="$(dir)/$(name)_dark.svg" alt="$(alt)">
          $(cap)
        </figure>
        """)
end
