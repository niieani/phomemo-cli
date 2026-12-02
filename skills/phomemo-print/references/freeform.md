# Freeform labels

The library and examples are a starting point; design whatever the user asks for.

- **Text** (notes, lists, name stickers, signs): write Typst using the library's building blocks: `setup`, `pages` (one tear-off per page), `icon`, `with-badge`, `fit-size` and `line-of`.
- **QR codes**: `#import "@preview/tiaoma:0.3.0": qrcode`, then `qrcode("…", width: 22mm)`; see `examples/qr.typ`.
- **Illustrations**: any tool that makes an image, such as `imagegen` from a prompt, an SVG you write, or a Typst drawing. Prompt for bold black line art or silhouettes on pure white; 203 dpi drops fine detail and shading. Scale the result to exactly 384 dots wide, or place it 48 mm wide in Typst and render that.
- **Text size**: at least 8 pt (about 2 mm cap height) to stay readable on thermal paper.
