# Food labels

`food(icon, name, made:, use:, kind:)` in `typst/labels.typ`; `examples/food.typ` has a freezer and a fridge label.

- **Icon**: a Material Symbol for the food itself. `kind: "freezer"` or `"fridge"` adds the snowflake or fridge badge.
- **`made`**: `Frozen`, `Made` or `Opened`, then the date as `YYYY-MM-DD`, then amount or portions when the user gives them (`Frozen 2026-12-02 · 2×`).
- **`use`**: the first day the food is no longer good, printed after `USE BEFORE`.
  - Freezer: month precision, `Apr '27`, which means "use before 1 April". Round the shelf life down to a month start.
  - Fridge: the exact day with its weekday, `Sat 6 Dec`.
  - Work out the shelf life yourself, looking it up when unsure. The user's own date wins.
- **Name**: one line, capitals. Too long fails the render with `shorten`: offer a shorter name (`TIKKA MASALA` for chicken tikka masala).
