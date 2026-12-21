# CLAUDE.md

## Project

FinanceRoutines.jl — Julia package for financial data (WRDS/CRSP, Compustat, Fama-French, GSW yield curves,
Fed Z.1 Financial Accounts, bond pricing).

- Source layout: `src/public/` (downloads of public data: FF, GSW, Z.1, shared `Download.jl`),
  `src/wrds/` (WRDS connection, CRSP, Compustat, links), `src/analytics/` (betas, portfolios, events,
  bonds), `src/Utilities.jl` (generic helpers)

- **Registry**: https://github.com/LouLouLibs/loulouJL (manual updates, no registrator bot)
- **Julia compat**: 1.10+

## Release workflow

1. Bump `version` in `Project.toml`
2. Commit, push, and tag: `git tag vX.Y.Z && git push origin vX.Y.Z`
3. Update the LouLouLibs registry (`F/FinanceRoutines/` in `LouLouLibs/loulouJL`):
   - **Versions.toml**: Add entry with `git-tree-sha1` (get via `git rev-parse vX.Y.Z^{tree}`)
   - **Deps.toml**: Update if deps changed (use version ranges to scope additions/removals)
   - **Compat.toml**: Update if compat bounds changed
   - Can update via GitHub API (`gh api ... -X PUT`) without cloning

## Commits

- CI: the offline suites run on every pull request and push to `main` (free, Julia 1.10 and latest);
  the WRDS suite runs only on `v*` tags, on the latest Julia (one Duo push per release)
- Add `[skip ci]` to commit messages when changes don't affect code (docs, README, CLAUDE.md, comments, etc.),
  except on a docs branch whose pull request preview you need: `[skip ci]` also skips the Documentation workflow

## Testing

```bash
julia --project=. -e 'using Pkg; Pkg.test()'
```

- WRDS tests require `WRDS_USERNAME` and `WRDS_PWD` environment variables
- Local env loaded from `/Users/loulou/Documents/data/.env/.env.gpg` via gpg in `test/runtests.jl`
- Test suites: KenFrench, FF5, WRDS, betas, Yields, PortfolioUtils, Diagnostics, EventStudy, CRSPDelisting, LinkFunctions, BuildFunctions, Utilities, MockWRDS, Z1
- `MockWRDS` runs every WRDS import offline against an in-memory stand-in (`MockWRDS <: FinanceRoutines.AbstractWRDSConnection`
  implementing `_wrds_dataframe`); it checks selected columns exist and records the SQL. Extend it when changing an import.
- Coverage (offline): `julia --code-coverage=/tmp/trace-%p.info` on the test runner, then read the LCOV file
  (functions that never run are not listed at all, so check them separately)
- Skip WRDS (no Duo push): `FINANCEROUTINES_TEST_WRDS=false julia --project=. -e 'using Pkg; Pkg.test()'`
  (`=true` requires WRDS; unset runs WRDS only when credentials are available; CI sets `true`)
- Skip downloads of public data (Ken French, GSW, Z.1): `FINANCEROUTINES_TEST_NETWORK=false`
- `Z1` runs offline on excerpts of real releases in `test/fixtures/z1/` (`make_fixtures.jl` cuts them)
- Run selected suites: `Pkg.test(test_args=["Yields", "betas"])`

## Docs

- Built with DocumenterVitepress (VitePress); Julia 1.11+ for the docs environment (`[sources]`)
- Build: `julia --project=docs docs/make.jl` (about a minute; downloads FF, GSW and Z.1 for the figures).
  The site lands in `docs/build/1`; preview with `python3 -m http.server -d docs/build/1` or LiveServer
  (not in the docs environment)
- Figures: `docs/figtheme.jl` (`figure(name; alt) do fig, mode, colors, ink ... end`) saves light and dark
  SVGs next to the page and returns Markdown, so VitePress bundles them. HTML output would not be bundled
- WRDS figure: `docs/scripts/wrds_figure.jl`, run by hand (one Duo push), commits `docs/src/assets/crsp_universe_*.svg`;
  it keeps the monthly totals in `docs/scripts/crsp_universe.csv` (ignored by git) to redraw without WRDS
- WRDS data on the site: plots, summary statistics and the odd illustrative value are fine; no database
  artifacts (extracts, files of rows, CUSIP lists) in the repository or on the site
- README images: `docs/scripts/readme_images.jl` writes `docs/images/` (no WRDS)
- Pull requests get a preview at `https://louloulibs.github.io/FinanceRoutines.jl/previews/PR<n>/`
