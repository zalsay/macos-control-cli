use crate::Result;

pub const HELP: &str = "mbc — Linux local virtual input or pilot-2 BLE
Usage: mbc [--local | [--adapter hciN] [--device AA:BB:CC:DD:EE:FF]] <operations> [--dry-run]
  --local               Use /dev/uinput for this machine; Bluetooth is not required
  --list-devices        List paired Bluetooth devices without starting a scan
  --status              Check /dev/uinput access in local mode, or read firmware status
  --move x,y            Move to integer screen percentages (0–100)
  --click [x,y]         Click there, at the last command target, or at the current pointer
  --type TEXT           Type US keyboard ASCII; accepts newline and tab
  --key KEY             Send a key or chord (e.g. enter, ctrl+a)
  --scroll v[,h]        Wheel ticks (−127…127); positive is up/right
  --dry-run             Print the validated plan without accessing any input backend
  -h, --help            Show this help
Default BLE mode requires a paired pilot-2. BLE pointer commands require local
X11, one active output and firmware supporting screen width height.
Operations run in order and stop at the first failure, with no automatic retry.
";

#[derive(Debug)]
pub enum Action {
    Move(u8, u8),
    Click(u8, u8),
    ClickCurrent,
    Type(String),
    Key(String),
    Scroll(i8, i8),
    Status,
}
impl Action {
    pub fn preview(&self) -> String {
        match self {
            Self::Move(x, y) => format!("move {x} {y}"),
            Self::Click(x, y) => format!("click {x} {y}"),
            Self::ClickCurrent => "click <current-position>".into(),
            Self::Type(s) => format!("type {s}"),
            Self::Key(s) => format!("key {s}"),
            Self::Scroll(v, h) => format!("scroll {v} {h}"),
            Self::Status => "status".into(),
        }
    }
    pub fn pointer(&self) -> bool {
        matches!(self, Self::Move(..) | Self::Click(..) | Self::ClickCurrent)
    }
}

#[derive(Default)]
pub struct Plan {
    pub help: bool,
    pub dry_run: bool,
    pub list: bool,
    pub local: bool,
    pub adapter: Option<String>,
    pub device: Option<bluer::Address>,
    pub actions: Vec<Action>,
}

pub fn parse<'a>(args: impl Iterator<Item = &'a str>) -> Result<Plan> {
    let mut args = args.peekable();
    let mut plan = Plan {
        help: args.peek().is_none(),
        ..Plan::default()
    };
    let mut previous = None;
    while let Some(flag) = args.next() {
        let missing = || format!("{flag} needs an argument");
        match flag {
            "--help" | "-h" => {
                plan.help = true;
                return Ok(plan);
            }
            "--dry-run" => plan.dry_run = true,
            "--list-devices" => plan.list = true,
            "--local" => plan.local = true,
            "--adapter" if plan.adapter.is_none() => {
                let name = args.next().ok_or_else(missing)?;
                let index = name.strip_prefix("hci").unwrap_or("");
                if index.is_empty() || !index.bytes().all(|b| b.is_ascii_digit()) || index.len() > 8
                {
                    return Err("invalid adapter name (expected hciN)".into());
                }
                plan.adapter = Some(name.into());
            }
            "--device" if plan.device.is_none() => {
                let address = args.next().ok_or_else(missing)?;
                if address.len() != 17 {
                    return Err("invalid Bluetooth address".into());
                }
                plan.device = Some(address.parse().map_err(|_| "invalid Bluetooth address")?);
            }
            "--move" => {
                let (x, y) = point(args.next().ok_or_else(missing)?)?;
                previous = Some((x, y));
                plan.actions.push(Action::Move(x, y));
            }
            "--click" => {
                if args
                    .peek()
                    .is_some_and(|s| !s.starts_with("--") && *s != "-h")
                {
                    previous = Some(point(args.next().unwrap())?);
                }
                plan.actions
                    .push(previous.map_or(Action::ClickCurrent, |(x, y)| Action::Click(x, y)));
            }
            "--type" => add_text(args.next().ok_or_else(missing)?, &mut plan.actions)?,
            "--key" => plan
                .actions
                .push(Action::Key(key(args.next().ok_or_else(missing)?)?)),
            "--scroll" => {
                let raw = args.next().ok_or_else(missing)?;
                let (v, h) = raw.split_once(',').unwrap_or((raw, "0"));
                let delta = |s: &str| number(s, -127, 127).map(|n| n as i8);
                plan.actions.push(Action::Scroll(delta(v)?, delta(h)?));
            }
            "--status" => plan.actions.push(Action::Status),
            _ => return Err("unknown or duplicate option; run mbc --help".into()),
        }
        if plan.actions.len() > 256 {
            return Err("plan exceeds 256 packets".into());
        }
    }
    if plan.list
        && (plan.dry_run || plan.device.is_some() || plan.local || !plan.actions.is_empty())
    {
        return Err("--list-devices may only be combined with --adapter".into());
    }
    if plan.local && (plan.adapter.is_some() || plan.device.is_some() || plan.list) {
        return Err(
            "--local cannot be combined with Bluetooth device selection or --list-devices".into(),
        );
    }
    if !plan.help && !plan.list && plan.actions.is_empty() {
        return Err("specify at least one operation".into());
    }
    Ok(plan)
}

fn number(s: &str, low: i32, high: i32) -> Result<i32> {
    let digits = s.strip_prefix('-').unwrap_or(s);
    if !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit()) {
        if let Ok(n) = s.parse() {
            if (low..=high).contains(&n) {
                return Ok(n);
            }
        }
    }
    Err(format!("expected an integer in {low}…{high}").into())
}
fn point(s: &str) -> Result<(u8, u8)> {
    let (x, y) = s.split_once(',').ok_or("expected coordinates x,y")?;
    Ok((number(x, 0, 100)? as u8, number(y, 0, 100)? as u8))
}
fn key(s: &str) -> Result<String> {
    if s.len() > 48 {
        return Err("unsupported key or modifier".into());
    }
    let mut k = s.to_ascii_lowercase();
    let rest = loop {
        let candidate = ["ctrl+", "shift+", "alt+", "gui+", "cmd+"]
            .iter()
            .find_map(|prefix| k.strip_prefix(prefix));
        match candidate {
            Some(value) => k = value.to_owned(),
            None => break k,
        }
    };
    let names = [
        "enter",
        "return",
        "esc",
        "escape",
        "backspace",
        "bs",
        "tab",
        "space",
        "delete",
        "del",
        "right",
        "left",
        "down",
        "up",
        "home",
        "end",
        "pageup",
        "pagedown",
        "capslock",
        "printscreen",
        "scrolllock",
        "pause",
        "insert",
    ];
    let single = rest.len() == 1 && rest.as_bytes()[0].is_ascii_graphic();
    let function = rest
        .strip_prefix('f')
        .is_some_and(|n| n.len() <= 2 && number(n, 1, 24).is_ok());
    if !(single || function || names.contains(&rest.as_str())) {
        return Err("unsupported key or modifier".into());
    }
    if single {
        Ok(s[..s.len() - 1].to_ascii_lowercase() + &s[s.len() - 1..])
    } else {
        Ok(s.to_ascii_lowercase())
    }
}
fn add_text(text: &str, actions: &mut Vec<Action>) -> Result<()> {
    if text.is_empty()
        || text.len() > 2048
        || !text
            .bytes()
            .all(|b| matches!(b, b' '..=b'~' | b'\n' | b'\t'))
    {
        return Err("--type needs 1–2048 bytes of printable ASCII, newline or tab".into());
    }
    let mut chunk = String::new();
    let flush = |chunk: &mut String, actions: &mut Vec<Action>| {
        let body = chunk.trim_end_matches(' ');
        if !body.is_empty() {
            actions.push(Action::Type(body.into()));
        }
        for _ in body.len()..chunk.len() {
            actions.push(Action::Key("space".into()));
        }
        chunk.clear();
    };
    for c in text.chars() {
        if matches!(c, '\n' | '\t') {
            flush(&mut chunk, actions);
            actions.push(Action::Key(if c == '\n' { "enter" } else { "tab" }.into()));
        } else {
            chunk.push(c);
            // Keep the echoed OK type reply within the default 20-byte ATT payload.
            if chunk.len() == 10 {
                flush(&mut chunk, actions);
            }
        }
    }
    flush(&mut chunk, actions);
    Ok(())
}
