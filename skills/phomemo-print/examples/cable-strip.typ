#import "../typst/labels.typ": *
#show: setup
#strip((
  ("ms:desktop_mac", "Mac Studio", ([Switch #port(1) ⇄ Mac Studio],)),
  ("ms:router", [Router #port(3)], ("uplink", [Router #port(3) ⇄ Switch #port(5)])),
  ("ms:dns", "homebox", ("VLAN 30", [Router #port(2) ⇄ homebox])),
))
