# Bond yields

Two functions compute the yield to maturity of a fixed-coupon bond from its price:

- [`bond_yield`](@ref) takes the time to maturity in years.
- [`bond_yield_excel`](@ref) takes settlement and maturity dates and a day-count basis, and
  reproduces Excel's [`YIELD`](https://support.microsoft.com/en-us/office/yield-function-f5f5ca43-c4bd-434f-8bd2-ed3c9727a4fe)
  function.

Both functions return annual yields as decimals: 0.05 is 5%. They solve for the yield with Brent's
method, except in the final coupon period, where `bond_yield_excel` uses Excel's simple-interest
formula.

```@setup bond
using FinanceRoutines, DataFrames, Dates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

function plot_price_yield(curve, slope)
    x = 100 .* curve.yield
    tangent(xp) = 100 + slope * (xp / 100 - 0.05)
    cap = "Yields computed with bond_yield for prices from " *
        "$(Int(first(curve.price))) to $(Int(last(curve.price))). The dashed " *
        "line is the tangent at par, with slope given by the modified duration."
    figure("bond_price_yield";
           alt = "Price of a 10-year 5% bond against its yield, with the " *
                 "linear approximation at par",
           caption = cap, size = (700, 400)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1];
            title = "Price–yield relationship for a 10-year coupon bond",
            subtitle = "Annual coupon rate of 5%, semiannual payments. " *
                       "Price per 100 of face value.",
            xlabel = "Yield to maturity", xticks = 0:2:12,
            xtickformat = v -> string.(round.(Int, v)) .* "%",
            yticks = 40:20:160)
        lines!(ax, [0.0, 12.0], tangent.([0.0, 12.0]); color = colors[2],
               linestyle = :dash, linewidth = 1.5)
        lines!(ax, x, curve.price; color = colors[1])
        scatter!(ax, [5.0], [100.0]; color = colors[1], markersize = 10)
        text!(ax, 5.0, 100.0; text = "Par: price 100, yield 5%",
            color = ink.text, fontsize = 12, align = (:left, :bottom),
            offset = (8, 4))
        text!(ax, x[1], curve.price[1]; text = "Price", color = colors[1],
            font = :bold, fontsize = 12, align = (:left, :center),
            offset = (6, 0))
        text!(ax, 12.0, tangent(12.0); text = "Linear approximation\nat par",
            color = colors[2], font = :bold, fontsize = 12,
            align = (:left, :center), offset = (6, 0))
        xlims!(ax, -0.3, 15.2); ylims!(ax, 40, 160)
    end
end
```

## `bond_yield`

`bond_yield(price, face_value, coupon_rate, years_to_maturity, frequency)`:

- `price` and `face_value` in the same units (per 100, per 1,000, ...);
- `coupon_rate` as an annual decimal (0.05 for 5%);
- `years_to_maturity`, which can be fractional;
- `frequency`, the number of coupons a year (2 for semiannual).

A bond priced at par yields its coupon rate. The examples display results rounded to six decimals:

```@example bond
using FinanceRoutines, DataFrames, Dates

round(bond_yield(100, 100, 0.05, 10, 2); digits = 6)
```

A 5% bond with 3.5 years to maturity, priced at 950 per 1,000 of face value:

```@example bond
y = bond_yield(950, 1000, 0.05, 3.5, 2)
round(y; digits = 6)
```

The yield is a nominal annual rate compounded `frequency` times a year, the usual bond quote. The
effective annual rate is higher:

```@example bond
round((1 + y / 2)^2 - 1; digits = 6)
```

When `years_to_maturity × frequency` is not a whole number, the function counts coupon dates back
from maturity. With 3.4 periods left, four coupons remain, the next one 0.4 periods away. `price`
is then the clean price: it excludes the interest accrued over the 0.6 period already elapsed.

Negative yields are allowed. The search starts on the bracket (−50%, 100%); pass `bracket` to change
it.


## The price–yield curve

Computing the yield over a grid of prices traces the price–yield curve of a 10-year 5% semiannual
bond. At a price of 150 the yield is zero: the bond pays exactly its 20 coupons of 2.50 and the 100
of principal.

```@example bond
prices = 60:0.5:150
curve = (price = collect(prices),
         yield = [bond_yield(p, 100, 0.05, 10, 2) for p in prices])
round.(extrema(curve.yield); digits = 4)
```

Modified duration is the negative slope of the price–yield curve divided by the bond price. The
following calculation approximates this slope at par with a centered difference:

```@example bond
h = 0.01
yield_at(p) = bond_yield(p, 100, 0.05, 10, 2)
slope = 2h / (yield_at(100 + h) - yield_at(100 - h))  # dP/dy at par
modified_duration = -slope / 100                       # divided by the price
round(modified_duration; digits = 2)
```

At par, a one-percentage-point increase in yield implies a price decline of approximately 7.79%
under the linear approximation.

```@example bond
plot_price_yield(curve, slope) # hide
```

The price lies above the linear approximation on both sides of par, which reflects the convexity of
the price–yield curve. The approximation therefore understates the price for large changes in
yield in either direction.


## `bond_yield_excel`

`bond_yield_excel(settlement, maturity, rate, price, redemption; frequency = 2, basis = 0)` takes the
same arguments as Excel's `YIELD`, in the same order. `price` and `redemption` are per 100 of face
value. The following is the example in the
[`YIELD` documentation](https://support.microsoft.com/en-us/office/yield-function-f5f5ca43-c4bd-434f-8bd2-ed3c9727a4fe),
for which Excel reports a yield of 6.5%:

```@example bond
round(bond_yield_excel(Date(2008, 2, 15), Date(2016, 11, 15), 0.0575,
                       95.04287, 100.0; frequency = 2, basis = 0);
      digits = 6)
```

Coupon dates are counted back from maturity in whole periods. `basis` sets how days are counted
between the last coupon, the settlement date and the next coupon:

| `basis` | Day count |
|:---|:---|
| 0 | US 30/360 (the default) |
| 1 | Actual/actual |
| 2 | Actual/360 |
| 3 | Actual/365 |
| 4 | European 30/360 |

Between coupon dates the bases give slightly different fractions of a period, and therefore
slightly different yields:

```@example bond
settle, mature = Date(2024, 3, 1), Date(2029, 7, 15)
excel_yield(b) = bond_yield_excel(settle, mature, 0.045, 98.5, 100.0;
                                  basis = b)
yield_percent(b) = round(100 * excel_yield(b); digits = 4)
DataFrame(basis = 0:4, yield_percent = yield_percent.(0:4))
```

`frequency` must be 1, 2 or 4; the coupon rate must be zero or positive; settlement must come
before maturity. Each of these throws an `ArgumentError` otherwise.


## The two functions compared

When the day count gives the same fraction of a period, the two functions agree. Here settlement is
two 30/360 months after the last coupon, so 9 years and 10 months remain:

```@example bond
r6(v) = round(v; digits = 6)
(excel = r6(bond_yield_excel(Date(2024, 3, 15), Date(2034, 1, 15),
                             0.05, 95.0, 100.0)),
 years = r6(bond_yield(95.0, 100, 0.05, 10 - 2 / 12, 2)))
```

They differ in the final coupon period, where Excel uses simple interest and `bond_yield` keeps
compounding:

```@example bond
(excel = r6(bond_yield_excel(Date(2024, 1, 15), Date(2024, 4, 15),
                             0.04, 99.5, 100.0)),
 years = r6(bond_yield(99.5, 100, 0.04, 0.25, 2)))
```
