// Control Center controls for Litra Glow (a WidgetKit extension, macOS 26+).
//
// The extension never touches the light itself: it is sandboxed and short-lived,
// so it asks the menu bar app to act, over Darwin notifications (notify(3)).
// The protocol is defined in src/controls.rs; keep the two files in sync.

import AppIntents
import AppKit
import SwiftUI
import WidgetKit
import notify

// MARK: - Link to the menu bar app

enum Link {
    static let appBundleID = "com.osbyrne.litraglow"
    /// The app publishes `LightState` bits here; read with `notify_get_state`.
    static let state = "com.osbyrne.litraglow.state"
    /// Commands: the value goes in the name's state, then the name is posted.
    static let power = "com.osbyrne.litraglow.power"             // 0 or 1
    static let brightness = "com.osbyrne.litraglow.brightness"   // percent, 0...100
    static let temperature = "com.osbyrne.litraglow.temperature" // kelvin
    /// Asks the app to re-read the light and republish its state.
    static let refresh = "com.osbyrne.litraglow.refresh"

    static let brightnessPresets = [25, 50, 75, 100]
    static let kelvinPresets = [2700, 3500, 4500, 5500, 6500]
    static let brightnessStep = 10
    static let kelvinStep = 400

    static func readState() -> LightState {
        var token: Int32 = 0
        guard notify_register_check(state, &token) == NOTIFY_STATUS_OK else { return .offline }
        defer { notify_cancel(token) }
        var bits: UInt64 = 0
        notify_get_state(token, &bits)
        return LightState(bits: bits)
    }

    static func post(_ name: String, value: UInt64? = nil) {
        if let value {
            var token: Int32 = 0
            guard notify_register_check(name, &token) == NOTIFY_STATUS_OK else { return }
            notify_set_state(token, value)
            notify_cancel(token)
        }
        notify_post(name)
    }

    static var appIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: appBundleID).isEmpty
    }

    /// Polls until the app publishes a state newer than `seq` (or gives up).
    static func waitForUpdate(after seq: UInt16, timeout: Duration) async -> LightState {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var latest = readState()
        while latest.seq == seq && latest.running && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
            latest = readState()
        }
        return latest
    }

    /// Fresh state: the light's own buttons may have changed it since the app
    /// last looked, so ask for a re-read and wait briefly for the answer.
    static func freshState() async -> LightState {
        guard appIsRunning else { return .offline }
        let before = readState()
        post(refresh)
        return await waitForUpdate(after: before.seq, timeout: .milliseconds(500))
    }

    /// Launches the menu bar app if needed; true once it is publishing state.
    static func ensureApp() async -> Bool {
        if !appIsRunning {
            // This extension lives in LitraGlow.app/Contents/PlugIns/.
            let app = Bundle.main.bundleURL
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: config)
        }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !readState().running && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return readState().running
    }

    /// Sends a command whose value is computed from the current state, then
    /// waits until the app reports the result, so the control redraws with the
    /// new value rather than the old one. The app clamps values to the light.
    static func send(_ name: String, value: (LightState) -> Int) async {
        guard await ensureApp() else { return }
        let before = readState()
        post(name, value: UInt64(max(value(before), 0)))
        _ = await waitForUpdate(after: before.seq, timeout: .seconds(1))
    }
}

/// Mirror of `State::bits` in src/controls.rs.
struct LightState: Sendable {
    var running: Bool   // the app is up and has published
    var connected: Bool // ...and it can talk to a light
    var on: Bool
    var percent: Int
    var kelvin: Int
    var seq: UInt16

    init(bits: UInt64) {
        running = bits & 1 != 0
        connected = bits & 2 != 0
        on = bits & 4 != 0
        percent = Int((bits >> 8) & 0xFF)
        kelvin = Int((bits >> 16) & 0xFFFF)
        seq = UInt16((bits >> 32) & 0xFFFF)
    }

    static let offline = LightState(bits: 0)
    static let preview = LightState(bits: 0b111 | 75 << 8 | 4500 << 16) // on, 75 %, 4500 K

    /// Shown instead of a value when there is nothing to control.
    var problem: String? {
        if !running { return "App not running" }
        if !connected { return "No light" }
        return nil
    }

    var brightnessText: String { problem ?? (on ? "\(percent)%" : "Off") }
    var kelvinText: String { problem ?? "\(kelvin) K" }

    /// The next preset above the current value, wrapping to the first.
    static func next(after value: Int, in presets: [Int]) -> Int {
        presets.first { $0 > value } ?? presets[0]
    }
}

struct LightProvider: ControlValueProvider {
    var previewValue: LightState { .preview }
    func currentValue() async throws -> LightState { await Link.freshState() }
}

// MARK: - Intents

struct SetPowerIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Turn Litra Light On or Off"
    static let isDiscoverable = false

    @Parameter(title: "On") var value: Bool

    func perform() async throws -> some IntentResult {
        await Link.send(Link.power) { _ in value ? 1 : 0 }
        return .result()
    }
}

struct CycleBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Cycle Litra Brightness"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        // A light that is off turns on (the app does that for any brightness change).
        await Link.send(Link.brightness) { LightState.next(after: $0.percent, in: Link.brightnessPresets) }
        return .result()
    }
}

struct CycleWarmthIntent: AppIntent {
    static let title: LocalizedStringResource = "Cycle Litra Warmth"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await Link.send(Link.temperature) { LightState.next(after: $0.kelvin, in: Link.kelvinPresets) }
        return .result()
    }
}

struct StepBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Step Litra Brightness"
    static let isDiscoverable = false

    @Parameter(title: "Brighter") var up: Bool

    init() {}
    init(up: Bool) { self.up = up }

    func perform() async throws -> some IntentResult {
        let step = Link.brightnessStep
        // Move to the next multiple of the step, so taps land on 10, 20, 30…
        await Link.send(Link.brightness) { state in
            up ? (state.percent / step + 1) * step : ((state.percent + step - 1) / step - 1) * step
        }
        return .result()
    }
}

struct StepWarmthIntent: AppIntent {
    static let title: LocalizedStringResource = "Step Litra Warmth"
    static let isDiscoverable = false

    @Parameter(title: "Warmer") var warmer: Bool

    init() {}
    init(warmer: Bool) { self.warmer = warmer }

    func perform() async throws -> some IntentResult {
        await Link.send(Link.temperature) { $0.kelvin + (warmer ? -Link.kelvinStep : Link.kelvinStep) }
        return .result()
    }
}

// MARK: - Controls

private func valueLabel(_ title: String, _ value: String, _ symbol: String) -> some View {
    Label {
        Text(title)
        Text(value)
    } icon: {
        Image(systemName: symbol)
    }
}

struct PowerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.power", provider: LightProvider()) { state in
            ControlWidgetToggle(isOn: state.on, action: SetPowerIntent()) {
                Label("Litra Glow", systemImage: "lightbulb")
            } valueLabel: { isOn in
                Label {
                    Text(state.problem ?? (isOn ? "On" : "Off"))
                } icon: {
                    Image(systemName: isOn ? "lightbulb.fill" : "lightbulb")
                }
            }
        }
        .displayName("Litra Light")
        .description("Turn the light on or off.")
    }
}

struct BrightnessCycleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.brightness", provider: LightProvider()) { state in
            ControlWidgetButton(action: CycleBrightnessIntent()) {
                valueLabel("Brightness", state.brightnessText, "sun.max.fill")
            }
        }
        .displayName("Litra Brightness")
        .description("Step through 25, 50, 75 and 100% brightness.")
    }
}

struct WarmthCycleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.warmth", provider: LightProvider()) { state in
            ControlWidgetButton(action: CycleWarmthIntent()) {
                valueLabel("Warmth", state.kelvinText, "thermometer.medium")
            }
        }
        .displayName("Litra Warmth")
        .description("Step through 2700, 3500, 4500, 5500 and 6500 K.")
    }
}

struct BrighterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.brighter", provider: LightProvider()) { state in
            ControlWidgetButton(action: StepBrightnessIntent(up: true)) {
                valueLabel("Brighter", state.brightnessText, "sun.max.fill")
            }
        }
        .displayName("Litra Brighter")
        .description("Raise the brightness by 10%.")
    }
}

struct DimmerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.dimmer", provider: LightProvider()) { state in
            ControlWidgetButton(action: StepBrightnessIntent(up: false)) {
                valueLabel("Dimmer", state.brightnessText, "sun.min")
            }
        }
        .displayName("Litra Dimmer")
        .description("Lower the brightness by 10%.")
    }
}

struct WarmerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.warmer", provider: LightProvider()) { state in
            ControlWidgetButton(action: StepWarmthIntent(warmer: true)) {
                valueLabel("Warmer", state.kelvinText, "thermometer.high")
            }
        }
        .displayName("Litra Warmer")
        .description("Lower the colour temperature by 400 K.")
    }
}

struct CoolerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.osbyrne.litraglow.control.cooler", provider: LightProvider()) { state in
            ControlWidgetButton(action: StepWarmthIntent(warmer: false)) {
                valueLabel("Cooler", state.kelvinText, "thermometer.low")
            }
        }
        .displayName("Litra Cooler")
        .description("Raise the colour temperature by 400 K.")
    }
}

@main
struct LitraControls: WidgetBundle {
    var body: some Widget {
        PowerControl()
        BrightnessCycleControl()
        WarmthCycleControl()
        BrighterControl()
        DimmerControl()
        WarmerControl()
        CoolerControl()
    }
}
