# Build the documentation locally:
#   julia --project=docs docs/make.jl
# then preview it with LiveServer (installed separately):
#   julia -e 'using LiveServer; serve(dir="docs/build/1")'

using FinanceRoutines
using Documenter
using DocumenterVitepress

makedocs(;
    format = MarkdownVitepress(
        repo = "github.com/LouLouLibs/FinanceRoutines.jl",
        devbranch = "main",
        devurl = "dev",
    ),
    repo = Remotes.GitHub("LouLouLibs", "FinanceRoutines.jl"),
    sitename = "FinanceRoutines.jl",
    modules = [FinanceRoutines],
    authors = "Erik Loualiche",
    pages = [
        "Home" => "index.md",
        "Getting started" => "man/getting_started.md",
        "Public data" => [
            "Fama-French factors" => "man/fama_french.md",
            "Treasury yield curve" => "man/yield_curve_gsw.md",
            "Financial Accounts (Z.1)" => "man/z1.md",
        ],
        "WRDS" => [
            "CRSP and Compustat" => "man/wrds_guide.md",
            "From SIZ to CIZ" => "demo/crsp_siz_to_ciz.md",
            "Custom queries" => "demo/wrds_advanced.md",
        ],
        "Analytics" => [
            "Rolling betas" => "demo/beta.md",
            "Portfolio returns" => "man/portfolios.md",
            "Event studies" => "man/event_study.md",
            "Data diagnostics" => "man/diagnostics.md",
            "Bond yields" => "man/bond_pricing.md",
        ],
        "Reference" => [
            "Public API" => "lib/public.md",
            "Internals" => "lib/internals.md",
        ],
    ],
)

DocumenterVitepress.deploydocs(;
    repo = "github.com/LouLouLibs/FinanceRoutines.jl",
    target = "build",
    branch = "gh-pages",
    devbranch = "main",
    push_preview = true,
)
