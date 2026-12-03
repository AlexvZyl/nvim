# Release notes

## 2.0.0

Big one. Carts now **remember** their owner, and discounts stack — almost.

### Added

- `Cart:apply(code)` takes `WELCOME10`, `SUMMER` and `FIVER`.
- Receipts, one line per item, sorted by name.
- A queue for orders waiting to ship, see `playground/queue.lua`.

### Changed

- Tax is added **after** discounts, as the law asks.
- Totals round down to the cent.

### Fixed

- A fixed discount on a small cart no longer gives money back.

## Upgrading

```lua
local Cart = require("playground.shop")
local cart = Cart.new("ada")
cart:add("mug", 120, 2)
cart:apply("SUMMER")
print(table.concat(cart:receipt(), "\n"))
```

| Code | Kind | Value |
|---|---|---|
| `WELCOME10` | percent | 10% |
| `SUMMER` | percent | 25% |
| `FIVER` | fixed | 5 |
