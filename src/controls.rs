//! Link to the Control Center controls (`controls/LitraControls.swift`).
//!
//! The controls run in a sandboxed WidgetKit extension that can't reach the
//! light, so they talk to this app over Darwin notifications (notify(3)):
//!
//! - The app publishes the light's state as a packed `u64` in the state of the
//!   [`STATE`] name ([`State::bits`]); the extension reads it with
//!   `notify_get_state`.
//! - A command is a value set in the state of [`POWER`], [`BRIGHTNESS`] or
//!   [`TEMPERATURE`], followed by a post of that name. [`REFRESH`] carries no
//!   value and asks for the light to be re-read.
//!
//! After each publish whose content changed, the app asks Control Center to
//! redraw the controls (`reload.swift`).
//!
//! Keep the names and the bit layout in sync with the Swift side.

use objc2_foundation::NSString;
use std::ffi::{CStr, c_char, c_int, c_void};

const STATE: &CStr = c"com.osbyrne.litraglow.state";
const POWER: &CStr = c"com.osbyrne.litraglow.power";
const BRIGHTNESS: &CStr = c"com.osbyrne.litraglow.brightness";
const TEMPERATURE: &CStr = c"com.osbyrne.litraglow.temperature";
const REFRESH: &CStr = c"com.osbyrne.litraglow.refresh";

/// A request from a control.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Command {
    Refresh,
    Power(bool),
    /// 0–100 % of the light's lumen range.
    BrightnessPercent(u8),
    /// Not yet clamped to the light's range.
    Kelvin(u16),
}

/// What the controls show.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum State {
    NoLight,
    Light { on: bool, percent: u8, kelvin: u16 },
}

impl State {
    /// Layout: bit 0 = app running, bit 1 = light connected, bit 2 = on,
    /// bits 8–15 = brightness %, bits 16–31 = kelvin, bits 32–47 = sequence
    /// number (bumped on every publish, so the extension can wait for one).
    fn bits(self, seq: u16) -> u64 {
        let content = match self {
            State::NoLight => 0b001,
            State::Light {
                on,
                percent,
                kelvin,
            } => {
                0b011
                    | u64::from(on) << 2
                    | u64::from(percent.min(100)) << 8
                    | u64::from(kelvin) << 16
            }
        };
        content | u64::from(seq) << 32
    }
}

unsafe extern "C" {
    // libSystem (notify.h)
    fn notify_register_check(name: *const c_char, out_token: *mut c_int) -> u32;
    fn notify_set_state(token: c_int, state: u64) -> u32;
    fn notify_get_state(token: c_int, state: *mut u64) -> u32;
}

type Callback = unsafe extern "C-unwind" fn(
    center: *mut c_void,
    observer: *mut c_void,
    name: *const NSString,
    object: *const c_void,
    user_info: *const c_void,
);

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFNotificationCenterGetDarwinNotifyCenter() -> *mut c_void;
    fn CFNotificationCenterAddObserver(
        center: *mut c_void,
        observer: *const c_void,
        callback: Callback,
        name: *const NSString,
        object: *const c_void,
        suspension_behavior: isize,
    );
}

unsafe extern "C" {
    // reload.swift, built by build.rs
    fn litraglow_reload_controls();
}

fn token(name: &CStr) -> Option<c_int> {
    let mut token = 0;
    // SAFETY: valid C string and out-pointer.
    let status = unsafe { notify_register_check(name.as_ptr(), &mut token) };
    (status == 0).then_some(token)
}

/// The app's end of the link. Holding the registrations also keeps the names'
/// state alive in notifyd for as long as the app runs.
pub struct Link {
    state: Option<c_int>,
    power: Option<c_int>,
    brightness: Option<c_int>,
    temperature: Option<c_int>,
    seq: std::cell::Cell<u16>,
    last: std::cell::Cell<Option<State>>,
}

impl Link {
    pub fn new() -> Self {
        Self {
            state: token(STATE),
            power: token(POWER),
            brightness: token(BRIGHTNESS),
            temperature: token(TEMPERATURE),
            seq: Default::default(),
            last: Default::default(),
        }
    }

    /// Publishes `state` and, if it changed, has the controls redrawn.
    pub fn publish(&self, state: State) {
        let Some(token) = self.state else { return };
        let seq = self.seq.get().wrapping_add(1);
        self.seq.set(seq);
        // SAFETY: token came from notify_register_check.
        unsafe { notify_set_state(token, state.bits(seq)) };
        if self.last.replace(Some(state)) != Some(state) {
            // SAFETY: plain C entry point with no arguments.
            unsafe { litraglow_reload_controls() };
        }
    }

    fn value(token: Option<c_int>) -> Option<u64> {
        let mut value = 0;
        // SAFETY: token came from notify_register_check; valid out-pointer.
        (unsafe { notify_get_state(token?, &mut value) } == 0).then_some(value)
    }

    /// Decodes a posted notification name into a command.
    fn command(&self, name: &str) -> Option<Command> {
        let name = name.as_bytes();
        if name == REFRESH.to_bytes() {
            Some(Command::Refresh)
        } else if name == POWER.to_bytes() {
            Some(Command::Power(Self::value(self.power)? != 0))
        } else if name == BRIGHTNESS.to_bytes() {
            let percent = Self::value(self.brightness)?.min(100);
            Some(Command::BrightnessPercent(percent as u8))
        } else if name == TEMPERATURE.to_bytes() {
            let kelvin = Self::value(self.temperature)?.min(u64::from(u16::MAX));
            Some(Command::Kelvin(kelvin as u16))
        } else {
            None
        }
    }
}

/// Receives commands from the controls.
pub trait Handler {
    fn link(&self) -> &Link;
    fn handle(&self, command: Command);
}

/// Routes posted command names to `handler`, which must stay alive (and at
/// the same address) for the rest of the process.
pub fn observe<H: Handler>(handler: &'static H) {
    unsafe extern "C-unwind" fn callback<H: Handler>(
        _center: *mut c_void,
        observer: *mut c_void,
        name: *const NSString,
        _object: *const c_void,
        _user_info: *const c_void,
    ) {
        // The Darwin center delivers on the main thread's run loop; the
        // handler is main-thread-only, so refuse anything else.
        if objc2::MainThreadMarker::new().is_none() || name.is_null() {
            return;
        }
        // SAFETY: `observer` is the `&'static H` registered below; `name` is
        // a CFString, toll-free bridged with NSString.
        let (handler, name) = unsafe { (&*(observer as *const H), &*name) };
        if let Some(command) = handler.link().command(&name.to_string()) {
            handler.handle(command);
        }
    }

    // SAFETY: the observer outlives the registration ('static) and the
    // callback matches CFNotificationCallback.
    unsafe {
        let center = CFNotificationCenterGetDarwinNotifyCenter();
        for name in [REFRESH, POWER, BRIGHTNESS, TEMPERATURE] {
            let name = NSString::from_str(name.to_str().expect("ASCII"));
            CFNotificationCenterAddObserver(
                center,
                (handler as *const H).cast(),
                callback::<H>,
                &*name,
                std::ptr::null(),
                4, // CFNotificationSuspensionBehaviorDeliverImmediately
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bit_layout_matches_the_swift_side() {
        assert_eq!(State::NoLight.bits(0), 0b001);
        let bits = State::Light {
            on: true,
            percent: 75,
            kelvin: 4500,
        }
        .bits(0x1234);
        assert_eq!(bits & 0b111, 0b111);
        assert_eq!((bits >> 8) & 0xFF, 75);
        assert_eq!((bits >> 16) & 0xFFFF, 4500);
        assert_eq!((bits >> 32) & 0xFFFF, 0x1234);
        let off = State::Light {
            on: false,
            percent: 250,
            kelvin: 2700,
        }
        .bits(0);
        assert_eq!(off & 0b111, 0b011);
        assert_eq!((off >> 8) & 0xFF, 100, "percent is capped");
    }
}
