# tinyasr for CodeWalk

Dart bindings (CodeWalk's own) around an unmodified copy of the `tinyasr` crate.

- `native/`: crates.io `tinyasr` 0.1.0, package SHA-256
  `535bb570b41437c9e33f180bcd2a36182c0c6a312b115cfb6cdaa7f48ab85a22`. Its `src/` and
  `include/` equal commit `fe093cb214523821999dc66caca0a5ba0d87c07e` of
  <https://github.com/dkaraush/tinyasr>. GPL-3.0-or-later (`native/LICENSE`).
- `hook/build.dart`: builds it with Cargo for Android arm64, Linux x64 and arm64,
  Windows x64 and macOS arm64. Any other target gets no library, and the app then
  offers no tinyasr dictation. For Android it asks the linker for 16 KB pages, which
  Google Play requires (#737); the crate itself is unchanged.
- `rust-toolchain.toml`: the Rust version, installed by `rustup` on the first build.

The library and the models the app downloads change together: the model URLs in
`lib/shared/voice/stt_model_catalog.dart` are pinned to the commit above. To update,
replace `native/` with the new package, then review the header, the URLs and digests.
