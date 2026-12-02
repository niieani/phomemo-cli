#import "../typst/labels.typ": *
#show: setup
// A set: one continuous print, cut across with scissors. Drop `sheet: true` for tear-offs.
#flags(sheet: true, (
  ("ms:desktop_mac", ("Mac", "Studio")),
  ("ms:lan", ("Switch", port(1, scale: 1.7))),
  ("ms:router", ("Router", port("WAN", scale: 1.7))),
  ("ms:lightbulb", ("Hue", "Bridge")),
))
