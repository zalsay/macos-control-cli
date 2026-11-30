use crate::{plan::Action, Result};

#[derive(Clone, Copy)]
pub struct Screen {
    pub width: u16,
    pub height: u16,
    pub x: i16,
    pub y: i16,
    pub output: u32,
}
impl Screen {
    fn same_display(self, other: Self) -> bool {
        (self.width, self.height, self.output) == (other.width, other.height, other.output)
    }
    fn pointer(self) -> Result<(u32, u32)> {
        let percent = |point, size| -> Result<u32> {
            if point < 0 || (point as u16) >= size || size < 2 {
                return Err("cursor is outside the main display".into());
            }
            Ok((point as u32 * 100 + u32::from(size) / 2) / u32::from(size))
        };
        Ok((percent(self.x, self.width)?, percent(self.y, self.height)?))
    }
}
pub trait Desktop {
    fn sample(&self) -> Result<Screen>;
}
pub trait Packet {
    async fn exchange(&mut self, s: &str) -> Result<Vec<u8>>;
}

pub async fn execute(
    actions: &[Action],
    desktop: &impl Desktop,
    wire: &mut impl Packet,
    mut receipt: impl FnMut(String),
) -> Result<()> {
    for (i, action) in actions.iter().enumerate() {
        let outcome = step(action, desktop, wire).await;
        match outcome {
            Ok(reply) => receipt(reply),
            Err(error) => return Err(format!("step {}: {error}", i + 1).into()),
        }
    }
    Ok(())
}
async fn step(action: &Action, desktop: &impl Desktop, wire: &mut impl Packet) -> Result<String> {
    let command = if action.pointer() {
        let before = desktop.sample()?;
        if before.width < 2 || before.height < 2 {
            return Err("invalid display dimensions".into());
        }
        let sync = format!("screen {} {}", before.width, before.height);
        let reply = wire
            .exchange(&sync)
            .await
            .map_err(|e| format!("screen sync failed; no pointer input sent: {e}"))?;
        if reply != format!("OK {sync}").as_bytes() {
            return Err(
                "screen sync was not acknowledged; check pilot-2 firmware; no pointer input sent"
                    .into(),
            );
        }
        let current = desktop.sample()?;
        if !before.same_display(current) {
            return Err("display changed after synchronization; no pointer input sent".into());
        }
        match action {
            Action::ClickCurrent => {
                let (x, y) = current.pointer()?;
                format!("click {x} {y}")
            }
            _ => action.preview(),
        }
    } else {
        action.preview()
    };
    let reply = wire
        .exchange(&command)
        .await
        .map_err(|e| format!("no verified receipt; delivery may be uncertain, not retried: {e}"))?;
    let verified = match action {
        Action::Type(s) => reply == format!("OK type \"{s}\"").as_bytes(),
        Action::Key(_) => reply == b"OK key",
        Action::Status => reply == b"OK connected=yes" || reply == b"OK connected=no",
        _ => reply == format!("OK {command}").as_bytes(),
    };
    if !verified {
        return Err("unexpected firmware response; delivery may be uncertain, not retried".into());
    }
    if matches!(action, Action::Type(_)) {
        return Ok("OK type".into());
    }
    Ok(String::from_utf8(reply)?)
}
