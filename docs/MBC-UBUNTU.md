# MBC：Ubuntu 原生桌面

这是 `mbc` 的独立 Linux CLI。它通过本机 BlueZ 向已与 **同一台 Ubuntu 机器**配对的 pilot‑2 发送命令，由 ESP32‑S3 向 Ubuntu 发回蓝牙 HID 键鼠事件。无需启动 MCC、Docker 或 Host。移动和点击要求本机 X11 单屏会话和支持 `screen` 命令的 pilot‑2 固件。

## 构建和配对

使用 Rust/Cargo 1.89 或更新版本。在 Ubuntu 安装本机的 BlueZ 和 C 构建工具（Rust 构建会编译随依赖提供的 D‑Bus 客户端库）：

```sh
sudo apt install bluez build-essential
cargo build --locked --release --manifest-path mbc/linux/Cargo.toml
```

产物在 `mbc/linux/target/release/mbc`，也可以用 `cargo install --locked --path mbc/linux` 安装至自己的 Cargo bin 目录。正常使用请在已登录的本机 Ubuntu 桌面终端以普通用户运行。先在系统蓝牙设置中配对 pilot‑2；`mbc` 不自动配对或替换现有连接。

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

## 坐标、输入和验证

- 指针操作要求 `XDG_SESSION_TYPE=x11`、本机 `DISPLAY`，以及恰好一个铺满 X11 桌面的活动输出。Wayland、XWayland、SSH X11 转发和多屏不在本版范围内。无坐标 `--click` 沿用本次命令的上一目标，否则读取当前指针并取整到百分比。
- 每次 `move` 或 `click` 都用 RandR 读取当前尺寸。`mbc` 等待固件返回匹配的 `OK screen <宽> <高>`，复核显示几何后才发送输入。旧固件或同步失败会阻止移动和点击。纯键盘、滚轮与状态操作不查询 X11。
- 操作逐条执行。写入确认加固件回执须同时成功；失败时停止后续步骤，不重试。已经发出的输入无法撤回，固件回执也不保证应用实际响应。`--type` 支持美式键盘 ASCII、换行和 Tab，实际字符受当前输入源影响。`--dry-run` 会显示计划里的文本，实际执行回执不回显输入文字。
- 实机验收请在 Ubuntu X11 的两种分辨率下对空白测试窗口点击同一个百分比位置，核对实际光标落点，并确认不会影响其他机器。当前软件测试使用隔离的 X11 和模拟 BlueZ，不能替代这一步。
