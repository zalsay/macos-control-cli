# MBC：Debian / Ubuntu 本机桌面

Linux 版 `mbc` 可以用 `--local` 通过 `/dev/uinput` 给本机桌面发送键鼠事件，不需要蓝牙、ESP32 或 MCC Host。省略 `--local` 时沿用 pilot‑2 蓝牙模式。

## 构建和本机使用

安装 `build-essential` 和 Rust/Cargo 1.89 或更新版本，然后在仓库根目录构建：

```sh
sudo apt install build-essential
cargo build --locked --release --manifest-path mbc/linux/Cargo.toml
```

产物在 `mbc/linux/target/release/mbc`。也可通过 `cargo install --locked --path mbc/linux` 安装到自己的 Cargo bin 目录。以下示例假设 `mbc` 已在 `PATH` 中。

从本机桌面终端运行 `mbc --local --status`。如果设备不存在，先执行 `sudo modprobe uinput`；如果权限不足，请由管理员给获准使用的账户授予 `/dev/uinput` 的读写权限。该权限允许向本机桌面注入输入，只授予可信账户。`--status` 只检查设备是否可打开，不发送键鼠事件。

```sh
mbc --local --status
mbc --local --dry-run --move 52,54 --click
mbc --local --move 52,54 --click
mbc --local --click                   # 点击当前指针位置
mbc --local --type 'Hello!' --key enter
mbc --local --key ctrl+a
mbc --local --scroll -3,0
```

首版建议在单屏桌面使用。坐标是 `0–100` 的桌面百分比，由桌面映射虚拟绝对指针；多屏映射和 Wayland 兼容性尚未实机验证。`--type` 支持美式键盘 ASCII、换行和 Tab，实际字符取决于当前键盘布局。多项操作按顺序执行，失败时停止后续步骤。`--local` 不能和 `--adapter`、`--device` 或 `--list-devices` 一起使用。

## pilot-2 蓝牙模式

此模式还需要安装 `bluez`。在系统蓝牙设置中将 pilot‑2 与 **同一台 Linux 机器**配对后，从本机桌面终端运行下列命令。`mbc` 不自动配对或替换现有连接。

```sh
mbc --list-devices                      # 读取 BlueZ 中的配对记录，不主动扫描
mbc --status                            # 固件状态，不发送键鼠输入
mbc --dry-run --move 52,54 --click       # 只输出计划，不访问蓝牙或 X11
mbc --move 52,54                        # 0–100 的主屏整数百分比
mbc --click 52,54
mbc --type 'Hello' --key enter
mbc --scroll -3,0
```

默认选唯一开启的蓝牙适配器和唯一已配对、设备名为 `pilot-2` 的设备。若有多个适配器或同名设备，用 `mbc --adapter hciN --device AA:BB:CC:DD:EE:FF --status` 明确选择。`--device` 使用 Ubuntu 上 BlueZ 显示的蓝牙地址，不使用 macOS 的设备 UUID。退出不会主动断开系统 HID 连接。

## 蓝牙模式的坐标、输入和验证

- 指针操作要求 `XDG_SESSION_TYPE=x11`、本机 `DISPLAY`，以及恰好一个铺满 X11 桌面的活动输出。Wayland、XWayland、SSH X11 转发和多屏不在本版范围内。无坐标 `--click` 沿用本次命令的上一目标，否则读取当前指针并取整到百分比。
- 每次 `move` 或 `click` 都用 RandR 读取当前尺寸。`mbc` 等待固件返回匹配的 `OK screen <宽> <高>`，复核显示几何后才发送输入。旧固件或同步失败会阻止移动和点击。纯键盘、滚轮与状态操作不查询 X11。
- 操作逐条执行。写入确认加固件回执须同时成功；失败时停止后续步骤，不重试。已经发出的输入无法撤回，固件回执也不保证应用实际响应。`--type` 支持美式键盘 ASCII、换行和 Tab，实际字符受当前输入源影响。`--dry-run` 会显示计划里的文本，实际执行回执不回显输入文字。
- 实机验收请在 Ubuntu X11 的两种分辨率下对空白测试窗口点击同一个百分比位置，核对实际光标落点，并确认不会影响其他机器。当前软件测试使用隔离的 X11 和模拟 BlueZ，不能替代这一步。
