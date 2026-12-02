# Direct Profile Egress Design

## Goal

When a Safarier Profile has neither an explicit proxy nor a subscription node, its WebKit traffic must not inherit the macOS system proxy. The Profile should use a per-Runner local SOCKS5 endpoint whose outbound is direct.

## Existing flow

- `RunnerPreparation` resolves a Profile's explicit proxy or subscription node.
- Subscription nodes already start a per-Profile Mihomo/sing-box local SOCKS5 endpoint.
- A direct Profile currently calls `WKWebsiteDataStore.proxyConfigurations = []`; the WebKit Networking process then uses the macOS system proxy.
- Interactive Runner cleanup is registered in `RunnerMain`; background Runner cleanup is represented by `RunnerPreparation.OwnedResources`.

## Design

- Extend the existing `MihomoConfigBuilder` with a minimal config containing a loopback SOCKS5 inbound and a `MATCH,DIRECT` rule, with no proxy nodes, groups, DNS listener, or TUN. Each bridge gets a fresh SOCKS5 password; it is not saved in profile metadata or Keychain.
- Extend `SingboxProcessManager` with the existing legacy and owned lifecycle shapes for a direct Mihomo bridge. Direct bridges launch with a minimal `PATH`/`LC_ALL` environment. A ready bridge must own its loopback listener.
- For a direct Profile, start the local bridge before WebKit configuration, pass its credentialed SOCKS5 settings to WebKit separately from the original Profile, and explicitly disable failover.
- Keep explicit proxy and subscription-node paths unchanged.
- Stop the interactive bridge through Runner termination cleanup; stop the background bridge through `OwnedResources`.
- Remove inherited HTTP/HTTPS/ALL/NO proxy environment variables from Runner launches as an additional defense for child tools. This does not substitute for the WebKit bridge.

## Safety boundaries

- Bind only to `127.0.0.1` and reject LAN access.
- Do not change macOS global proxy settings, Clash configuration, TUN state, or other applications.
- If the bridge cannot start, fail Runner preparation. If it drops after startup, fail page loads rather than fall back to the system proxy.
- This does not bypass routes, VPNs, or TUN interception below the application layer.
- Preserve unrelated dirty work and run only focused tests for the changed modules.
