---
name: phomemo-print
description: Print labels and stickers on the Phomemo M02 thermal printer — food, cable, QR, text or illustration. Use when the user wants something printed or labelled.
---

# Phomemo M02 printing

## The printer

- 203 dpi, 384-dot (48 mm) print head, continuous sticker paper: a print is as long as its content.
- Pure black on white. Grey prints as speckle.
- A serrated tear edge, no cutter: every print is one piece the user tears off.
- `phomemo-printer print <png> --json` prints through the Phomemo Printer service. Images are exactly 384 dots wide.

## Layouts

Every print starts with about 8 mm of blank paper: the stretch between the print head and the tear edge, left over from the previous tear.

- **Tear-off**: one label per print, each its own page, for one or two labels. Labels are at least 12 mm tall (`tear-min`), so the torn piece is long enough to hold against the edge.
- **Sheet**: the same labels stacked down the roll as one print with dashed lines between, cut straight across with scissors (`flags(..., sheet: true)`, or `cut-sheet` for your own designs). Use it for three or more labels: it skips the 8 mm blank on each one and leaves no small pieces to tear. Sheet labels need no minimum height; one height for the whole set keeps the cuts even.
- **Strip**: labels run down the roll, three across, one print, cut with scissors. Each label can be long, so text is bigger and detail lines fit, at about twice the paper of a sheet and more cutting. Use it when labels need detail lines, or text would be unreadably small across the paper even after shortening. Tell the user why.

When the user asks to save paper, pick the layout that uses the least: a sheet over tear-offs and over a strip, shortened names over a strip. Render the candidates and compare the PNG heights when unsure.

## Steps

1. **Design** a `.typ` file in a scratch folder. Import the library by absolute path, `#import "<skill dir>/typst/labels.typ": *`, then `#show: setup`. Read the reference for the label type first:
   - food in the freezer or fridge: [references/food.md](references/food.md)
   - cables: [references/cables.md](references/cables.md)
   - anything else (notes, lists, names, QR codes, illustrations): [references/freeform.md](references/freeform.md)
2. **Render**: `scripts/render.sh <file.typ> <out-dir>` prints one PNG path per page. Done when it exits 0. A `shorten "…"` failure means a name is too long: offer the user a shorter name, then render again.
3. **Preview**: `scripts/preview.sh <preview.png> <label.png>...` stacks the labels with grey gaps between tear-offs. Show it and get the user's OK, except for a single one-line text label, which prints right away.
4. **Print** each PNG in order with `phomemo-printer print <png> --halftone threshold --json`; use `--halftone dither` instead for illustrations and photos, whose grey tones need it. Between tear-offs, tell the user to tear the last one off and wait for their go-ahead. Done when every label returned `"ok":true` or the user said stop. When a receipt's `batteryPercent` is 30 or lower, tell the user to charge the printer.

## Failures

`--json` returns `{"ok":false,"error":{"code":…}}`. Tell the user what to do, and reprint a failed label only after they confirm it did not come out:

- `paper_out`, `cover_open`, `overheated`: fix the printer.
- `service_unavailable`: start the service, `open -a "Phomemo Printer"`.
- `connection_failed`, `printer_not_found`: printer off, out of range, or connected to a phone.

## Icons

Material Symbols Rounded (filled), written `"ms:<name>"` with names from [fonts.google.com/icons](https://fonts.google.com/icons). `render.sh` downloads them; an unknown name fails the render, so pick another.
