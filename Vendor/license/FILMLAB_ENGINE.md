# SpektraLab source in FilmLab

This version uses [SpektraLab main on 10 December 2026](https://github.com/JamesQiu2005/SpektraLab/tree/cb4a6ef8c8041dfd54b3993c35f37f46c991ca22).
The snapshot merges the 2.4.3 release and contains additional work on the next version.
FilmLab is an independent GPL-3.0-or-later video application. It does not
include SpektraLab's RAW decoder or library helper binaries.

FilmLab modifications as of 12 December 2026

- The Metal backend in `src/gpu/metal_gpu.cpp` can compile bundled Metal source
  with safe math and precise functions. The upstream math probe stays enabled.
- `src/pipeline/pipeline.cpp` mixes the video frame seed into stochastic effects.
  The host can opt into upstream negative hue reconstruction in the optical
  print route. Existing grades retain the original optical route by default.
- `filmlab_compile.py` and `filmlab_resources.py` build the static engine, assemble
  runtime Metal source and generate the stock index. The original and product
  data files stay in their respective source directories. The application
  combines them during packaging with the calibrated colour filter packs.

The upstream GPL, profile license and notice are included alongside this file.
For sources, fitting methods and aliases, see `engine/PRODUCT_PROFILES_NOTICE.md`
in the built application or `Vendor/engine/resources_product/NOTICE.md` in source.
