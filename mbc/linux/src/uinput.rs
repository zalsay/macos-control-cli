use crate::{plan::Action, Result};
use evdev::{
    uinput::VirtualDevice, AbsInfo, AbsoluteAxisCode as Abs, AbsoluteAxisEvent, AttributeSet,
    InputEvent, KeyCode as Key, KeyEvent, RelativeAxisCode as Rel, RelativeAxisEvent,
    UinputAbsSetup,
};
use std::{fs::OpenOptions, io, thread::sleep, time::Duration};

fn open_error(e: io::Error) -> String {
    format!("cannot open /dev/uinput: {e}; check the uinput kernel module and device permissions")
}

pub fn execute(actions: &[Action]) -> Result<()> {
    let mut mouse = actions
        .iter()
        .any(|a| a.pointer() || matches!(a, Action::Scroll(..)))
        .then(mouse)
        .transpose()?;
    let mut keyboard = actions
        .iter()
        .any(|a| matches!(a, Action::Key(_) | Action::Type(_)))
        .then(keyboard)
        .transpose()?;
    let has_input = mouse.is_some() || keyboard.is_some();
    if has_input {
        // Allow udev and the desktop to attach to the newly created event devices.
        sleep(Duration::from_millis(500));
    }
    for action in actions {
        match action {
            Action::Move(x, y) => move_to(mouse.as_mut().unwrap(), *x, *y)?,
            Action::Click(x, y) => {
                let mouse = mouse.as_mut().unwrap();
                move_to(mouse, *x, *y)?;
                click(mouse)?;
            }
            Action::ClickCurrent => click(mouse.as_mut().unwrap())?,
            Action::Scroll(v, h) => mouse.as_mut().unwrap().emit(&[
                *RelativeAxisEvent::new(Rel::REL_WHEEL, i32::from(*v)),
                *RelativeAxisEvent::new(Rel::REL_HWHEEL, i32::from(*h)),
            ])?,
            Action::Key(key) => {
                let (code, mods) = chord(key).ok_or("unsupported local key")?;
                tap(keyboard.as_mut().unwrap(), code, &mods)?;
            }
            Action::Type(text) => {
                let keyboard = keyboard.as_mut().unwrap();
                for c in text.bytes() {
                    let (code, mods) = printable(c).ok_or("unsupported local character")?;
                    tap(
                        keyboard,
                        code,
                        if mods { &[Key::KEY_LEFTSHIFT] } else { &[] },
                    )?;
                }
            }
            Action::Status => {
                OpenOptions::new()
                    .read(true)
                    .write(true)
                    .open("/dev/uinput")
                    .map_err(open_error)?;
                println!("OK local /dev/uinput is accessible");
            }
        }
        if !matches!(action, Action::Status) {
            // Yield between operations on different devices before sending more input.
            sleep(Duration::from_millis(20));
        }
    }
    if has_input {
        // Do not remove the event devices immediately after the final write.
        sleep(Duration::from_millis(100));
    }
    Ok(())
}

fn mouse() -> Result<VirtualDevice> {
    let buttons: AttributeSet<Key> = [Key::BTN_LEFT].into_iter().collect();
    let wheels: AttributeSet<Rel> = [Rel::REL_WHEEL, Rel::REL_HWHEEL].into_iter().collect();
    // Start between percentage steps so that the kernel emits both axes on the
    // first move, even if the requested target is 0,0.
    let axis = |code| UinputAbsSetup::new(code, AbsInfo::new(1, 0, 10000, 0, 0, 0));
    Ok(VirtualDevice::builder()
        .map_err(open_error)?
        .name("MBC Virtual Mouse")
        .with_keys(&buttons)?
        .with_relative_axes(&wheels)?
        .with_absolute_axis(&axis(Abs::ABS_X))?
        .with_absolute_axis(&axis(Abs::ABS_Y))?
        .build()?)
}

fn keyboard() -> Result<VirtualDevice> {
    let keys: AttributeSet<Key> = (1..=127).map(Key).chain(FUNCTION_KEYS).collect();
    Ok(VirtualDevice::builder()
        .map_err(open_error)?
        .name("MBC Virtual Keyboard")
        .with_keys(&keys)?
        .build()?)
}

fn move_to(device: &mut VirtualDevice, x: u8, y: u8) -> io::Result<()> {
    device.emit(&[
        *AbsoluteAxisEvent::new(Abs::ABS_X, i32::from(x) * 100),
        *AbsoluteAxisEvent::new(Abs::ABS_Y, i32::from(y) * 100),
    ])
}

fn click(device: &mut VirtualDevice) -> io::Result<()> {
    tap(device, Key::BTN_LEFT, &[])
}

fn key_frame(code: Key, mods: &[Key], value: i32) -> Vec<InputEvent> {
    let event = |key| *KeyEvent::new(key, value);
    if value == 1 {
        mods.iter().copied().chain([code]).map(event).collect()
    } else {
        std::iter::once(code)
            .chain(mods.iter().rev().copied())
            .map(event)
            .collect()
    }
}

fn tap(device: &mut VirtualDevice, code: Key, mods: &[Key]) -> io::Result<()> {
    device.emit(&key_frame(code, mods, 1))?;
    device.emit(&key_frame(code, mods, 0))
}

const FUNCTION_KEYS: [Key; 24] = [
    Key::KEY_F1,
    Key::KEY_F2,
    Key::KEY_F3,
    Key::KEY_F4,
    Key::KEY_F5,
    Key::KEY_F6,
    Key::KEY_F7,
    Key::KEY_F8,
    Key::KEY_F9,
    Key::KEY_F10,
    Key::KEY_F11,
    Key::KEY_F12,
    Key::KEY_F13,
    Key::KEY_F14,
    Key::KEY_F15,
    Key::KEY_F16,
    Key::KEY_F17,
    Key::KEY_F18,
    Key::KEY_F19,
    Key::KEY_F20,
    Key::KEY_F21,
    Key::KEY_F22,
    Key::KEY_F23,
    Key::KEY_F24,
];

fn chord(s: &str) -> Option<(Key, Vec<Key>)> {
    let mut rest = s;
    let mut mods = Vec::new();
    while let Some((prefix, tail)) = rest.split_once('+') {
        let key = match prefix {
            "ctrl" => Key::KEY_LEFTCTRL,
            "shift" => Key::KEY_LEFTSHIFT,
            "alt" => Key::KEY_LEFTALT,
            "gui" | "cmd" => Key::KEY_LEFTMETA,
            _ => break, // A literal '+' is a valid key, even after a modifier.
        };
        if !mods.contains(&key) {
            mods.push(key);
        }
        rest = tail;
    }
    let code = match rest {
        "enter" | "return" => Key::KEY_ENTER,
        "esc" | "escape" => Key::KEY_ESC,
        "backspace" | "bs" => Key::KEY_BACKSPACE,
        "tab" => Key::KEY_TAB,
        "space" => Key::KEY_SPACE,
        "delete" | "del" => Key::KEY_DELETE,
        "right" => Key::KEY_RIGHT,
        "left" => Key::KEY_LEFT,
        "down" => Key::KEY_DOWN,
        "up" => Key::KEY_UP,
        "home" => Key::KEY_HOME,
        "end" => Key::KEY_END,
        "pageup" => Key::KEY_PAGEUP,
        "pagedown" => Key::KEY_PAGEDOWN,
        "capslock" => Key::KEY_CAPSLOCK,
        "printscreen" => Key::KEY_SYSRQ,
        "scrolllock" => Key::KEY_SCROLLLOCK,
        "pause" => Key::KEY_PAUSE,
        "insert" => Key::KEY_INSERT,
        _ if rest.len() == 1 => {
            let (code, shift) = printable(rest.as_bytes()[0])?;
            if shift && !mods.contains(&Key::KEY_LEFTSHIFT) {
                mods.push(Key::KEY_LEFTSHIFT);
            }
            code
        }
        _ => *FUNCTION_KEYS.get(
            rest.strip_prefix('f')?
                .parse::<usize>()
                .ok()?
                .checked_sub(1)?,
        )?,
    };
    Some((code, mods))
}

fn printable(c: u8) -> Option<(Key, bool)> {
    const ROWS: &[(&[u8], &[u8], &[Key])] = &[
        (
            b"`1234567890-=",
            b"~!@#$%^&*()_+",
            &[
                Key::KEY_GRAVE,
                Key::KEY_1,
                Key::KEY_2,
                Key::KEY_3,
                Key::KEY_4,
                Key::KEY_5,
                Key::KEY_6,
                Key::KEY_7,
                Key::KEY_8,
                Key::KEY_9,
                Key::KEY_0,
                Key::KEY_MINUS,
                Key::KEY_EQUAL,
            ],
        ),
        (
            b"qwertyuiop[]\\",
            b"QWERTYUIOP{}|",
            &[
                Key::KEY_Q,
                Key::KEY_W,
                Key::KEY_E,
                Key::KEY_R,
                Key::KEY_T,
                Key::KEY_Y,
                Key::KEY_U,
                Key::KEY_I,
                Key::KEY_O,
                Key::KEY_P,
                Key::KEY_LEFTBRACE,
                Key::KEY_RIGHTBRACE,
                Key::KEY_BACKSLASH,
            ],
        ),
        (
            b"asdfghjkl;'",
            b"ASDFGHJKL:\"",
            &[
                Key::KEY_A,
                Key::KEY_S,
                Key::KEY_D,
                Key::KEY_F,
                Key::KEY_G,
                Key::KEY_H,
                Key::KEY_J,
                Key::KEY_K,
                Key::KEY_L,
                Key::KEY_SEMICOLON,
                Key::KEY_APOSTROPHE,
            ],
        ),
        (
            b"zxcvbnm,./",
            b"ZXCVBNM<>?",
            &[
                Key::KEY_Z,
                Key::KEY_X,
                Key::KEY_C,
                Key::KEY_V,
                Key::KEY_B,
                Key::KEY_N,
                Key::KEY_M,
                Key::KEY_COMMA,
                Key::KEY_DOT,
                Key::KEY_SLASH,
            ],
        ),
    ];
    if c == b' ' {
        return Some((Key::KEY_SPACE, false));
    }
    for &(lower, upper, keys) in ROWS {
        if let Some(i) = lower.iter().position(|&v| v == c) {
            return Some((keys[i], false));
        }
        if let Some(i) = upper.iter().position(|&v| v == c) {
            return Some((keys[i], true));
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_chords_hold_modifiers_and_release_in_reverse_order() {
        let (code, mods) = chord("ctrl++").unwrap();
        assert_eq!(code, Key::KEY_EQUAL);
        assert_eq!(mods, [Key::KEY_LEFTCTRL, Key::KEY_LEFTSHIFT]);
        let actual = |value| {
            key_frame(code, &mods, value)
                .into_iter()
                .map(|e| (e.code(), e.value()))
                .collect::<Vec<_>>()
        };
        assert_eq!(actual(1), [(29, 1), (42, 1), (13, 1)]);
        assert_eq!(actual(0), [(13, 0), (42, 0), (29, 0)]);
        assert_eq!(chord("f24"), Some((Key::KEY_F24, vec![])));
        for c in 32..=126 {
            assert!(printable(c).is_some());
        }
    }
}
