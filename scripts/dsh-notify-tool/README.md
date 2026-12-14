# Safarier DSH notify

Install the exact local tarball in the Safarier DSH **web** profile with `dsh plugin --profile web add --save-exact /absolute/path/safarier-dsh-notify-tool-0.2.2.tgz`. Restart DSH from the updated Manager. Open Manager → 设置 → 系统通知, enable notifications and accept the macOS permission prompt. `notify({title,body})` requires no browser profile or Runner. The Manager shares a private Unix socket and a per-launch capability with its local DSH process; treat DSH plugins and its local environment as trusted. No HTTP endpoint. A separately launched DSH has no capability by default.

Title/body are single-line plain text (128/1024 UTF-8 bytes). The Manager accepts up to five submissions per rolling minute, including tests. `accepted` means submitted, not seen. Focus and system notification settings may suppress banners. `RESULT_UNKNOWN` must not be retried automatically. Do not include sensitive text that should not appear on the lock screen. Each live top-level `turn/end` submits one fixed status notification for completion, error, blocked or output limit. Cancelled turns, subagents, restored history and synthetic closers are skipped. Automatic notifications use the same Manager switch and rate limit; they never contain response or error text.

Focused verification (from the repository root):

```sh
node --test scripts/dsh-notify-tool/index.test.js
out=$(mktemp -d)
xcrun swiftc -parse-as-library Sources/Safarier/ManagerGUI/ManagerNotifications.swift scripts/dsh-notify-tool/NotificationCases.swift -o "$out/policy" && "$out/policy"
xcrun swiftc -parse-as-library Sources/Safarier/ManagerGUI/DshNotificationBridge.swift scripts/dsh-notify-tool/BridgeCases.swift -o "$out/bridge" && "$out/bridge"
```

These cases exercise the permission states and the local bridge without changing real notification permissions. The test button in Manager is the final device-level check.
