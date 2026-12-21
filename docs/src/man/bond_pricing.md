# Bond yields

Two functions compute the yield to maturity of a fixed-coupon bond from its price:

- [`bond_yield`](@ref) takes the time to maturity in years.
- [`bond_yield_excel`](@ref) takes settlement and maturity dates and a day-count basis, and
  reproduces Excel's `YIELD` function.

Both solve for the yield numerically (Brent's method) and return it as a decimal: 0.05 is 5%.

```@setup bond
using FinanceRoutines, Dates
include(pkgdir(FinanceRoutines, "docs", "figtheme.jl"))

function plot_price_yield(curve, slope)
    x = 100 .* curve.yield
    tangent(xp) = 100 + slope * (xp / 100 - 0.05)
    figure("bond_price_yield"; alt = "Price of a 10-year 5% bond against its yield, with the duration line at par", size = (700, 400)) do fig, mode, colors, ink
        ax = Axis(fig[1, 1]; title = "Price and yield of a 10-year 5% bond",
            subtitle = "Semiannual coupons, price per 100 of face value. Dashed: the duration line at par.",
            xlabel = "Yield to maturity", xticks = 0:2:12, xtickformat = v -> string.(round.(Int, v)) .* "%",
            yticks = 40:20:160)
        lines!(ax, [0.0, 12.0], tangent.([0.0, 12.0]); color = colors[2], linestyle = :dash, linewidth = 1.5)
        lines!(ax, x, curve.price; color = colors[1])
        scatter!(ax, [5.0], [100.0]; color = colors[1], markersize = 10)
        text!(ax, 5.0, 100.0; text = "Par: price 100, yield 5%", color = ink.text, fontsize = 12,
            align = (:left, :bottom), offset = (8, 4))
        text!(ax, x[1], curve.price[1]; text = "Price", color = colors[1], font = :bold, fontsize = 12,
            align = (:left, :center), offset = (6, 0))
        text!(ax, 12.0, tangent(12.0); text = "Duration line", color = colors[2], font = :bold, fontsize = 12,
            align = (:left, :center), offset = (6, 0))
        xlims!(ax, -0.3, 14.6); ylims!(ax, 40, 160)
    end
end
```

## `bond_yield`

`bond_yield(price, face_value, coupon_rate, years_to_maturity, frequency)`:

- `price` and `face_value` in the same units (per 100, per 1,000, ...);
- `coupon_rate` as an annual decimal (0.05 for 5%);
- `years_to_maturity`, which can be fractional;
- `frequency`, the number of coupons a year (2 for semiannual).

A bond priced at par yields its coupon rate:

```@example bond
bond_yield(100, 100, 0.05, 10, 2)
```

A 5% bond with 3.5 years left, priced 950 per 1,000 of face value:

```@example bond
y = bond_yield(950, 1000, 0.05, 3.5, 2)
```

The yield is a nominal annual rate compounded `frequency` times a year, the usual bond quote. The
effective annual rate is higher:

```@example bond
(1 + y / 2)^2 - 1
```

When `years_to_maturity × frequency` is not a whole number, the function counts coupon dates back
from maturity. With 3.4 periods left, four coupons remain, the next one 0.4 periods away. `price`
is then the clean price: the accrued interest of the 0.6 period already elapsed is not part of it.

Negative yields are allowed. The search starts on the bracket (−50%, 100%); pass `bracket` to change
it.


## The price-yield curve

Computing the yield over a grid of prices traces the curve of a 10-year 5% semiannual bond. At a
price of 150 the yield is zero: the bond pays back exactly its 20 coupons of 2.50 and the 100 of
principal.

```@example bond
prices = 60:0.5:150
curve = (price = collect(prices),
         yield = [bond_yield(p, 100, 0.05, 10, 2) for p in prices])
extrema(curve.yield)
```

The slope of the curve at par gives the duration. A small change in price around 100 and the change
in yield it implies:

```@example bond
h = 0.01
yield_at(p) = bond_yield(p, 100, 0.05, 10, 2)
slope = 2h / (yield_at(100 + h) - yield_at(100 - h))
modified_duration = -slope / 100
```

A one-point rise in the yield (0.01) lowers the price by about that many percent.

```@example bond
plot_price_yield(curve, slope) # hide
```

The curve lies above the duration line on both sides: this is convexity. When yields fall the price
rises by more than duration predicts, and when yields rise it falls by less, so the duration line
understates the price for large moves in either direction.


## `bond_yield_excel`

`bond_yield_excel(settlement, maturity, rate, price, redemption; frequency = 2, basis = 0)` takes the
same arguments as Excel's `YIELD`, in the same order. `price` and `redemption` are per 100 of face
value. This is the example in Excel's documentation, where `YIELD` gives 6.5%:

```@example bond
bond_yield_excel(Date(2008, 2, 15), Date(2016, 11, 15), 0.0575, 95.04287, 100.0;
                 frequency = 2, basis = 0)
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

Between coupon dates the bases give slightly different fractions of a period, so slightly
different yields:

```@example bond
settle, mature = Date(2024, 3, 1), Date(2029, 7, 15)
excel_yield(b) = bond_yield_excel(settle, mature, 0.045, 98.5, 100.0; basis = b)
[(basis = b, yield = excel_yield(b)) for b in 0:4]
```

`frequency` must be 1, 2 or 4; the coupon rate must be zero or positive; settlement must come
before maturity. Each of these throws an `ArgumentError` otherwise.


## The two functions compared

When the day count gives the same fraction of a period, the two functions agree. Here settlement is
two 30/360 months after the last coupon, so 9 years and 10 months remain:

```@example bond
(excel = bond_yield_excel(Date(2024, 3, 15), Date(2034, 1, 15),
                          0.05, 95.0, 100.0),
 years = bond_yield(95.0, 100, 0.05, 10 - 2 / 12, 2))
```

They differ in the last coupon period. There Excel uses simple interest, while `bond_yield` keeps
compounding:

```@example bond
(excel = bond_yield_excel(Date(2024, 1, 15), Date(2024, 4, 15),
                          0.04, 99.5, 100.0),
 years = bond_yield(99.5, 100, 0.04, 0.25, 2))
```
