# Ubuntu standalone MBC implementation plan

Use the existing pilot-2 firmware and standalone MBC command language. Add an isolated Rust crate in `mbc/linux` with a BlueZ system D-Bus adapter and local X11/RandR geometry. MCC, remote, Linux Host, Docker control and firmware are out of scope. Use the local Ubuntu desktop session for hardware acceptance; use isolated Linux containers for CLI and protocol tests without Bluetooth hardware access.

1. Add tests for CLI grammar, whole-plan prevalidation, masking input text from receipts, size sync and live display change rejection; verify a failing build before implementation.
2. Implement the checked command plan, bounded sequential packet acknowledgements, and local X11 geometry. Use BlueZ to resolve one locally paired pilot-2 (or explicit address), subscribe to TX, and write RX with response. Keep existing system HID connection intact.
3. Validate the independent binary on Linux, document Ubuntu setup and the limits (single screen, X11, manual hardware acceptance), and review the scoped diff in the main agent.

Validation: the independent Linux crate passed targeted CLI, display and packet tests. The BlueZ D-Bus fixture exercised the built CLI on Ubuntu 22.04 with isolated X11 screens at 1280×720 and 1920×1080. No Bluetooth hardware or desktop outside the test container was used.
