# Public API

Every exported function, grouped as in the guides. Each section links to the guide that shows the
functions on real data.

## Fama-French factors

Guide: [Fama-French factors](../man/fama_french.md).

```@docs
import_FF3
import_FF5
import_FF_momentum
```

## Treasury yield curve (GSW)

Guide: [Treasury yield curve](../man/yield_curve_gsw.md).

### Download

```@docs
import_gsw_parameters
GSWParameters
```

### One curve

```@docs
gsw_yield
gsw_price
gsw_forward_rate
gsw_return
gsw_excess_return
gsw_yield_curve
gsw_price_curve
gsw_curve_snapshot
```

### Columns of a DataFrame

```@docs
gsw_add_yields!
gsw_add_prices!
gsw_add_returns!
gsw_add_excess_returns!
```

## Financial Accounts (Z.1)

Guide: [Financial Accounts (Z.1)](../man/z1.md).

```@docs
z1_release
Z1Release
import_Z1
z1_metadata
z1_search
z1_curated_sets
z1_curated_set
```

## WRDS

Guides: [CRSP and Compustat](../man/wrds_guide.md), [From SIZ to CIZ](../demo/crsp_siz_to_ciz.md).

### Connection

```@docs
open_wrds_pg
with_wrds_connection
```

### CRSP stock files

```@docs
import_MSF_v2
build_MSF_v2!
build_MSF_v2
import_DSF_v2
import_MSF
build_MSF!
build_MSF
import_DSF
```

### Compustat

```@docs
import_Funda
build_Funda!
build_Funda
```

### CRSP-Compustat link

```@docs
import_ccm_link
add_permno_to_funda
add_gvkey_to_msf
```

## Analytics

Guides: [Rolling betas](../demo/beta.md), [Portfolio returns](../man/portfolios.md),
[Event studies](../man/event_study.md), [Data diagnostics](../man/diagnostics.md),
[Bond yields](../man/bond_pricing.md).

```@docs
calculate_rolling_betas
calculate_portfolio_returns
event_study
diagnose
bond_yield
bond_yield_excel
```

## Deprecated

Kept so that older code still runs; each warns once and calls its replacement.

```@docs
link_Funda
link_MSF
```

The GSW helpers `add_yields!`, `add_prices!`, `add_returns!` and `add_excess_returns!` (unexported
before v0.7) are now [`gsw_add_yields!`](@ref), [`gsw_add_prices!`](@ref),
[`gsw_add_returns!`](@ref) and [`gsw_add_excess_returns!`](@ref).
