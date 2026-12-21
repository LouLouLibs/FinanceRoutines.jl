# Make the CRSP figure of the docs (docs/src/assets/crsp_universe_{light,dark}.svg).
#
# The docs are built without WRDS access, so this figure is made here, by hand, and committed.
# It needs a WRDS account and sends one Duo push. Run it from the repository root:
#
#   julia --project=docs docs/scripts/wrds_figure.jl
#
# It reads WRDS_USERNAME and WRDS_PWD from the environment, or asks for them.
#
# Only the two SVGs are written: monthly totals, no security-level data.

using FinanceRoutines, DataFrames, Dates, PeriodicalDates
include(joinpath(@__DIR__, "..", "figtheme.jl"))

user, password = get(ENV, "WRDS_USERNAME", ""), get(ENV, "WRDS_PWD", "")   # empty: prompt
msf = with_wrds_connection(; user, password) do conn
    import_MSF_v2(conn; common_stock_only = true, delisting = false, logging_level = :info)
end

# securities (permnos, not firms) and their total market value, by month
universe = combine(groupby(msf, :datem),
    :permno => (p -> length(unique(p))) => :securities,
    :mthcap => (c -> sum(skipmissing(c)) / 1e9) => :market_cap_tn)   # mthcap is in $ thousands
sort!(universe, :datem)
filter!(row -> row.datem < MonthlyDate(today()), universe)
println(first(universe, 2), "\n", last(universe, 2))

made = Dates.format(today(), "u yyyy")
x = [year(d) + (month(d) - 0.5) / 12 for d in universe.datem]

cd(joinpath(@__DIR__, "..", "src", "assets")) do
    figure("crsp_universe"; alt = "Number of US common stocks and their total market value in CRSP", size = (700, 460)) do fig, mode, colors, ink
        Label(fig[0, 1], "CRSP monthly stock file (CIZ), US common stocks; made $(made)";
            halign = :left, color = ink.muted, fontsize = 12)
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
