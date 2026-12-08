mod bluez;
mod display;
mod plan;
mod protocol;
#[cfg(target_os = "linux")]
mod uinput;

use protocol::{Desktop, Screen};
type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

struct LocalDesktop(Option<display::X11>);
impl Desktop for LocalDesktop {
    fn sample(&self) -> Result<Screen> {
        self.0
            .as_ref()
            .ok_or("X11 display was not opened")?
            .sample()
    }
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> std::process::ExitCode {
    match run().await {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("ERROR: {error}");
            std::process::ExitCode::FAILURE
        }
    }
}
async fn run() -> Result<()> {
    let args = std::env::args_os()
        .skip(1)
        .map(|s| s.into_string().map_err(|_| "arguments must be UTF-8"))
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let plan = plan::parse(args.iter().map(String::as_str))?;
    if plan.help {
        print!("{}", plan::HELP);
        return Ok(());
    }
    if plan.dry_run {
        let commands = plan
            .actions
            .iter()
            .map(plan::Action::preview)
            .collect::<Vec<_>>();
        let preview = if plan.local {
            serde_json::json!({"backend":"uinput", "commands":commands})
        } else {
            serde_json::json!({"device":plan.device.map_or_else(||"pilot-2".into(), |a|a.to_string()), "commands":commands})
        };
        println!("{preview}");
        return Ok(());
    }
    if plan.local {
        #[cfg(target_os = "linux")]
        return uinput::execute(&plan.actions);
        #[cfg(not(target_os = "linux"))]
        {
            return Err("--local is supported only on Linux".into());
        }
    }
    let desktop = LocalDesktop(if plan.actions.iter().any(plan::Action::pointer) {
        let display = display::X11::open()?;
        display.sample()?;
        Some(display)
    } else {
        None
    });
    let (session, adapter) = tokio::time::timeout(bluez::TIMEOUT, async {
        let session = bluer::Session::new()
            .await
            .map_err(|e| format!("cannot connect to BlueZ system D-Bus: {e}"))?;
        let adapter = bluez::adapter(&session, &plan).await?;
        Ok::<_, Box<dyn std::error::Error>>((session, adapter))
    })
    .await
    .map_err(|_| "timed out connecting to BlueZ")??;
    if plan.list {
        println!(
            "{}",
            tokio::time::timeout(bluez::TIMEOUT, bluez::list(&adapter))
                .await
                .map_err(|_| "timed out listing paired devices")??
        );
        return Ok(());
    }
    let mut wire = tokio::time::timeout(bluez::TIMEOUT, bluez::Wire::open(&adapter, plan.device))
        .await
        .map_err(|_| "timed out connecting to pilot-2 or resolving its command service")??;
    let result = protocol::execute(&plan.actions, &desktop, &mut wire, |reply| {
        println!("{reply}")
    })
    .await;
    drop(wire);
    drop(session);
    result
}

#[cfg(test)]
mod tests {
    use super::{
        plan::{parse, Action},
        protocol::{execute, Desktop, Packet, Screen},
    };
    use std::{cell::RefCell, collections::VecDeque};

    #[test]
    fn plans_commands_before_io_and_preserves_text_spacing() {
        let p = parse(
            [
                "--move",
                "52,54",
                "--click",
                "--type",
                " Hi \n\t ",
                "--scroll",
                "-3,2",
            ]
            .into_iter(),
        )
        .unwrap();
        assert_eq!(
            p.actions.iter().map(Action::preview).collect::<Vec<_>>(),
            [
                "move 52 54",
                "click 52 54",
                "type  Hi",
                "key space",
                "key enter",
                "key tab",
                "key space",
                "scroll -3 2"
            ]
        );
        assert!(parse(["--move", "1,2", "--click", "101,0"].into_iter()).is_err());
        assert!(parse(["--type", "中文"].into_iter()).is_err());
        assert!(parse(["--key", "Ctrl+Shift+A"].into_iter()).is_ok());
        assert!(parse(["--key", "f001"].into_iter()).is_err());
        assert!(parse(["--type", "hello", "--remote"].into_iter()).is_err());
    }

    #[tokio::test]
    async fn screen_ack_and_geometry_are_required_before_input() {
        struct Mock {
            sent: Vec<String>,
            replies: VecDeque<Vec<u8>>,
        }
        impl Packet for Mock {
            async fn exchange(&mut self, s: &str) -> crate::Result<Vec<u8>> {
                self.sent.push(s.to_owned());
                self.replies.pop_front().ok_or_else(|| "missing ACK".into())
            }
        }
        struct Display(RefCell<VecDeque<Screen>>);
        impl Desktop for Display {
            fn sample(&self) -> crate::Result<Screen> {
                Ok(self.0.borrow_mut().pop_front().unwrap())
            }
        }
        let screen = Screen {
            width: 1920,
            height: 1080,
            x: 960,
            y: 540,
            output: 1,
        };
        let actions = parse(["--click"].into_iter()).unwrap().actions;
        for (ack, after, sends) in [
            ("OK screen 1920 1080", screen, true),
            ("OK screen 1440 900", screen, false),
            ("ERR unknown: screen", screen, false),
            (
                "OK screen 1920 1080",
                Screen {
                    width: 2560,
                    ..screen
                },
                false,
            ),
        ] {
            let mut wire = Mock {
                sent: vec![],
                replies: [ack.as_bytes().to_vec(), b"OK click 50 50".to_vec()].into(),
            };
            let mut results = vec![];
            let result = execute(
                &actions,
                &Display(RefCell::new([screen, after].into())),
                &mut wire,
                |s| results.push(s),
            )
            .await;
            assert_eq!(result.is_ok(), sends);
            assert_eq!(wire.sent.len(), if sends { 2 } else { 1 });
            assert_eq!(wire.sent[0], "screen 1920 1080");
            assert_eq!(results.len(), usize::from(sends));
        }
    }
}

#[cfg(test)]
mod local_tests {
    use crate::plan::{parse, Action};

    #[test]
    fn local_plan_reuses_input_actions_and_rejects_ble_options() {
        let p = parse(
            [
                "--local",
                "--dry-run",
                "--move",
                "52,54",
                "--click",
                "--key",
                "ctrl+a",
            ]
            .into_iter(),
        )
        .unwrap();
        assert!(p.local && p.dry_run);
        assert!(matches!(
            p.actions.as_slice(),
            [Action::Move(52, 54), Action::Click(52, 54), Action::Key(_)]
        ));
        for args in [
            vec!["--list-devices", "--local"],
            vec!["--local", "--status", "--adapter", "hci0"],
        ] {
            assert!(parse(args.into_iter()).is_err());
        }
    }
}
