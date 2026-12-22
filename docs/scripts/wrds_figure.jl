# Make the CRSP figure of the docs (docs/src/assets/crsp_universe_{light,dark}.svg).
#
# The docs are built without WRDS access, so this figure is made here, by hand, and committed.
# It needs a WRDS account and sends one Duo push. Run it from the repository root:
#
#   julia --project=docs docs/scripts/wrds_figure.jl
#
# It reads WRDS_USERNAME and WRDS_PWD from the environment, or asks for them.
#
# The monthly totals are saved in docs/scripts/crsp_universe.csv (ignored by git). When that file
# exists the figure is redrawn from it without WRDS; delete it to download again. No
# security-level data is kept.

using FinanceRoutines, CSV, DataFrames, Dates, PeriodicalDates
include(joinpath(@__DIR__, "..", "figtheme.jl"))

cache = joinpath(@__DIR__, "crsp_universe.csv")
if isfile(cache)
    universe = CSV.read(cache, DataFrame)
    universe.datem = MonthlyDate.(universe.datem)
else
    user, password = get(ENV, "WRDS_USERNAME", ""), get(ENV, "WRDS_PWD", "")   # empty: prompt
    # one decade per query on a single connection (one Duo push): the full file in one query can
    # stall, and only the monthly totals of each decade are kept
    decades = [(max(Date(y, 1, 1), Date(1925, 12, 1)), min(Date(y + 9, 12, 31), today()))
               for y in 1920:10:year(today())]
    universe = with_wrds_connection(; user, password) do conn
        parts = map(decades) do (from, to)
            msf = import_MSF_v2(conn; date_range = (from, to), common_stock_only = true,
                                delisting = false, logging_level = :info)
            println("$(from) to $(to): $(nrow(msf)) security-months")
            # securities (permnos, not firms) and their total market value, by month
            combine(groupby(msf, :datem),
                :permno => (p -> length(unique(p))) => :securities,
                :mthcap => (c -> sum(skipmissing(c)) / 1e9) => :market_cap_tn)   # $ thousands
        end
        reduce(vcat, parts)
    end
    sort!(universe, :datem)
    filter!(row -> row.datem < MonthlyDate(today()), universe)
    CSV.write(cache, transform(universe, :datem => ByRow(d -> Date(d)) => :datem))
end
println(first(universe, 2), "\n", last(universe, 2))

made = Dates.format(today(), "u yyyy")
first_month, last_month = (Dates.format(Date(d), "u yyyy") for d in extrema(universe.datem))
x = [year(d) + (month(d) - 0.5) / 12 for d in universe.datem]

cd(joinpath(@__DIR__, "..", "src", "assets")) do
    figure("crsp_universe"; alt = "Number of US common stocks and their total market value in CRSP", size = (700, 460)) do fig, mode, colors, ink
        # title and subtitle; tellwidth = false, or the column is only as wide as the text
        head = GridLayout(fig[0, 1]; tellwidth = false)
        Label(head[1, 1], "US common stocks in CRSP"; halign = :left, tellwidth = false,
            font = :bold, fontsize = 15, color = ink.text)
        Label(head[2, 1], "Monthly, $(first_month) to $(last_month). Made $(made).";
            halign = :left, tellwidth = false, color = ink.muted, fontsize = 12)
        rowgap!(head, 2)
        ax1 = Axis(fig[1, 1]; title = "Number of securities", titlesize = 13,
            ytickformat = v -> tick_number.(round.(Int, v)))
        ax2 = Axis(fig[2, 1]; title = "Total market value, trillions of dollars (log scale)", titlesize = 13,
            yscale = log10, yticks = [0.01, 0.1, 1, 10, 100], ytickformat = v -> "\$" .* tick_number.(v))
        for ax in (ax1, ax2); shade_recessions!(ax, mode; from = first(x), to = last(x)); end
        lines!(ax1, x, universe.securities; color = colors[1])
        lines!(ax2, x, universe.market_cap_tn; color = colors[2])
        for ax in (ax1, ax2); year_ticks!(ax, first(x), last(x); step = 20); xlims!(ax, first(x), last(x) + 1); end
        linkxaxes!(ax1, ax2); hidexdecorations!(ax1; grid = false, ticks = false)
    end
end
println("wrote docs/src/assets/crsp_universe_{light,dark}.svg")
