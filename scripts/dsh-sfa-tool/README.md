# DSH SFA tool

Use `sfa` in DSH to forward one native Safarier control command per call.
Connect to a running environment using its profile UUID:

```json
{"operation":"connect","profile":"01234567-89ab-cdef-0123-456789abcdef"}
```

Pass the `connection` UUID from the native reply to subsequent browser
operations. For example:

```json
{"operation":"observe","connection":"31234567-89ab-cdef-0123-456789abcdef"}
```

After opening the page's file chooser, pass 1–20 absolute file paths on
the Mac (not paths on the NAS or a remote DSH client). No frame is required:

```json
{"operation":"select-file","connection":"31234567-89ab-cdef-0123-456789abcdef","paths":["/absolute/path/EP43.mp4"]}
```

One default SFA daemon can serve multiple Runner profiles. Different profiles
may connect concurrently; a second `connect` for the same profile while its
first connection is opening is rejected by Safarier with `SESSION_BUSY`.

The native reply is not proof that the site accepted the upload; use
`observe` to verify it. The supported `sfa control` commands are:

- Diagnostics (no UUID): `status`, `capabilities`.
- Session: `connect` (profile UUID), `state`, `observe`, `cancel`, `disconnect`,
  `release`.
- Browser: `navigate`, `click-target`, `select-file`, `move`, `mouseDown`,
  `mouseUp`, `click`, `press`, `back`, `type`.

The pointer operations take `frame`, `x`, `y`; `click` also accepts optional
`count` (1 or 2). `press` takes `frame` and `key`, with optional `shift`.
`click` and `press` accept the native `waitNavigation` compatibility flag
for a single click or Enter; it does not verify navigation. `back` takes a
`frame`; `type` sends `text` via stdin.

Daemon lifecycle, Host authorization, runtime/app overrides, and top-level
Manager CLI commands (such as browser launch and foreground) are not exposed.
The tool only targets the configured default local SFA instance.

Starting in 0.2.0, the tool does not keep a profile lock, connection ID, or
cached reply. Safarier decides admission and session validity, and the tool
returns its structured replies unchanged. If no valid native reply is
available, only that call reports `INDETERMINATE_RESULT`; it is not retried.
An indeterminate result does not prove the operation had no effect.

`connect` no longer accepts `startIfNeeded` or an initial URL. Start a stopped
environment separately in Manager, then connect. There is no `stop` operation
in this plugin. `release` relinquishes control while keeping the browser open.
Update older DSH workflows to pass `connection` instead of `profile` after
connecting.

## Test and package

```sh
npm test
npm pack --dry-run
npm pack
```

Install only into the intended Safarier DSH profile, using the normal DSH
bundle-add workflow and the packaged tarball; for example, with that runtime's
`DSH_HOME` and launcher already selected:

```sh
dsh plugin --profile web add --save-exact /absolute/path/safarier-dsh-sfa-tool-0.3.0.tgz
```

The runtime expects the installed local launcher at `~/.local/bin/sfa` and
uses the existing local control daemon. It does not start, stop, or reset the
daemon or change profile settings. Activation and migrating existing DSH
workflow instructions away from raw shell calls are separate deployment steps.
