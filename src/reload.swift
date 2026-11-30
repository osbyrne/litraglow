// Linked into the Rust app by build.rs: WidgetKit's ControlCenter API is Swift-only.

import WidgetKit

/// Asks Control Center to redraw this app's controls (no-op before macOS 26).
@_cdecl("litraglow_reload_controls")
public func litraglowReloadControls() {
    if #available(macOS 26.0, *) {
        ControlCenter.shared.reloadAllControls()
    }
}
