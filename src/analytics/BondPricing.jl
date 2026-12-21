# OTHER FUNCTIONS TO WORK WITH BONDS ... NOT DIRECTLY RELATED TO TREASURIES ...
"""
    bond_yield_excel(settlement, maturity, rate, price, redemption; 
                     frequency=2, basis=0) -> Float64

Calculate the yield to maturity of a bond using Excel-compatible YIELD function interface.

This function provides an Excel-compatible API for calculating bond yield to maturity,
matching the behavior and parameter conventions of Excel's `YIELD()` function. Coupon rates must be nonnegative. Negative yields are supported.

# Arguments
- `settlement::Date`: Settlement date of the bond (when the bond is purchased)
- `maturity::Date`: Maturity date of the bond (when principal is repaid)  
- `rate::Real`: Annual coupon rate as a decimal (e.g., 0.0575 for 5.75%)
- `price::Real`: Bond's price per 100 of face value
- `redemption::Real`: Redemption value per 100 of face value (typically 100)

# Keyword Arguments  
- `frequency::Integer=2`: Number of coupon payments per year
  - `1` = Annual
  - `2` = Semiannual (default)
  - `4` = Quarterly
- `basis::Integer=0`: Day count basis for calculating time periods
  - `0` = 30/360 (default)
  - `1` = Actual/actual
  - `2` = Actual/360  
  - `3` = Actual/365
  - `4` = European 30/360

# Returns
- `Float64`: Annual yield to maturity as a decimal (e.g., 0.065 for 6.5%)

# Excel Compatibility
This function replicates Excel's `YIELD(settlement, maturity, rate, price, redemption, frequency, basis)` 
function with identical parameter meanings and calculation methodology.

# Example (Excel Documentation Case)
```julia
using Dates

# Excel example data:
settlement = Date(2008, 2, 15)    # 15-Feb-08 Settlement date
maturity = Date(2016, 11, 15)     # 15-Nov-16 Maturity date  
rate = 0.0575                     # 5.75% Percent coupon
price = 95.04287                  # Price per 100 face value
redemption = 100.0                # 100 Redemption value
frequency = 2                     # Semiannual frequency
basis = 0                         # 30/360 basis

# Calculate yield (matches Excel YIELD function)
ytm = bond_yield_excel(settlement, maturity, rate, price, redemption, 
                       frequency=frequency, basis=basis)
# Result: 0.065 (6.5%)

# Equivalent Excel formula: =YIELD(A2,A3,A4,A5,A6,A7,A8)
# where cells contain the values above
```

# Additional Examples
```julia
# Corporate bond with quarterly payments
settlement = Date(2024, 1, 15)
maturity = Date(2029, 1, 15)
ytm = bond_yield_excel(settlement, maturity, 0.045, 98.50, 100.0, 
                       frequency=4, basis=1)

# Government bond with annual payments, actual/365 basis
ytm = bond_yield_excel(Date(2024, 3, 1), Date(2034, 3, 1), 
                       0.0325, 102.25, 100.0, frequency=1, basis=3)
```

# Notes
- Settlement date must be before maturity date
- Price and redemption are typically quoted per 100 of face value
- Uses actual coupon dates and the specified day-count basis, matching Excel's computation
- Results should match Excel's YIELD function within numerical precision

# Throws
- `ArgumentError`: If settlement ≥ maturity date
- Convergence errors from underlying numerical root-finding

See also: [`bond_yield`](@ref)
"""
function bond_yield_excel(
    settlement::Date, maturity::Date, rate::Real, price::Real, redemption::Real;
    frequency = 2, basis = 0)

    if settlement >= maturity
        throw(ArgumentError("Settlement ($settlement) must be before maturity ($maturity)"))
    end
    frequency in (1, 2, 4) || throw(ArgumentError("frequency must be 1, 2 or 4, got $frequency"))
    basis in 0:4 || throw(ArgumentError("basis must be 0, 1, 2, 3 or 4, got $basis"))
    price > 0 || throw(ArgumentError("price must be positive, got $price"))
    rate >= 0 || throw(ArgumentError("Excel YIELD requires a nonnegative coupon rate"))
    redemption > 0 || throw(ArgumentError("redemption must be positive, got $redemption"))

    # Coupon dates count back from maturity in whole periods. When maturity is the last day of its
    # month, every coupon date is a month-end too (2020-08-31 → 2020-02-29 → 2019-08-31 ...);
    # stepping back one period at a time instead would drift (08-31 → 02-28 → 08-28).
    period_months = div(12, frequency)
    month_end = maturity == Dates.lastdayofmonth(maturity)
    coupon_date(k) = (d = maturity - Month(k * period_months); month_end ? Dates.lastdayofmonth(d) : d)

    k = 0
    while coupon_date(k + 1) > settlement
        k += 1
    end
    next_coupon, prev_coupon = coupon_date(k), coupon_date(k + 1)
    N = k + 1                                          # coupons remaining, next_coupon … maturity

    # Excel day-count conventions (COUPDAYBS, COUPDAYS, COUPDAYSNC):
    A = _day_count_days(prev_coupon, settlement, basis)               # accrued days
    E = basis == 1 ? Dates.value(next_coupon - prev_coupon) :          # days in coupon period
        basis == 3 ? 365 / frequency : 360 / frequency
    DSC = basis in (0, 4) ? E - A : Dates.value(next_coupon - settlement)  # days to next coupon

    if N == 1
        # The final coupon uses simple interest. Zero day count leaves yield unidentified.
        DSC > 0 || throw(ArgumentError("No discount days remain under basis $basis"))
        coupon = 100 * rate / frequency
        dirty = price + coupon * A / E
        return (redemption + coupon - dirty) / dirty * frequency * E / DSC
    end

    price_diff = _excel_price_function(rate, price, redemption, frequency, N, A, E, DSC)

    try
        return Roots.find_zero(price_diff, (-0.5, 2.0), Roots.Brent())
    catch e
        if isa(e, ArgumentError) && occursin("not a bracketing interval", sprint(showerror, e))
            @warn "Brent failed: falling back to Order1" exception=e
            return Roots.find_zero(price_diff, rate, Roots.Order1())
        else
            rethrow(e)
        end
    end
end

# Excel's PRICE as a function of the yield, minus the target price. A function barrier (rather than
# a closure over loop-assigned variables) keeps N, A, E, DSC concretely typed (issue #56).
function _excel_price_function(rate, price, redemption, frequency, N, A, E, DSC)
    coupon = 100 * rate / frequency                    # Excel quotes coupons per 100 of face value
    α = DSC / E                                        # fraction of a period to the next coupon
    return function (y)
        dr = y / frequency
        dr <= -1 && return Inf
        pv = redemption / (1 + dr)^(N - 1 + α)
        for k in 0:(N - 1)
            pv += coupon / (1 + dr)^(k + α)
        end
        return pv - coupon * A / E - price
    end
end

"""
    bond_yield(price, face_value, coupon_rate, years_to_maturity, frequency; 
               method=:brent, bracket=(-0.5, 1.0)) -> Float64

Calculate the yield to maturity (YTM) of a bond given its market price and characteristics.

This function uses numerical root-finding to determine the discount rate that equates the 
present value of all future cash flows (coupon payments and principal repayment) to the 
current market price of the bond. The calculation properly handles bonds with fractional 
periods remaining until maturity and accounts for accrued interest.

# Arguments
- `price::Real`: Current market price of the bond
- `face_value::Real`: Par value or face value of the bond (principal amount)
- `coupon_rate::Real`: Annual coupon rate as a decimal (e.g., 0.05 for 5%)
- `years_to_maturity::Real`: Time to maturity in years (can be fractional)
- `frequency::Integer`: Number of coupon payments per year (e.g., 2 for semi-annual, 4 for quarterly)

# Keyword Arguments
- `method::Symbol=:brent`: Root-finding method (only `:brent` is implemented; others throw)
- `bracket::Tuple{Float64,Float64}=(-0.5, 1.0)`: Initial bracket for yield search as (lower_bound, upper_bound); negative yields are allowed

# Returns
- `Float64`: The yield to maturity as a nominal annual rate compounded `frequency` times a year
  (decimal form)

# Algorithm Details
The function calculates bond price using the standard present value formula:
- For whole coupon periods: discounts each coupon payment to present value
- For fractional periods: applies fractional discounting and adjusts for accrued interest
- Handles the special case where yield approaches zero (no discounting)
- Uses the Brent method for robust numerical root-finding

The price calculation accounts for:
1. Present value of remaining coupon payments
2. Present value of principal repayment
3. Accrued interest adjustments for fractional periods

# Examples
```julia
# Calculate YTM for a 5% annual coupon bond, 1000 face value, 3.5 years to maturity,
# semi-annual payments, currently priced at 950
ytm = bond_yield(950, 1000, 0.05, 3.5, 2)

# 10-year quarterly coupon bond
ytm = bond_yield(1050, 1000, 0.06, 10.0, 4)

# Bond very close to maturity (0.25 years)
ytm = bond_yield(998, 1000, 0.04, 0.25, 2)
```

# Notes
- The yield returned is a nominal annual rate compounded at the specified frequency (not an
  effective annual rate)
- For bonds trading at a premium (price > face_value), expect YTM < coupon_rate
- For bonds trading at a discount (price < face_value), expect YTM > coupon_rate
- Coupon dates are counted back from maturity: with `years_to_maturity * frequency = 3.4`
  periods, four coupons remain (at 0.4, 1.4, 2.4 and 3.4 periods) and the price is clean
  (accrued interest for the elapsed 0.6 period is subtracted). This matches Excel's `YIELD`
  whenever at least one full period remains; in the final period Excel uses simple interest,
  while this function keeps compounding (as QuantLib does)
- Requires the `Roots.jl` package for numerical root-finding

# Throws
- May throw convergence errors if the root-finding algorithm fails to converge
- Negative yields are supported

See also: [`bond_yield_excel`](@ref)
"""
function bond_yield(price, face_value, coupon_rate, years_to_maturity, frequency;
                   method=:brent, bracket=(-0.5, 1.0))

    method == :brent || throw(ArgumentError("method must be :brent (the only one implemented), got :$method"))
    price > 0 || throw(ArgumentError("price must be positive, got $price"))
    face_value > 0 || throw(ArgumentError("face_value must be positive, got $face_value"))
    years_to_maturity > 0 || throw(ArgumentError("years_to_maturity must be positive, got $years_to_maturity"))
    frequency > 0 || throw(ArgumentError("frequency must be positive, got $frequency"))
    
    total_periods = years_to_maturity * frequency
    # Coupons remaining: one at each of α, α+1, ..., total_periods periods from now, where
    # α ∈ (0, 1] is the time to the next coupon. N = ceil(total_periods) (the tolerance keeps
    # float noise such as 3.0000000001 from adding a phantom coupon).
    N = max(1, ceil(Int, total_periods - 1e-9))
    α = total_periods - (N - 1)

    coupon_payment = (face_value * coupon_rate) / frequency
    # Accrued interest: the part of the current coupon period that has already elapsed
    accrued_interest = coupon_payment * (1 - α)

    function price_diff(y)
        discount_rate = y / frequency
        discount_rate <= -1 && return Inf
        # PV of coupons at α, α+1, ..., α+N-1 periods: annuity of N payments shifted back (1-α);
        # the annuity factor tends to N as the rate goes to zero (negative yields are allowed)
        annuity = abs(discount_rate) < 1e-12 ? float(N) :
            (1 - (1 + discount_rate)^(-N)) / discount_rate
        pv_coupons = coupon_payment * annuity * (1 + discount_rate)^(1 - α)
        pv_principal = face_value / (1 + discount_rate)^total_periods

        # Clean price: dirty price less accrued interest (what the buyer owes the seller)
        return pv_coupons + pv_principal - accrued_interest - price
    end

    try
        return Roots.find_zero(price_diff, bracket, Roots.Brent())
    catch e
        if isa(e, ArgumentError) && occursin("not a bracketing interval", sprint(showerror, e))
            # Fall back to a derivative-free method using an initial guess
            @warn "Brent failed: falling back to Order1" exception=e
            return Roots.find_zero(price_diff, 0.02, Roots.Order1())
        else
            rethrow(e)
        end
    end

end


"""
    _day_count_days(d1, d2, basis) -> Int

Count the number of days between two dates using the specified day-count convention.
Used internally for bond yield calculations.

- `basis=0`: 30/360 (US)
- `basis=1`: Actual/actual
- `basis=2`: Actual/360
- `basis=3`: Actual/365
- `basis=4`: European 30/360
"""
function _day_count_days(d1::Date, d2::Date, basis::Integer)
    if basis == 0  # 30/360 US (NASD), with the end-of-February rules Excel's coupon functions use
        day1, mon1, yr1 = Dates.day(d1), Dates.month(d1), Dates.year(d1)
        day2, mon2, yr2 = Dates.day(d2), Dates.month(d2), Dates.year(d2)
        feb_end(d) = Dates.month(d) == 2 && d == Dates.lastdayofmonth(d)
        if feb_end(d1) && feb_end(d2); day2 = 30; end
        if feb_end(d1); day1 = 30; end
        if day1 == 31; day1 = 30; end
        if day2 == 31 && day1 >= 30; day2 = 30; end
        return 360 * (yr2 - yr1) + 30 * (mon2 - mon1) + (day2 - day1)
    elseif basis == 4  # European 30/360
        day1, mon1, yr1 = Dates.day(d1), Dates.month(d1), Dates.year(d1)
        day2, mon2, yr2 = Dates.day(d2), Dates.month(d2), Dates.year(d2)
        if day1 == 31; day1 = 30; end
        if day2 == 31; day2 = 30; end
        return 360 * (yr2 - yr1) + 30 * (mon2 - mon1) + (day2 - day1)
    else  # basis 1, 2, 3: actual days
        return Dates.value(d2 - d1)
    end
end
# --------------------------------------------------------------------------------------------------

