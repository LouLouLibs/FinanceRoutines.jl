# CLAUDE.md

## Project

FinanceRoutines.jl — Julia package for financial data (WRDS/CRSP, Compustat, Fama-French, GSW yield curves, bond pricing).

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

- CI runs WRDS tests which are slow and costly. Add `[skip ci]` to commit messages when changes don't affect code (docs, README, CLAUDE.md, comments, etc.)
- Only let CI run when changes touch `src/`, `test/`, or `Project.toml`

## Testing

```bash
julia --project=. -e 'using Pkg; Pkg.test()'
```

- WRDS tests require `WRDS_USERNAME` and `WRDS_PWD` environment variables
- Local env loaded from `/Users/loulou/Documents/data/.env/.env.gpg` via gpg in `test/runtests.jl`
- Test suites: KenFrench, FF5, WRDS, betas, Yields, PortfolioUtils, Diagnostics, EventStudy, CRSPDelisting, LinkFunctions, BuildFunctions, Utilities, MockWRDS
- `MockWRDS` runs every WRDS import offline against an in-memory stand-in (`MockWRDS <: FinanceRoutines.AbstractWRDSConnection`
  implementing `_wrds_dataframe`); it checks selected columns exist and records the SQL. Extend it when changing an import.
- Coverage (offline): `julia --code-coverage=/tmp/trace-%p.info` on the test runner, then read the LCOV file
  (functions that never run are not listed at all, so check them separately)
- Skip WRDS (no Duo push): `FINANCEROUTINES_TEST_WRDS=false julia --project=. -e 'using Pkg; Pkg.test()'`
  (`=true` requires WRDS; unset runs WRDS only when credentials are available; CI sets `true`)
- Run selected suites: `Pkg.test(test_args=["Yields", "betas"])`
