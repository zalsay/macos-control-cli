use crate::{
    protocol::{Desktop, Screen},
    Result,
};
use x11rb::{
    connection::Connection,
    protocol::{
        randr::{Connection as OutputState, ConnectionExt as _, SetConfig},
        xproto::ConnectionExt as _,
    },
    rust_connection::RustConnection,
};

pub struct X11(RustConnection, u32);
impl X11 {
    pub fn open() -> Result<Self> {
        let display = std::env::var("DISPLAY").unwrap_or_default();
        // A Wayland session can also have a usable DISPLAY pointing at XWayland.
        if std::env::var("XDG_SESSION_TYPE").as_deref() != Ok("x11")
            || std::env::var_os("WAYLAND_DISPLAY").is_some()
            || !local_display(&display)
        {
            return Err("pointer input requires the local Ubuntu X11 session (not Wayland, SSH forwarding, or headless)".into());
        }
        let (conn, screen) = x11rb::connect(Some(&display))?;
        if screen != 0 || conn.setup().roots.len() != 1 {
            return Err("pointer input requires a single X11 screen".into());
        }
        let root = conn.setup().roots[screen].root;
        let version = conn.randr_query_version(1, 3)?.reply()?;
        if (version.major_version, version.minor_version) < (1, 3) {
            return Err("X11 RandR 1.3 is required".into());
        }
        Ok(Self(conn, root))
    }
}
fn local_display(value: &str) -> bool {
    let number = value
        .strip_prefix(':')
        .map(|s| s.strip_suffix(".0").unwrap_or(s));
    number.is_some_and(|s| !s.is_empty() && s.bytes().all(|c| c.is_ascii_digit()))
}
impl Desktop for X11 {
    fn sample(&self) -> Result<Screen> {
        let Self(conn, root) = self;
        let resources = conn.randr_get_screen_resources_current(*root)?.reply()?;
        let mut active = None;
        for output in resources.outputs {
            let info = conn
                .randr_get_output_info(output, resources.config_timestamp)?
                .reply()?;
            if info.status != SetConfig::SUCCESS {
                return Err("display configuration changed; retry from the local desktop".into());
            }
            if info.connection != OutputState::CONNECTED || info.crtc == 0 {
                continue;
            }
            if active.is_some() {
                return Err(
                    "pointer input requires exactly one connected active RandR output".into(),
                );
            }
            let crtc = conn
                .randr_get_crtc_info(info.crtc, resources.config_timestamp)?
                .reply()?;
            if crtc.status != SetConfig::SUCCESS || crtc.mode == 0 {
                return Err("active RandR output changed".into());
            }
            active = Some((output, crtc));
        }
        let (output, crtc) = active.ok_or("no connected active RandR output")?;
        let geometry = conn.get_geometry(*root)?.reply()?;
        if crtc.x != 0
            || crtc.y != 0
            || crtc.width < 2
            || crtc.height < 2
            || (crtc.width, crtc.height) != (geometry.width, geometry.height)
        {
            return Err("active output must fill the X11 root desktop".into());
        }
        let pointer = conn.query_pointer(*root)?.reply()?;
        if !pointer.same_screen {
            return Err("pointer is not on the active X11 screen".into());
        }
        let after = conn.randr_get_screen_resources_current(*root)?.reply()?;
        if (resources.timestamp, resources.config_timestamp)
            != (after.timestamp, after.config_timestamp)
        {
            return Err("display configuration changed while sampling".into());
        }
        Ok(Screen {
            width: crtc.width,
            height: crtc.height,
            x: pointer.root_x,
            y: pointer.root_y,
            output,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::local_display;
    #[test]
    fn excludes_forwarded_and_nonprimary_x11_screens() {
        for good in [":0", ":1", ":7.0"] {
            assert!(local_display(good));
        }
        for bad in [
            "localhost:10.0",
            "other:0",
            ":0.1",
            ":",
            ":0.",
            "tcp/localhost:0",
        ] {
            assert!(!local_display(bad));
        }
    }
}
