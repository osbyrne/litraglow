<img src="assets/icon.png" width="96" height="96" alt="">

# litraglow

A tiny macOS menu bar app for the Logitech Litra Glow (also works with the Litra Beam / Beam LX). Written in Rust,
native AppKit UI, no Electron.

- **Power** switch
- **Brightness** slider (percentage of the light's lumen range)
- **Warmth** slider (right = warmer; 6500 K → 2700 K in 100 K steps)
- Re-reads the light whenever the menu opens, so changes made with the light's own buttons show up
- Reconnects automatically if the light is unplugged and replugged
- Moving a slider while the light is off turns it on
- **Launch at Login** (when run from the `.app` bundle)

The menu bar icon is a lightbulb: filled = on, outline = off, slashed = no light found.

## Control Center (macOS 26+)

The app bundle carries Control Center controls. Add them from Control Center → **Edit Controls** (or System
Settings → Menu Bar → **Add Controls**) and search for "Litra":

| Control                 | What it does                                     |
| ----------------------- | ------------------------------------------------ |
| Litra Light             | Power toggle                                     |
| Litra Brightness        | Steps through 25 → 50 → 75 → 100 %               |
| Litra Warmth            | Steps through 2700 → 3500 → 4500 → 5500 → 6500 K |
| Litra Brighter / Dimmer | ±10 % brightness                                 |
| Litra Warmer / Cooler   | ∓400 K colour temperature                        |

Each shows the light's current level.

macOS offers third-party controls only as toggles and buttons, not sliders, so brightness and warmth come in two
button styles. Pick whichever you like.

The controls run in a sandboxed extension (`controls/LitraControls.swift`) that asks the menu bar app to do the work
over Darwin notifications (`src/controls.rs`). A tap launches the app if it isn't running. The controls show up only
after the bundled app has been run from `~/Applications` or `/Applications` at least once.

## Build & run

```sh
cargo run --release              # run directly
scripts/bundle.sh                # builds target/LitraGlow.app
uv run scripts/make_icon.py      # regenerate assets/icon.png from assets/icon-source.png
scripts/bundle.sh --install      # ...and copies it to ~/Applications
cargo test                       # unit tests
cargo test -- --ignored         # hardware round-trip against a connected light
```

Requires macOS 13+ (26+ for the Control Center controls) and Xcode: the controls extension and a small Swift shim
(`src/reload.swift`, built by `build.rs`) are written in Swift. `scripts/bundle.sh` signs with your "Apple Development"
identity when it finds one. Override it with `SIGN_IDENTITY`. Without one it signs ad hoc, and macOS may then refuse to
load the controls. The device protocol comes from the [`litra`](https://crates.io/crates/litra) crate; HID I/O runs on
a worker thread (`src/device.rs`), the menu lives in `src/ui.rs`, and the slider/unit conversions are in
`src/mapping.rs`.

Created in [T3 Code](https://t3.codes).

## License

MIT
