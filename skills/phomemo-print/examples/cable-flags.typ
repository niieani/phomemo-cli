#import "../typst/labels.typ": *
#show: setup
#flags((
  ("ms:desktop_mac", ("Mac", "Studio")),
  ("ms:lan", [Switch #port(1)]),
  ("ms:router", [Router #port(3)]),
  ("ms:lightbulb", ("Hue", "Bridge")),
  ("ms:dns", "homebox"),
))
