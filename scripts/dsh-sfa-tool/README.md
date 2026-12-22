# DSH SFA tool

Use `sfa` in DSH to forward a native Safarier control command or ordered batch.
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
  `mouseUp`, `click`, `scroll`, `press`, `back`, `type`.

`scroll` sends one vertical wheel event at screenshot coordinates `x`, `y` on
the given `frame`. Set `deltaY` to a nonzero integer from -1000 to 1000.
Negative values scroll down and positive values scroll up. Use `observe` to
check the resulting position.

The pointer operations take `frame`, `x`, `y`; `click` also accepts optional
`count` (1 or 2). `press` takes `frame` and `key`, with optional `shift`.
`click` and `press` accept the native `waitNavigation` compatibility flag
for a single click or Enter; it does not verify navigation. `back` takes a
`frame`; `type` sends `text` via stdin.

Daemon lifecycle, per-profile SSH Host authorization, runtime/app overrides,
and browser launch/foreground commands are not exposed. Browser operations
target the default local SFA instance.

## Execute an ordered JSON batch

Batch support requires this plugin and an App whose `sfa control --help`
lists `batch --json-stdin`. DSH submits the JSON to a single native CLI
process; all steps pass through the existing control commands.

```json
{
  "operation": "batch",
  "profile": "01234567-89ab-cdef-0123-456789abcdef",
  "steps": [
    { "operation": "connect" },
    { "operation": "navigate", "url": "https://example.com", "waitMs": 1500 },
    { "operation": "observe" },
    { "operation": "state", "connection": "$last.connection" }
  ]
}
```

- Limit: 1–16 steps, 64 KiB of JSON, 0–60,000 ms per `waitMs`, and at
  most 120,000 ms of configured delays per batch. No delay after the last
  step. A delay does not verify any page effect.
- Omit the connection on a step to use the batch's initial `connection`
  or a successful `connect`. `$last.connection` and `$last.frame` only
  refer to fields in the immediately preceding successful reply. A frame
  reference requires `observe` on the same connection. Frames are never
  inferred when omitted.
- `steps` in the reply contains zero-based indices, operation names,
  `waitMs`, and individual `result` values. `failedStep` is the first
  failure; `failedSteps` lists all failures. The default `stopOnError: true`
  stops on any error. `false` can continue after definite refusals only.
  Unknown effects always stop the batch; it never retries or rolls back.
- No nested batches, remote SSH, or daemon/browser lifecycle commands.
  `authorize` can appear at most once and requires an explicit user
  request. Include `release` if you want to hand back the browser; a batch
  does not release it automatically.

## Request Apple Events consent explicitly

When the user explicitly asks to request consent, call the tool with no UUIDs:

```json
{"operation":"authorize"}
```

This runs the existing native `sfa authorize --request` from the DSH host.
If macOS presents a prompt, the user must handle it on the Mac. `connect`,
`status`, and `capabilities` never request consent implicitly. The native
receipt is returned in `authorization` with `allowed`, `consent_required`,
`not_permitted`, `target_changed`, or `unavailable`. It is not a browser
connection: use `capabilities` to check whether the actual control path is
authorized before trying `connect`. Do not repeat the consent request
without a new explicit user request.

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
dsh plugin --profile web add --save-exact /absolute/path/safarier-dsh-sfa-tool-0.5.0.tgz
```

The runtime expects the installed local launcher at `~/.local/bin/sfa` and
uses the existing local control daemon. It does not start, stop, or reset the
daemon or change profile settings. Activation and migrating existing DSH
workflow instructions away from raw shell calls are separate deployment steps.
