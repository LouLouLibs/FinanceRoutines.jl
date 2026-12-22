# FinanceRoutines.jl Changelog

## Unreleased

- `diagnose`: `id_col` defaults to `:auto` like the other column keywords, so Compustat data
  (`gvkey`) gets the duplicate check without a warning. `date_col = :auto` also detects `datem` and
  `dateq`, after the raw date columns.
- Docstrings: `clean_cols` in `build_MSF!`, `build_MSF_v2!` and `build_Funda!` (imports return
  `Float64` since v0.6; the option serves older downloads).

## v0.7.1

Documentation release; no change to the package's behavior.

- The documentation is built with DocumenterVitepress. The guides are rewritten: one page per data
  source (Fama-French, Treasury yield curve, Z.1, CRSP and Compustat) and per analytics tool, with
  figures built from public data at each build, in light and dark versions.
- The SIZ to CIZ guide shows the output of its examples (CRSP metadata and summary statistics).
- New README.
- Docstrings: `build_Funda`; `import_FF3` notes that `path` works offline.
- CI: `actions/checkout` v7, `codecov/codecov-action` v7.

## v0.7.0

### Z.1 Financial Accounts (flow of funds)
- New: import the Federal Reserve's Z.1 Financial Accounts. `z1_release` opens a release (the
  current one, an archived one by publication date, or a zip on disk; `dir=` keeps the download),
  and `import_Z1`, `z1_metadata` and `z1_search` read from it. `z1_curated_sets` and
  `z1_curated_set` provide named groups of series: household and nonfinancial corporate balance
  sheets, and corporate equity holdings by sector.
- Series are keyed by code (`FL152090005.Q`); tables are an implementation detail, since the Fed
  renamed them all in June 2026. Columns are matched to the data dictionary by position, which
  reads both the old and the new layout (tested on every release of 2026).
- Output: long (`series, name, dateq, value`) or wide; quarterly periods are `dateq::QuarterlyDate`,
  annual ones `datey::Int`, as in the Fama-French imports. One frequency per call.
- Values are as published. `ND` is the only missing marker: -999 and -9999 are real Z.1 values. A
  series that appears in several tables is combined across them, and must agree where they overlap.
- A new internal downloader (`src/Download.jl`) downloads to a temporary file, checks the file, then
  moves it into place; the Fama-French and GSW imports will move onto it.
- Tests: `Z1` suite, offline on two excerpts of real releases (`test/fixtures/z1/`, with the script
  that cuts them), plus a live test of the current release that
  `FINANCEROUTINES_TEST_NETWORK=false` skips.

### Changes that can affect results
- `import_gsw_parameters` and `GSWParameters(row)` raise an error on a value that is neither a
  number nor a missing marker (`NA`, empty, -999.99 and the other flags), instead of turning it
  into `missing`.
- `calculate_rolling_betas(method=:lm)` fits each window by column-pivoted QR instead of
  `GLM.lm`. Full-rank windows give the same coefficients; rank-deficient windows are `missing`, as
  with the default `:linalg`.
- A reversed `date_range` is swapped with the same warning everywhere ("Start date after end
  date, swapping"); `import_gsw_parameters` used a different message.

### API
- Exported: `open_wrds_pg`, `with_wrds_connection`, `bond_yield`, `bond_yield_excel`,
  `gsw_curve_snapshot` (the docs already used them).
- The GSW DataFrame functions are renamed and exported: `gsw_add_yields!`, `gsw_add_prices!`,
  `gsw_add_returns!`, `gsw_add_excess_returns!`. The old unexported names (`add_yields!`, ...)
  still work and emit a deprecation warning.
- `import_FF3`, `import_FF5`, `import_FF_momentum` and `import_gsw_parameters` accept `path=` to
  read a file already on disk instead of downloading.
- The build functions (`build_MSF!`, `build_MSF`, `build_MSF_v2!`, `build_MSF_v2`,
  `build_Funda!`, `build_Funda`) take `logging_level` (`:none` by default, `:info`, `:debug`), like
  the imports. `verbose` still works but is deprecated: use `logging_level=:info`.
- `variables` defaults to `nothing` in the CRSP imports, as in `import_Funda`.
- An unknown Fama-French `frequency` is an `ArgumentError`.

### Internals
- Dependencies: DataPipes, GLM and Missings are gone; Decimals is test-only (19 direct
  dependencies down to 15).
- FF and GSW download through the shared `src/public/Download.jl`: temporary files are always
  removed (FF leaked them), zips are always closed, and a failed download keeps its URL and cause.
- Source files are grouped in `src/wrds/`, `src/public/` and `src/analytics/`; `GSW.jl` is split
  into four files, and the WRDS connection layer moved from `Utilities.jl` to `wrds/WRDS.jl`.
- CI runs the offline suites on every pull request and push to `main` (Julia 1.10 and the latest
  release); WRDS runs on release tags only, on the latest Julia (one Duo push per release).
- Tests: `FINANCEROUTINES_TEST_NETWORK=false` skips every download; the Yields suite downloads the
  GSW file once instead of five times.

## v0.6.4

- Allow every BazerData version from 0.7 up to, but not including, 1.0. No change in results: the
  package only uses `tlag`, and the test suite checks its lags across missing months.

## v0.6.3

- Allow BazerData 0.9. No change in results: the package only uses `tlag`.

## v0.6.2

### Changes that can affect results
- The default rolling beta estimator returns `missing` for rank-deficient windows and
  rebuilds its sums when a dominant observation leaves. Rolling regressions, portfolio
  returns and event studies skip nonfinite observations.
- Market-adjusted events need only the event window. A constant market series in the
  estimation window leaves market-model CAR and BHAR missing. Missing event keys
  yield no estimate. Duplicate return rows for a given ID and date raise an error.
  Return calculations promote inputs before arithmetic.
- GSW returns use face value at maturity. Longer holding periods raise an error in
  scalar calls and give `missing` in DataFrame calculations. Scalar curves now accept
  missing optional factors and require positive decay parameters when supplied.
  Daily returns and excess returns are missing across gaps longer than seven calendar
  days. GSW row constructors recognize the same missing codes as the importer.
- `bond_yield_excel` rejects negative coupons and uses the simple-interest formula
  for a single remaining coupon. It errors if the day count leaves no discount days.
  `bond_yield` continues to accept negative coupons. Both support negative yields.
- SIZ uses a reported `dlret` even without a code. CIZ can adjust G months from
  `delret` alone and impute eligible M months from the action and reason alone.
  The WRDS guide explains the timing and partial-month caveats.
- French factor files now interpret -99.99 and -999 as missing values.

### Import and API fixes
- Monthly CRSP imports reject joins that duplicate returns. Empty monthly inputs
  and empty input tables for CCM linking retain their output columns. CCM links
  treat missing observation dates as unmatched and honor `keep_unmatched`.
- `build_MSF!` widens integer prices and shares before calculating market cap.
- Legacy `import_MSF` accepts `dlstdt`, `dlpdt` and `dlamt` in `variables`.
  `build_MSF!` retains a requested historical `siccd` when trimming.
- `import_Funda` errors on unknown filter columns. Schema caching is scoped to the
  connection. WRDS queries release their results after conversion.
- CRSP imports with `logging_level` support `:debug`, `:info` and `:none`.
  `diagnose(id_col=:auto)` detects `permno` or `gvkey`.
- Compatibility note for v0.6.0 users — `bond_yield` has required `method=:brent`
  since that release. Other method names throw an error.

## v0.6.1

### Fixes
- The connection-free forms (`import_MSF(; user, password, ...)` etc.) pass every keyword through
  to the connection version, so none can be silently dropped; an unknown keyword is an error.
  `build_MSF(conn; ...)` / `build_MSF(; ...)` now accept `variables`, `missing_delisting_return` and
  `verbose`; `import_DSF(; ...)` forwards `logging_level`.
- `import_MSF_v2(; user, password, ...)`: the connection-free form was missing.
- `bond_yield` / `bond_yield_excel` reject non-positive prices, face values, redemptions,
  maturities and frequencies instead of returning nonsense (e.g. 1.2e19 for a negative price).
- `clean_cols=true` converts every non-Float64 float column (including plain `Decimal` columns in
  `build_Funda!`) through one shared helper.

### Internal
- `AbstractWRDSConnection`: the imports accept any connection implementing `_wrds_dataframe`. The
  new `MockWRDS` test suite uses it to run every import offline; with it, offline line coverage is
  99.3% (the rest needs a live WRDS login or a failed download).
- Removed unreachable code: missing-value checks in the `Real`-argument GSW methods, a column
  reorder in `add_returns!` that never ran, and the unused `_get_postgres_table`.

## v0.6.0

This release fixes the issues found in a full code review (#37–#57). Several definitions change,
so results can differ from v0.5: read the breaking changes before upgrading.

### Breaking changes
- **WRDS numeric columns are `Float64`** (#52). Postgres `NUMERIC` columns were read as
  `Decimals.Decimal`; they now come back as `Float64`, which is about 24 times faster to parse and 7
  times smaller in memory. Values are unchanged (checked against v0.5.3 on 2000–2001 data).
  `clean_cols=true` is only needed for data downloaded with older versions.
- **Legacy delisting returns compound** (#38). `build_MSF!` computes
  `ret_adj = (1 + coalesce(ret, 0)) * (1 + dlret) - 1` instead of replacing `ret` with `dlret`.
  When `dlret` is missing, only performance-related delistings (500, 520, 551–574, 580, 584) are
  imputed, through the new `missing_delisting_return` keyword (default `-0.30`, `nothing` to
  disable). Mergers and exchange moves keep `ret` instead of getting −100%. On 2000–2001, compounded
  SIZ returns match CIZ on 188 of 212 delisting months, against 6 before.
- **CIZ delisting months with no trading return** (#51). In `build_MSF_v2!`, a `G` or `M` month with
  a missing `mthret` now gets the delisting return instead of `missing`, consistent with its
  `:delret` / `:imputed` label.
- **Legacy `import_MSF` universe** (#40). The exchange filter is `exchcd ∈ (1, 2, 3)`, so halted
  (−2), suspended (−1) and off-exchange (0) months are dropped. They were kept before.
- **`import_DSF_v2` returns common stocks only** (#50), the same universe as `import_MSF_v2`. Pass
  `common_stock_only=false` to both functions to keep every security.
- **`event_study`** (#49). `market_col` defaults to `:mkt`, the total market return; the old
  default `:mktrf` is an excess return, which put the risk-free rate into market-adjusted abnormal
  returns. Pass `market_col=:mktrf` for the old behavior. BHAR is now
  `prod(1 + r) - prod(1 + benchmark)` rather than compounded abnormal returns.
- **GSW** (#47). `gsw_forward_rate` returns percent, like `gsw_yield`. The risk-free leg of
  `gsw_excess_return` / `add_excess_returns!` is now the yield known at the start of the holding
  period (lagged parameters).
- **Fama-French** (#48). The annual `datey` column is an `Int`, not a `String`.
- **Link functions** (#45). `link_Funda` and `link_MSF` are deprecated in favor of
  `add_permno_to_funda` and `add_gvkey_to_msf` (added in v0.5.2). Both take a `date_col` keyword,
  and `add_gvkey_to_msf` detects the CIZ date columns `mthcaldt` / `dlycaldt`.
- **`calculate_rolling_betas`** (#53) rejects `min_data` below the number of regressors; such
  windows used to error partway through the loop.
- **`calculate_portfolio_returns`** (#51) gives `missing`, never `NaN`, for groups with no usable
  observation, and drops non-positive or NaN weights.

### New features
- `import_MSF_v2` / `import_DSF_v2`: `common_stock_only` keyword; `import_DSF_v2`: `rows_per_chunk`
  keyword (the daily file downloads in permno ranges and comes back sorted).
- `build_MSF!` / `build_MSF`: `missing_delisting_return` keyword.
- `variables` in `import_MSF` / `import_MSF_v2` match in any case, can come from either source
  table, and unknown names warn (#39).
- `gsw_return` / `gsw_excess_return`: `holding_period` keyword (v0.5.3).
- `diagnose` recognizes CIZ column names (`mthret`, `mthprc`, ...) (#46).

### Fixes
- `build_MSF!` crashed when no market cap was zero, and `trim_cols` dropped `ret_adj`;
  `build_Funda!` crashed when no book equity was negative (#37).
- WRDS passwords containing `'` or `\` were mangled in the connection string (#42).
- `import_Funda` without a connection failed with its defaults and ignored `filter_variables` (#41).
- Documented examples no longer have look-ahead bias: portfolio weights use the lagged market cap,
  and the CCM merge uses Fama-French timing (#44).
- Bond pricing follows Excel's day-count conventions for all bases, keeps month-end coupon dates,
  and accepts negative yields (#43).
- Default date ranges no longer warn on every call (#51).
- `build_Funda!` rounds book equity to 6 digits before testing its sign, so Float64 noise cannot turn
  a zero into `missing`.

### Performance
- WRDS imports push joins and filters into SQL and skip unused columns (#55): legacy `import_MSF` 4x
  faster with 11x less memory; `import_MSF_v2` 2x and 7x; `import_DSF_v2` 7x and 6x; `import_Funda`
  2x and 9x.
- `calculate_rolling_betas` updates `X'X` incrementally: 10x faster, 130x less memory at MSF scale
  (#53).
- `calculate_portfolio_returns`, `event_study` and `diagnose` avoid copies (#56).

### Testing
- Tests run without WRDS: `FINANCEROUTINES_TEST_WRDS=false` skips the WRDS suite, and
  `Pkg.test(test_args=["Yields"])` runs named suites (#57). New offline suites: `LinkFunctions`,
  `BuildFunctions`, `Utilities`.

## v0.5.3
- GSW returns compound continuously, `P = exp(-y t)`, matching the GSW zero yields. `add_returns!`
  lags to the previous valid observation (trading day, month or year) instead of a fixed number of
  calendar days (#36).

## v0.5.2
- `bond_yield` prices maturities that are not whole coupon periods correctly (#21).
- `add_permno_to_funda` / `add_gvkey_to_msf` replace `link_Funda`, which dropped Compustat columns
  (#22).

## v0.5.1
- `build_MSF_v2!`: delisting-adjusted CIZ monthly returns (`mthret_adj`, `mthret_adj_src`).
- `import_MSF_v2` / `import_DSF_v2` expose the CIZ delisting flags and `stkdelists` events.
- Compat: CSV 1.x, BazerData 0.8, Roots 3, WeakRefStrings 2.

## v0.5.0

### Breaking changes
- `ImportYields.jl` split into `GSW.jl` (yield curve model) and `BondPricing.jl` (bond math). No public API changes, but code that `include`d `ImportYields.jl` directly will need updating.
- Missing-value flags expanded: `-999.0`, `-9999.0`, `-99.99` now treated as missing in GSW data (previously only `-999.99`). **Migration note:** if your downstream code relied on these numeric values (e.g., `-999.0` as an actual number), they will now silently become `missing`. Check any filtering or aggregation that might be affected.

### New features
- `import_FF5`: Import Fama-French 5-factor model data (market, size, value, profitability, investment)
- `import_FF_momentum`: Import Fama-French momentum factor
- `calculate_portfolio_returns`: Value-weighted and equal-weighted portfolio return calculations
- `diagnose`: Data quality diagnostics for financial DataFrames
- `event_study` (experimental): Event study CARs and BHARs with market-adjusted, market model, and mean-adjusted methods
- WRDS connection now warns about Duo 2FA and gives clear guidance on failure
- `_validate_date_range`: Warns on reversed, ancient, or future date ranges in WRDS imports
- Compustat variable validation now queries the actual schema at runtime (falls back to hardcoded list)

### Internal improvements
- Removed broken `@log_msg` macro, replaced with `@debug`
- Removed stale `export greet_FinanceRoutines` (function was never defined)
- Removed `Logging` from dependencies (macros available from Base)
- Ken French file parsing generalized with shared helpers for FF3/FF5 reuse
- CI now filters by path (skips runs for docs-only changes)
