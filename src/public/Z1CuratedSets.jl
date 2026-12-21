# Z1CuratedSets.jl

# Named groups of Z.1 series for common research uses. One table drives the functions, the docs
# and the tests. Codes carry no frequency suffix: import_Z1 chooses it.
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
const Z1_CURATED_SETS = [
    # Households and nonprofit organizations: balance sheet (Z.1 table S.1.M.b, formerly B.101)
    (set=:household_balance_sheet, name=:total_assets,        code="FL152000005"),
    (set=:household_balance_sheet, name=:nonfinancial_assets, code="LM152010005"),
    (set=:household_balance_sheet, name=:financial_assets,    code="FL154090005"),
    (set=:household_balance_sheet, name=:corporate_equities,  code="LM153064105"),
    (set=:household_balance_sheet, name=:liabilities,         code="FL154190005"),
    (set=:household_balance_sheet, name=:net_worth,           code="FL152090005"),

    # Nonfinancial corporate business: balance sheet (S.11.1.b, formerly B.103)
    (set=:nonfinancial_corporate_balance_sheet, name=:total_assets,        code="FL102000005"),
    (set=:nonfinancial_corporate_balance_sheet, name=:nonfinancial_assets, code="LM102010005"),
    (set=:nonfinancial_corporate_balance_sheet, name=:financial_assets,    code="FL104090005"),
    (set=:nonfinancial_corporate_balance_sheet, name=:liabilities,         code="FL104190005"),
    (set=:nonfinancial_corporate_balance_sheet, name=:net_worth,           code="FL102090005"),
    (set=:nonfinancial_corporate_balance_sheet, name=:equity_market_value, code="LM103164105"),

    # Corporate equities by holder (F.5.1.s, formerly L.223); the holders sum to `total`
    (set=:corporate_equity_holdings_by_sector, name=:total,                          code="LM893064105"),
    (set=:corporate_equity_holdings_by_sector, name=:households_nonprofits,          code="LM153064105"),
    (set=:corporate_equity_holdings_by_sector, name=:nonfinancial_corporations,      code="LM103064103"),
    (set=:corporate_equity_holdings_by_sector, name=:federal_government,             code="LM313064105"),
    (set=:corporate_equity_holdings_by_sector, name=:state_local_governments,        code="LM213064103"),
    (set=:corporate_equity_holdings_by_sector, name=:central_bank,                   code="FL713064103"),
    (set=:corporate_equity_holdings_by_sector, name=:us_chartered_depositories,      code="LM763064103"),
    (set=:corporate_equity_holdings_by_sector, name=:foreign_banking_offices,        code="FL753064103"),
    (set=:corporate_equity_holdings_by_sector, name=:property_casualty_insurance,    code="LM513064105"),
    (set=:corporate_equity_holdings_by_sector, name=:life_insurance,                 code="LM543064105"),
    (set=:corporate_equity_holdings_by_sector, name=:private_pension_funds,          code="LM573064105"),
    (set=:corporate_equity_holdings_by_sector, name=:federal_pension_funds,          code="LM343064105"),
    (set=:corporate_equity_holdings_by_sector, name=:state_local_pension_funds,      code="LM223064145"),
    (set=:corporate_equity_holdings_by_sector, name=:mutual_funds,                   code="LM653064100"),
    (set=:corporate_equity_holdings_by_sector, name=:closed_end_funds,               code="LM553064103"),
    (set=:corporate_equity_holdings_by_sector, name=:exchange_traded_funds,          code="LM563064100"),
    (set=:corporate_equity_holdings_by_sector, name=:business_development_companies, code="LM453064103"),
    (set=:corporate_equity_holdings_by_sector, name=:interval_tender_offer_funds,    code="LM463064105"),
    (set=:corporate_equity_holdings_by_sector, name=:hedge_funds,                    code="LM623064105"),
    (set=:corporate_equity_holdings_by_sector, name=:private_debt_funds,             code="LM443064100"),
    (set=:corporate_equity_holdings_by_sector, name=:brokers_dealers,                code="LM663064105"),
    (set=:corporate_equity_holdings_by_sector, name=:other_financial_business,       code="FL503064105"),
    (set=:corporate_equity_holdings_by_sector, name=:rest_of_world,                  code="LM263064105"),
]
# --------------------------------------------------------------------------------------------------


# --------------------------------------------------------------------------------------------------
"""
    z1_curated_sets() -> DataFrame

List the curated sets of Z.1 series: one row per series, with columns `set`, `name` and `code`.

The sets:
- `:household_balance_sheet`: households *and nonprofit organizations* (Z.1 does not separate
  them in the quarterly accounts): total, nonfinancial and financial assets, corporate equities
  held directly, liabilities, net worth.
- `:nonfinancial_corporate_balance_sheet`: total, nonfinancial and financial assets, liabilities,
  net worth, and the market value of equity issued.
- `:corporate_equity_holdings_by_sector`: corporate equities held by each sector, and the total.
  The holders sum to `total`. Four holders (business development companies, interval and tender
  offer funds, hedge funds, private debt funds) appear only from the September 2026 release on;
  use `allow_missing=true` with older releases.

# Examples
```julia
z1_curated_sets()
import_Z1(z1_release(), :household_balance_sheet; format=:wide)
```
"""
function z1_curated_sets()
    return DataFrame(set=[r.set for r in Z1_CURATED_SETS], name=[r.name for r in Z1_CURATED_SETS],
        code=[r.code for r in Z1_CURATED_SETS])
end


"""
    z1_curated_set(name::Symbol) -> Vector{Pair{Symbol, String}}

The series of one curated set as `name => code` pairs, ready for [`import_Z1`](@ref). The vector
is a fresh copy: edit it to add or drop series.

# Examples
```julia
s = z1_curated_set(:household_balance_sheet)
push!(s, :equity_share => "FL153064486")
import_Z1(z1_release(), s; format=:wide)
```
"""
function z1_curated_set(name::Symbol)
    rows = filter(r -> r.set === name, Z1_CURATED_SETS)
    isempty(rows) && throw(ArgumentError("No curated Z.1 set :$name. Available: " *
        join(":" .* string.(unique(r.set for r in Z1_CURATED_SETS)), ", ")))
    return [r.name => r.code for r in rows]
end
# --------------------------------------------------------------------------------------------------
