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
        "Manual" => [
            "man/wrds_guide.md",
            "man/yield_curve_gsw.md",
            "man/z1.md",
        ],
        "Demos" => [
            "demo/beta.md",
            "demo/wrds_advanced.md",
            "demo/crsp_siz_to_ciz.md",
        ],
        "Library" => [
            "lib/public.md",
            "lib/internals.md",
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
