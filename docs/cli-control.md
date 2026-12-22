# Safarier AI CLI 操作指南

用于打开或连接已授权的浏览器环境、观察页面、原生操作及交回窗口。以下是按任务选用的命令示例，不是需要全部执行的测试清单。以当前用户指令和实际 CLI help/错误为准。

跨机器控制请见 [sfa Host（SSH）](sfa-host.md)。同机 DSH 调用本机 `sfa` 时不需要 Host。

## 1. 安装一次 sfa，找到实际 App

在项目根执行一次，安装真实启动脚本至 `~/.local/bin/sfa`：

```sh
sh scripts/install-cli.sh
# 仅当 PATH 尚未包含 ~/.local/bin 时，在当前 shell 设置：
export PATH="$HOME/.local/bin:$PATH"
sfa --help
sfa control --help
```

也可直接使用 `"$HOME/.local/bin/sfa" --help`，无需修改 shell rc。`sfa` 将所有既有 CLI 参数原样透传，没有 wrapper 专用参数。
默认先找 `$HOME/Applications/Safarier AI.app`，缺失时兼容 `$HOME/Applications/Safarier.app`，读取实际 `CFBundleExecutable` 执行，不扫描归档。不能只凭目录名判定版本，以实际执行包及 help 显示的功能/版本为准。
安装 `sfa` 不代表安装或更新了 App，也不会切换正在运行的 Manager。App 装在其他位置时，可选设置：

```sh
export SF_APP="/实际安装位置/Safarier AI.app"
```

`SF_APP` 非空时只使用该显式位置，不 fallback；正常默认安装无需每次设置长路径。
新包 Manager 的 Name/DisplayName/Executable 均为 `Safarier AI`；内嵌 `Contents/Helpers/Safarier AI Browser.app`，其 executable 为 `Contents/MacOS/Safarier AI Browser`，Name/DisplayName 同为 `Safarier AI Browser`。正式版 Bundle ID 分别为 `sh.safarier.app` 和 `sh.safarier.browser`。从 `.testing` 切换后，先用 `sfa authorize` 查询新目标的自动化授权。
安装缺失或版本不符时说明环境阻碍，按当前授权处理安装更新。测试授权不自动授权退出或替换现有用户 App/窗口。运行目录必须满足 CLI 原安全校验；不要从外置卷归档绕过安装路径，也不要 chmod 放宽门禁。

本机构建推荐安装到 `~/Applications/Safarier AI.app`。本次实测系统 `/Applications` 为 `root:admin 0775`，组可写，不满足原身份校验对祖先目录 `(mode & 0022) == 0` 的要求；即使包的 pins 与签名正确也会拒绝，`SF_APP` 不会绕过该门禁。这是当前目录属性的限制，不是永久禁止所有 `/Applications` 安装；不要修改系统目录权限来绕过。

## 2. 打开 Manager，选择环境

「关闭 Manager 面板」（`⌘Q`）只收起面板。Manager 主窗口的红色关闭按钮（以及该窗口的 `⌘W`）、侧栏电源按钮和应用菜单「完整退出Safarier…」则共用完整退出流程。

首次确认会列出当前安装的退出目标，包括 Runner、Manager 启动的 DSH、浏览器代理及默认或独立 runtime 的本机 SFA daemon。取消不关闭窗口。确认后先请求正常退出；仍被占用时再次列出剩余进程与待处理任务，只有点击「强制结束列出的进程」才强制结束。此时取消会保留 Manager，但不会恢复已经退出的进程。新出现或身份变化的进程需要重新确认；不按名称或端口关闭其他安装或独立启动的 DSH。

仅当已有唯一 Manager 位于 sfa 选定的同一安装位置且身份校验通过时，才跳过启动。若路径不符或校验失败，先说明阻碍，按用户授权正常关闭并切换；不直接另开第二个 Manager。尚未打开时，可手动打开实际安装的 App，或在当前任务授权范围内使用 `open -g "/实际安装位置/Safarier AI.app" --args --show-manager-without-activation`；路径应与 sfa 选择的包一致。后续手动打开仍正常激活。随后列出环境：

```sh
sfa profile list
```

确认实际唯一 Manager 的路径、签名与 workspace。`profile list` 是表格输出，无 `--json`；按目标选 UUID，可使用已有“视频号”等授权环境，不要求新建 fixture。同名多项时先明确目标。
CLI 与 Manager 必须使用一致的 `SAFARIER_HOME`/workspace；不要为了连接改 profile 设置或复制环境。此次切换保留 `~/Library/Application Support/Safarier AI` 和原有钥匙串服务名，不迁移现有数据。
目标未运行时普通启动；已有目标 Runner 窗口则直接进入连接步骤，不重复 launch：

```sh
PROFILE_UUID="从 profile list 选出的 UUID"
sfa launch "$PROFILE_UUID"
```

`launch` 请求已有 Manager，不会代为启动 Manager。启动会请求激活浏览器窗口；返回成功不等于窗口已获得焦点或控制连接已建立。接管要求浏览器已不在前台且窗口不是 key/main；用户切换到其他应用后再 connect。不会在 connect 时自动切换前台应用，以 connect 的真实结果为准。

只需切换到已经运行的环境窗口时，可用：

```sh
sfa foreground "$PROFILE_UUID"
```

该命令只接受一个 profile UUID，不启动、重启或连接 Runner。它会核对 profile 锁、锁中的 PID 和当前安装包的 Runner executable，再请求 macOS 激活；只有观察到该 Runner 成为前台应用才报告成功。系统拒绝激活或最终前台状态无法确认时会返回失败，不把请求已接受当成已置前。**置前会改变当前应用焦点，可能打断依赖后台状态的自动化**；确认目标后再执行。

从 Manager 启动允许 Agent 控制的环境时，Manager 会在后台确保默认本地控制 daemon 已启动。多个环境共用 `~/.safarier-control/control.sock`；这不会启动独立的环境 SSH Host、申请系统授权或建立浏览器控制会话。DSH 使用默认 runtime 时，先用 `sfa control status` 确认监听，再用 `sfa control capabilities` 确认 daemon 能与当前 Manager 通信。下文显式 `--runtime` 的隔离示例仍需单独执行 `daemon start`。

Manager 唯一性检查只计入已完成 GUI 启动且未退出的应用；同 bundle ID 下未启动 GUI 的 CLI/daemon 注册记录不会被计作第二个 Manager。多个真正的 GUI Manager 仍拒绝歧义路由。

AppleEvents 权限查询和业务请求均使用已核验 Manager 的系统进程序列号（PSN），绑定这一次进程启动。不会再按 bundle ID 查找接收者，避免同一可执行文件的 `sfa daemon` 被系统选成目标。PID 只用于从已持有的 Manager 获取并核验进程身份，不直接作为 AppleEvent 地址；Manager 更换时仍需重新建立客户端。

### DSH 的 SFA 转发工具

Safarier 内置 DSH 可安装独立的 [SFA tool bundle](../scripts/dsh-sfa-tool/README.md)。插件只把一次调用转换成一条原生 `sfa control` 命令并透传结构化回执，不维护环境锁、缓存连接或拦截后续请求。一个默认 SFA daemon 可以服务多个 Runner profile；不同 profile 的 `connect` 可以并行建立，同一 profile 的连接建立仍串行。并发、授权和会话有效性由原生 SFA 后端判断。`status`、`capabilities` 不传 UUID；`connect` 传 `profile`；其他浏览器操作显式传原生回执返回的 `connection`。`select-file` 另传 Mac 本机绝对路径组成的 `paths` 数组，要求页面文件选择器已打开。

插件不会自动启动或重试。未运行的环境先在 Manager 启动，再发起 `connect`。任务完成时用 `release` 交还控制，保留窗口。当前 CLI 没有停止单个浏览器环境的正常退出接口，`daemon stop` 只针对控制服务，不是浏览器退出命令。

### Manager 重启后重新接管

从访达双击正式安装的 App 即可重新打开面板。若系统把重新打开事件交给仍在服务的控制 daemon，它会把事件交给当前 Manager；没有 Manager 时才请求系统启动图形实例。首次更新到支持此行为的版本后，需要让旧 daemon 正常退出并使用新版。

DSH 工作台使用固定地址与端口。若旧进程仍在监听，面板会显示等待原因，保留旧连接及其本机启动凭据；原监听释放后自动继续启动。取消启动也会取消等待。长期等待时应先确认旧实例的会话已经结束，再从旧实例正常停止服务。

新版 Runner 在 Manager 退出后保留已打开的窗口和标签。旧控制会话必须先清理并还回输入，再允许新 Manager 重新认证。重新打开 Manager 后，对同一环境发出新的 `connect`，以返回的新 connection 开始 `observe`，不复用旧 frame 或重发之前的输入。如果 daemon 仍在运行，显式 `connect` 会在确认原 Manager 已退出后验证和切换接收端；旧连接不能发送给新的 Manager。

此行为要求运行中的 Runner 已支持重连。旧版已打开的环境仍可能返回 `PROFILE_ALREADY_RUNNING`，需先保存页面内容，再由新版 Manager 启动一次。环境授权关闭、进程或环境身份不一致、旧输入无法确认已释放时，不会接管。随 Manager 退出的 DSH 任务不会自动恢复。

本地 SFA 的 Unix socket 负责分帧和收发；原生 CLI 与 daemon 在各自入口核验对端，Manager 继续核验授权和环境会话。启动与停止仍通过私有运行目录管理监听。启动时在目录锁内确认同一个 socket 持续拒绝连接，才恢复该路径；不会读写旧的 `.control.socket-owner`，也不把上次启动的设备号用于恢复。这一保护以 Safarier 监听器遵守目录锁为前提。

### 单独查询或申请 AppleEvents 授权

DSH SFA 插件从 `0.3.1` 起支持 `{"operation":"authorize"}`。仅在用户明确要求时调用，对应原生 `sfa authorize --request`；回执放在 `authorization` 字段，不会建立连接。用户处理 macOS 提示后，用 `capabilities` 核对实际控制链路再尝试 `connect`。

`connect` / `capabilities` 只检查已核验目标的 Apple Events 权限，不触发弹窗。`CONSENT_REQUIRED` 表示系统要求用户同意，请走下方显式授权流程；`APPLE_EVENTS_NOT_PERMITTED` 表示系统未许可，请检查 macOS「隐私与安全性 → 自动化」。两种结果均发生在业务事件发送前，不会建立连接。普通路由、身份或权限检查超时不是授权结论。默认 runtime 无监听则是另一类问题，不会进入授权检查。

在同一个实际执行宿主（例如 Copis/DSH）的子进程链中使用：

```sh
sfa authorize            # 默认只查，不弹权限提示
sfa authorize --request  # 仅用户明确要求授权时执行一次，由用户本人点系统提示
```

须已有同位置且通过身份校验的唯一 Manager；该命令不启动 App/环境/daemon，不发送 `SFAu/requ` 业务事件，仅向系统查询或申请这个精确事件范围。等待人工提示不套单次控制操作期限；不要让外部 driver 用短超时反复重试。返回 JSON 的 `status` 为 `allowed`、`consent_required`、`not_permitted`、`target_changed` 或 `unavailable`，含 `statusDescription`、`osStatus`（未调用时可为 null）、`businessEventSent:false`。仅 `allowed` 退出码为0，其他结果为1，参数错误为64。系统未许可不等于已证实用户刚点拒绝；目标变更时不得使用本次授权结果。

默认只读查询在进入权限调用后最多等待5秒；系统权限 API 未及时返回时输出 `unavailable`、`osStatus:-1712`，表示授权状态未知，不代表已授权或拒绝。底层 API 无法取消，迟到结果会被丢弃；命令不自动重试，也不转为申请授权。该期限不包含原有的 Manager 身份核验时间，不适用于 `--request` 的人工同意等待。

权限归属由 macOS TCC 决定，不因 `sfa` 名称固定而跨宿主共享。此前 Copis 缺少 NSAppleEventsUsageDescription 是历史诊断；用户现已在同一 Copis/DSH 宿主实测返回 `allowed`，不再将该缺失描述为当前状态。没有提示或仍未许可时保存结果并停止；不要借 Codex、另一终端或测试 SwiftHost 的授权代替 Copis，也不要重置 TCC。授权成功只证明权限及本次目标身份检查通过，不代表连接、页面控制或业务验收成功。

## 3. 建立连接，观察页面

已注册浏览器的控制连接不再按90秒代次或60秒空闲自动到期，也不再按剩余代次预算拒绝新命令。单次启动、IPC 与系统调用仍有超时；超时不能解释为网页未执行。sfa 不自动重放输入或导航，agent 根据回执及 observe 决定后续操作，完成后主动 release。

已注册连接中的 `state`/`observe` 单次超时不会再让 Runner 状态机关闭整个会话。完整发送后的只读请求超时或取消时，客户端返回原调用错误，并保留原请求关联信息来核验、消费迟到回包；迟到结果不会交给下一次调用。真实通道断开或回包不匹配仍返回实际错误。`release` 的准备/提交明确返回无副作用的 `SESSION_BUSY` 或 `INVALID_POINTER_STATE` 时，允许新的显式 release；提交重试沿用原 transferID，不重复准备。没有自动重试，真实交还回执未完成时也不会声称释放成功。

```sh
SF_RUNTIME="$(mktemp -d "$HOME/sfc-XXXXXXXX")"
chmod 700 "$SF_RUNTIME"
SF_EVIDENCE="$(mktemp -d "$HOME/sf-evidence-XXXXXXXX")"
ctl() { sfa control --runtime "$SF_RUNTIME" "$@"; }
ctl daemon start
ctl connect --profile "$PROFILE_UUID" > "$SF_EVIDENCE/connect.json"
CONNECTION_UUID="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["status"]=="ok"; print(d["connection"])' "$SF_EVIDENCE/connect.json")"
ctl observe --connection "$CONNECTION_UUID" > "$SF_EVIDENCE/observe.json"
```

每步检查退出码和 JSON `status`；失败时不要继续粘贴后续命令。control 默认使用当前实际 bundle，无需手写 `--app`；整轮保持同一 App 选择（不切换 `SF_APP`）与 `--runtime`。

`daemon start` 不把 `control.sock` 文件存在当成 daemon 已运行：现有监听须通过身份和状态检查。只有在运行目录没有 daemon 持锁、旧 socket 与该目录的归属记录匹配且连接被拒绝时，才会清理残留并创建新监听。连接被拒绝但没有归属记录的旧版 socket，以及其他状态不明的文件，都会保留并报错。`daemon stop` 会等待原 socket 消失，确认后才报告成功。
connect 返回 `connection` 与 `viewport`，没有 target；需要比较窗口身份时，`ctl state --connection "$CONNECTION_UUID"` 的 `state.target` 包含 profile/runnerInstance/window/page 四项 identity。
observe 返回 `frame`、`screenshotPath`、`viewport` 和可选 `ocr`。注册会话的截图文件保留最近32张，超出后轮换旧文件。先查看截图；OCR unavailable 不等于截图失效。需保留证据时，在结束控制前复制 PNG 到独立 evidence，artifact 可能随清理删除。
`frame` 绑定这次截图，输入坐标是该图的像素坐标；viewport 提供截图尺寸、页面视口与缩放信息。不要把屏幕全局坐标传入。每个连接保留最近32个 frame，不因导航或文档版本变化立即废弃；坐标按所引用截图的 viewport 换算。agent 自行判断是否需要新截图。未知或已移出保留范围的 frame 返回 `INVALID_FRAME`，没有发送输入。

## 4. 按本轮截图进行原生操作

下面变量取自本轮 observe JSON 与实际截图；按任务选择动作，不要整段盲跑：

```sh
ctl move --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --x "$PIXEL_X" --y "$PIXEL_Y"
ctl click --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --x "$PIXEL_X" --y "$PIXEL_Y" --count 1
ctl scroll --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --x "$PIXEL_X" --y "$PIXEL_Y" --delta-y -160
ctl type --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --text "$TEXT"
printf '%s' "$TEXT" | ctl type --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --text-stdin
ctl press --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --key Tab
ctl press --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --key PageDown
ctl press --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --key PageUp
ctl press --connection "$CONNECTION_UUID" --frame "$FRAME_UUID" --key Enter --wait-navigation
ctl back --connection "$CONNECTION_UUID" --frame "$FRAME_UUID"
ctl observe --connection "$CONNECTION_UUID"
```

`type` 的 `--text` 与 `--text-stdin` 二选一。先通过已支持的原生动作定位输入框；只输入用户授权内容。页面变化后用新截图判断结果，原生回执不等于业务效果成功。
显式导航现有浏览器使用 `ctl navigate --connection "$CONNECTION_UUID" --url "$URL"`。正式版仅向已注册并连接的浏览器窗口提交 HTTP(S) URL，不开放后台测试页或本地文件 URL，也不改变点击和键盘输入策略。浏览器接受请求后返回 `navigationSubmitted: true`、`effectVerified: false`，不等待页面加载完成、不确认搜索或业务效果。agent 通过 `observe` 自行确认页面。页面重定向、历史变化、加载失败不撤销已提交回执，也不作为关闭控制通道的理由。
普通原生输入返回 `sent: true`、`effectVerified: false`，表示事件已送出。已注册浏览器的 `click ... --wait-navigation` 和 `press ... --key Enter --wait-navigation` 保留命令兼容，只发送一次输入并返回投递事实，不再等待或断言导航发生。真实目标消失、系统调用或通信失败仍如实返回错误，不能据此自动重复动作。

`press --key PageDown` / `PageUp` 向当前焦点发送原生向下/向上翻页键，名称区分大小写。先让需要滚动的正文区域获得焦点。两个按键不接受 `--shift` 或 `--wait-navigation`。

`scroll` 向截图坐标指向的区域投递一次纵向滚轮事件。`--delta-y` 是非零整数，负值向下、正值向上，绝对值最多 1000 像素。批量命令和 DSH 使用 `deltaY`。只有坐标按截图比例换算。页面实际滚动的容器和距离由浏览器与页面决定，投递后用 `observe` 确认。

`back` 是 `press --key Backspace` 的便捷别名，使用同一个按键投递和回执路径。焦点不在可编辑内容中时，由 Safarier 原生 Backspace 行为处理历史后退；输入框或可编辑内容获得焦点时仍执行退格删除。需要后退时，先通过观察确认焦点，必要时点击页面非编辑区域再发送。没有历史记录时不保证发生页面变化。sfa 不判断后退是否成功，agent 应通过后续 `observe`（需要时结合 `state`）确认。`back` 不接受 `--shift` 或 `--wait-navigation`。

```sh
ctl click-target --connection "$CONNECTION_UUID" --target "页面上明确的目标文字"
```

click-target 使用本地 OCR 与真实 JEV 模型选择，再走原 native click；只发送目标与候选 ID/文字，不发送截图或坐标。它不支持 `--wait-navigation`；模型拒绝或候选不确定时不能声称已点击。成功后仍需截图核实效果。
JEV 默认读 `~/.config/mcc/models.toml`，也可由 daemon 启动环境 `MCC_CONFIG_DIR` 指向绝对私有目录（目录0700、文件0600）；不要输出密钥。Manager“设置”/“JEV 模型配置…”使用同一配置。改配置目录需重启对应 daemon；不要为测试通关擅改用户模型设置。

点击网页的“上传”按钮打开原生选档窗口后，用同一连接传入本机绝对文件路径：

```sh
ctl select-file --connection "$CONNECTION_UUID" \
  --path "/绝对路径/封面.png" --path "/绝对路径/内页.png"
ctl observe --connection "$CONNECTION_UUID"
```

`select-file` 不需要截图 `frame`。每个文件使用一个 `--path`，最多 20 个，网页必须允许多选才能一次传入多个文件。仅选择当前连接期间由此网页打开的文件选取面板；目录选择不支持。没有待选面板返回 `FILE_DIALOG_NOT_FOUND`，文件不可读或不是普通文件返回 `FILE_NOT_READABLE`；文件校验失败时保留面板，可修正路径后再次调用。回执 `filesSelected` 表示交给网页的文件数，`effectVerified: false` 表示不确认上传或发布结果，由 agent 通过 `observe` 判断。

### 一次执行多条 SFA 命令

本机运行 `sfa control batch --json-stdin < steps.json`；在 DSH tool 中直接传同一个 JSON 对象。两者都由同一个原生 CLI 进程顺序执行，每步沿用原有单命令的授权与会话检查。示例（以实际 UUID 替换 `PROFILE_UUID`，环境须已运行）：

```json
{
  "operation": "batch",
  "profile": "PROFILE_UUID",
  "steps": [
    { "operation": "connect" },
    { "operation": "navigate", "url": "https://example.com", "waitMs": 1500 },
    { "operation": "observe" },
    { "operation": "state", "connection": "$last.connection" }
  ]
}
```

- **等待时间**：每步可选 `waitMs`，默认 0，范围 0–60000 毫秒。收到这一步回执后、执行下一步之前等待；最后一步不等待。它不确认页面加载或点击效果。单批 1–16 步，JSON 上限 64 KiB，配置等待总和上限 120000 毫秒。
- **连接和截图引用**：可以用顶层 `connection` 复用已有连接，也可以由 `connect` 设置当前连接。`$last.connection`、`$last.frame` 仅引用紧邻上一条成功回执；`$last.frame` 只用于同一连接中紧跟 `observe` 的步骤。需 `frame` 的操作必须明确传入 UUID 或 `$last.frame`，不会猜测截图。
- **结果与失败**：整批预检通过后才开始；回执中的 `steps` 包含每条已处理步骤的 `index`（从 0 开始）、`operation`、`waitMs` 和 `result`。失败时 `failedStep` 是首个失败索引，`failedSteps` 列出全部失败索引。默认 `stopOnError: true`；设为 `false` 也只会在明确拒绝后继续。结果不确定时一律停止，不重试或回滚。若进程被强制终止而未收到批量回执，不能假定前面的动作未执行。
- **范围**：不支持嵌套、SSH 远程批处理、启停 daemon 或浏览器。显式 `authorize` 一批最多一次，且须由用户明确要求。不会自动释放会话；如需交回浏览器，可显式增加 `release`。

## 5. 释放控制，保留窗口

操作完成及时交回人工，不关闭浏览器窗口：

```sh
ctl release --connection "$CONNECTION_UUID" > "$SF_EVIDENCE/release.json"
# 核实 status:ok 及下述四项真实证明后，再停止 daemon。
ctl daemon stop
```

release 成功应含 `controlReleased`：`inputReleased`、`artifactsCleaned`、`browserRetained`、`manualInteractionEnabled` 四项均 true，并记录真实 target。保留原始回执；daemon 退出或 socket 消失不能代替这四项证明。

正式版 SFA 的首次绑定、新建会话和重连不再扫描整包文件、对比整包哈希或验证资源签名封印；整包验签仍在打包和安装时进行。握手仍核对 Manager 和 Runner 的可执行文件签名与实际通信进程身份，并检查 Profile 绑定和授权。安装后非可执行资源的变化不再由 SFA 运行时的整包检查发现。

已注册连接完成首次握手后，请求和回执不再重复复核进程身份及读取绑定配置。普通命令的 Agent 开关由 Manager 检查，Runner 不再重复读取授权；release 不读取业务授权或配置。连接失效/取消、请求关联与实际执行对象检查仍保留。

已注册浏览器的 release 使用组合预算：等待已接收输入最多 10 秒、prepare 和 commit 各最多 10 秒、最终通道排空最多 4 秒，总预算 34 秒。Runner 的两阶段握手总期限为 20 秒，每个动作仍单独限时 10 秒。AppleEvent 接收端使用同一总预算，发送端另留 10 秒传输余量。这些期限限定执行和通信，不判断页面效果；任何阶段缺少真实确认仍返回失败。
正常确认结束后可人工接续，也可对同一 profile 新 connect 开始新的控制连接；不要重复 launch。旧 connection 不再使用，需要同窗口验收时比较新旧 target。
已有 persistent 环境沿用原 cookie/storage。borrowed cancel/disconnect 的 `retainedBrowser` 与 owned 临时页面的 `cleaned/terminatedOwnedRunner` 是不同证明，不把保留窗口误报为已销毁或已退出。

## 6. 示例：读取“视频号”可见播放量

1. `sfa profile list` 找到用户授权的“视频号”环境并确认 UUID；已有 Runner 直接 connect，未运行才普通 launch，不创建替代副本或更改 cookie/profile。
2. observe 保存截图/OCR，按实际可见页面选用原生导航，进入统计页。登录或验证码交用户处理，由 agent 决定何时继续；完成任务后交还控制。
3. 按用户指定的账号、作品或页面读取实际可见播放量，注明实际可见的标题、发布时间、统计区间及采集时间；未显示的信息注明不可见，不主动扩展到其他指标。未经核图的 OCR 数值标注为候选，无法确认不编造。
4. 保存授权范围内的截图供核对，release 后保留窗口。只读任务不发布、点赞、评论或发送，不访问隐藏 API/凭据。

## 7. 遇到限制时

- 已注册控制没有固定90秒寿命；仍需主动 release 并核对交还回执。单次请求超时或传输中断不等于页面未执行，不自动重放。
- mouseDown/mouseUp 若使用，须在10秒 held 门限内配对。
- 不全局输入、不 DOM 合成输入、不用 PID 路由。身份拒绝时检查实际 App 路径、唯一 Manager、授权与 workspace/profile 一致性，以实际错误为准，不修改门禁。
- `RUNNER_EXITED` 不能单独证明进程已退出；generation 身份采样失败也可映射为此错误。保存原始结果，结合实际进程状态与本次连接阶段日志定位，不盲重连。
- TIMEOUT、INDETERMINATE 或其他结果不确定时保存原始输出，不盲重试输入或生命周期动作。release 已发出后不再用 disconnect“兜底”。
- daemon 不因历史 `uncertain` 或丢失 ACK 持续拦截后续显式命令或新 connect；原请求仍如实返回错误，不自动重放。普通命令由 Manager 检查 Agent 开关，Runner 复用已认证连接并核验实际执行目标及期限，正在执行或仍待 ACK 的请求仍受并发门禁限制。daemon stop 成功仅表示本地请求已排空，不能代替 release 的四项交还证明。
- 新系统权限提示、验证码或需要人工介入时交用户处理；不擅改权限或抢回前台。记录观察事实，不能仅凭窗口/鼠标没变化就断言用户无干扰。

### 控制请求诊断日志

控制链路使用 macOS 统一日志，子系统 `sh.safarier.app`、类别 `navigation-trace`。日志仅记录动作固定类别、请求 UUID、固定阶段、已知结果码及单调时间；系统日志自身另带日期时间。`connect`、`observe`、`click`、`type`、`release`、`disconnect`（close）等可按同一个 `request` 关联 CLI、broker、Manager 和 Runner。release 的 `manager.release.child` 将原请求 UUID 放在 `request`，提交子请求 UUID 放在 `related_request`。 `click-target` 的 `broker.screenshot.child` 同样以 `request` 和 `related_request` 关联原请求与内部截图请求。`release.receipt` 的 `manual_interaction_enabled` 是回执中的布尔值，不是对焦点实际变化的观察。其它阶段未必全部出现：请求可能在进入某一层前被拒绝、超时或断开。

在本机查询或导出（日期范围按需缩小，文件存入用户自行选择的安全位置）：

```sh
log show --style compact --last 1h --predicate 'subsystem == "sh.safarier.app" AND category == "navigation-trace"'
log stream --style compact --level default --predicate 'subsystem == "sh.safarier.app" AND category == "navigation-trace"'
log show --style compact --last 1h --predicate 'subsystem == "sh.safarier.app" AND category == "navigation-trace"' > safarier-control-diagnostics.log
```

系统日志由 macOS 管理，保留时间和容量受系统状态与配置控制，不能保证永久保存；需要留存时及时导出。旧版或其它同类别诊断也可能出现在查询中，分享导出文件前应检查其内容。Runner 的传统 stdout/stderr 仍在工作区 `logs/<profile UUID>.log`（同时启用 `SAFARIER_INTERNAL_TEST_APP` 和 `SAFARIER_BOUND_LOCAL_CANDIDATE` 的测试构建默认使用 `~/Library/Application Support/Safarier AI/`；其他构建默认使用 `~/Library/Application Support/Safarier/`。非空 `SAFARIER_HOME` 优先覆盖默认工作区）；该文件不包含所有进程的统一日志。

这些记录表示各层收到、处理或返回响应，`runner.reply.queued` 仅表示响应已排队；发送、入队、系统日志和原生输入回执均不能单独证明网页实际完成或产生预期效果。不要将日志缺失解释为操作没有发生，也不要据此自动重试不确定的操作。
