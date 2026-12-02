# Cable labels

`flags` and `strip` in `typst/labels.typ`; see `examples/cable-flags.typ` and `examples/cable-strip.typ`.

- **The big text names where the other end of the cable goes.** That is the question someone holding a loose cable has.
- **Flags** (`flags`): an icon and a big name of one or two lines, with a blank tail on the right that wraps around the cable. `tail:` defaults to 20 mm; thick cables need about their circumference (Cat6A ≈ 24 mm). `flags` gives the whole set one text size and one height so it looks even. For a set of three or more, use `sheet: true`.
- **Strip** (`strip`): for labels that need detail lines under the name (`Router 3 ⇄ Switch 5`), or a big batch. Each detail goes on its own line.
- **Port numbers** go in `port(n)`, a number inside a small RJ45 jack, so `Router` with `port(3)` reads as port 3 of the router. In flags, put the port on its own line, enlarged: `("Router", port(3, scale: 1.7))`; it rarely fits beside the name. Plain numbers stay plain where they are part of a name (`Switch 1` as the first switch).
- Label both ends of a cable. Each end's big text names the other end; the detail lines are the same on both.
