// Phomemo M02 label library. 203 dpi, 384-dot (48 mm) print head, continuous paper.
// Render with scripts/render.sh, which supplies the font, the icon cache and the ppi.
//
// Every one-per-print label is one page: `pages(...)` puts a page break between
// labels, and render.sh writes one PNG per page. Pages are as tall as their content
// plus a hairline `pad`: the printer's own geometry already leaves blank paper around
// each tear-off (about 8 mm before it, the CLI's feed after it).
//
// Icons are Material Symbols Rounded (filled, weight 700), named "ms:<name>",
// e.g. "ms:skillet". render.sh downloads every "ms:<name>" it finds in the source.

#let head = 48mm          // printable width
#let pad = 0.5mm          // blank paper above and below one-per-print content
#let side = 1.5mm         // left and right margin
#let font = "Google Sans Flex"

#let setup(body) = {
  set page(width: head, height: auto, margin: (x: side, y: pad), fill: white)
  set text(font: font, weight: 800, fill: black, size: 10pt)
  set par(leading: 0.2em, spacing: 0pt)
  body
}

// One label per page.
#let pages(..labels) = labels.pos().intersperse(pagebreak()).join()

// ── Icons ────────────────────────────────────────────────────────────────────

#let icon-path(name) = {
  assert(name.starts-with("ms:"), message: "icon names look like \"ms:skillet\", got " + repr(name))
  sys.inputs.at("icons", default: "icons") + "/" + name.slice(3) + ".svg"
}

#let icon(name, size, color: black) = {
  let svg = read(icon-path(name))
  if color != black { svg = svg.replace("<path ", "<path fill=\"" + color.to-hex() + "\" ") }
  image(bytes(svg), format: "svg", width: size, height: size)
}

// Small inverted circle overlaid on an icon's bottom-right corner (freezer, fridge, …).
#let with-badge(main, badge, size) = box(width: size, height: size, {
  place(center + horizon, icon(main, size))
  let b = size * 0.46
  place(bottom + right, dx: b * 0.12, dy: b * 0.12,
    circle(radius: b / 2, fill: black, stroke: (b * 0.1) + white,
      align(center + horizon, icon(badge, b * 0.66, color: white))))
})

// ── Port numbers ─────────────────────────────────────────────────────────────

// A port number drawn inside a simplified RJ45 jack, so "Router #port(3)" reads as
// port 3 of the router, not a third router. Sized to the surrounding text.
// scale: 1 inline next to a name; larger when the port sits on its own line.
#let port(n, scale: 1) = context {
  let cap = measure[0].height * scale
  let h = cap * 1.3
  let w = calc.max(h * 1.1, measure(text(size: 0.62em * scale, str(n))).width + h * 0.5)
  let step = h * 0.74
  let inset = w * 0.2
  box(baseline: h - cap * 1.12 / scale, width: w, height: h, {
    place(polygon(fill: black,
      (0pt, 0pt), (w, 0pt), (w, step), (w - inset, step), (w - inset, h), (inset, h), (inset, step), (0pt, step)))
    place(top + center, dy: h * 0.1, text(fill: white, size: 0.62em * scale, str(n)))
  })
}

// ── Text fitting ─────────────────────────────────────────────────────────────

// Largest size in [min, max] at which every line fits `width` on one line.
// Fails when even `min` is too wide: shorten the text instead of wrapping it.
#let fit-size(lines, width, max: 16pt, min: 8pt, stretch: 100%, what: "text") = {
  let size = max
  let too-wide(s) = lines.any(l => measure(text(size: s, stretch: stretch, l)).width > width)
  while size > min and too-wide(size) { size -= 0.25pt }
  if too-wide(size) {
    let widest = lines.sorted(key: l => measure(text(size: min, stretch: stretch, l)).width).last()
    panic(what + " does not fit at " + repr(min) + ": shorten " + repr(widest))
  }
  size
}

#let line-of(body, size, stretch: 100%) = box(text(size: size, stretch: stretch, body))

// ── Food: freezer and fridge ─────────────────────────────────────────────────

// kind: "freezer" or "fridge". made: "FROZEN 2026-12-02" style line.
// use: the first day it is no longer good, already formatted ("APR '27", "SAT 6 DEC").
#let food(food-icon, name, made: none, use: none, kind: "freezer") = context {
  let badge = if kind == "freezer" { "ms:ac_unit" } else if kind == "fridge" { "ms:kitchen" } else {
    panic("kind must be freezer or fridge, got " + repr(kind))
  }
  let ic = 12mm
  let gap = 2.5mm
  let w = head - 2 * side - ic - gap
  let name-size = fit-size((upper(name),), w, max: 15pt, min: 10pt, what: "name")
  let use-line = [#text(size: 0.5em)[USE BEFORE] #upper(use)]
  grid(columns: (ic, w), column-gutter: gap, align: horizon,
    with-badge(food-icon, badge, ic),
    stack(spacing: 1mm,
      if made != none { line-of(upper(made), fit-size((upper(made),), w, max: 7pt, min: 5pt, what: "made line")) },
      line-of(upper(name), name-size),
      if use != none { line-of(use-line, fit-size((use-line,), w, max: 13pt, min: 9pt, what: "use line")) },
    ))
}

// ── Cable flags: one per print ───────────────────────────────────────────────

// Icon and a big name (one or two lines) on the left, blank wrap tail on the right.
// tail: blank length that wraps the cable. Names use the font's narrow width (75%)
// so short names stay large; a name that does not fit at `min` fails: shorten it.
// size: pass one size for a whole set so the set looks even (`flags` does this).
#let flag-icon = 7mm
#let flag-gap = 1.2mm
#let flag-stretch = 75%
#let flag-text-width(tail) = head - 2 * side - tail - flag-icon - flag-gap

#let flag-size(items, tail: 20mm, max: 16pt, min: 9pt) = fit-size(
  items.map(((_, lines)) => lines).flatten(), flag-text-width(tail),
  max: max, min: min, stretch: flag-stretch, what: "flag")

#let flag(ic, lines, tail: 20mm, size: auto) = context {
  let lines = if type(lines) == array { lines } else { (lines,) }
  let s = if size == auto { flag-size(((ic, lines),), tail: tail) } else { size }
  grid(columns: (flag-icon, flag-text-width(tail)), column-gutter: flag-gap, align: horizon,
    icon(ic, flag-icon), stack(spacing: 0.6mm, ..lines.map(l => line-of(l, s, stretch: flag-stretch))))
}

// Shortest label worth tearing off: the printer adds ~8 mm of blank before it, and a
// piece much shorter than ~20 mm in total is hard to hold against the tear edge.
#let tear-min = 12mm

// Gives every label the tallest label's height (at least `min`), content centred.
// Call inside `context`: it measures.
#let even-height(labels, min: tear-min) = {
  let h = calc.max(min, ..labels.map(l => measure(block(width: head - 2 * side, l)).height))
  labels.map(l => block(width: 100%, height: h, align(horizon, l)))
}

// One continuous print: labels stacked down the roll, dashed cut lines between.
#let cut-sheet(labels) = labels.intersperse(
  block(above: 1mm, below: 1mm, line(length: 100%, stroke: (thickness: 0.25mm, dash: "dashed")))).join()

// A set of flags at one text size and one height: one tear-off per page, or with
// `sheet: true` one continuous print to cut with scissors.
#let flags(items, tail: 20mm, sheet: false) = context {
  let s = flag-size(items, tail: tail)
  let labels = even-height(items.map(((ic, lines)) => flag(ic, lines, tail: tail, size: s)),
    min: if sheet { 0mm } else { tear-min })
  if sheet { cut-sheet(labels) } else { pages(..labels) }
}

// ── Along the roll: batch sheet, cut with scissors ───────────────────────────

// Each label is drawn horizontally (length × across), rotated to run down the roll,
// `per-row` across the paper. Dashed lines mark the cuts.
#let strip(items, per-row: 3, length: 80mm, tail: 24mm, title: 15pt, sub: 7pt) = context {
  let across = head / per-row
  let content = length - tail
  let one((ic, ttl, ..rest)) = {
    let subs = rest.at(0, default: ())
    let w = content - 1.5mm - 10mm - 1.5mm
    box(width: length, height: across, inset: (left: 1.5mm), align(horizon,
      grid(columns: (10mm, w), column-gutter: 1.5mm, align: horizon,
        icon(ic, 10mm),
        stack(spacing: 1mm, line-of(ttl, fit-size((ttl,), w, max: title, min: 10pt, what: "title")),
          ..subs.map(l => line-of(l, fit-size((l,), w, max: sub, min: 5.5pt, what: "sub line")))))))
  }
  let cut = (thickness: 0.3mm, dash: "dashed")
  set page(margin: 0mm)
  grid(columns: (across,) * per-row, stroke: cut,
    ..items.map(it => box(width: across, height: length, rotate(90deg, reflow: true, one(it)))))
}
