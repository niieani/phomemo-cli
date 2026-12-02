#import "../typst/labels.typ": *
#import "@preview/tiaoma:0.3.0": qrcode
#show: setup
#grid(columns: (22mm, 1fr), column-gutter: 2mm, align: horizon,
  qrcode("WIFI:T:WPA;S:Home;P:secret;;", width: 22mm),
  line-of([GUEST WI-FI], 12pt))
