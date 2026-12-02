# Direct Profile Egress Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make direct Safarier Profiles use a per-Runner local Mihomo SOCKS5 bridge with only DIRECT egress, avoiding macOS system proxy inheritance.

**Architecture:** Reuse `MihomoConfigBuilder` and `SingboxProcessManager`; do not add a second proxy engine. Interactive preparation starts a legacy direct Mihomo process and registers it with `RunnerMain` cleanup. Background preparation starts an owned direct Mihomo process and closes it through `OwnedResources`. WebKit receives the authenticated loopback SOCKS5 endpoint as a runtime-only override; the Profile stays unchanged.

**Tech Stack:** Swift 5.10, macOS 14+, Foundation, Darwin, existing Mihomo helper, WebKit `ProxyConfiguration`.

**Spec:** `docs/superpowers/specs/2026-12-02-direct-profile-egress-design.md`

## Global Constraints

- Do not alter macOS system proxy, Clash/Mihomo user configuration, TUN, or other applications.
- Do not alter explicit proxy or subscription-node behavior.
- Bind bridge only to `127.0.0.1`.
- No fallback from direct bridge failure to system networking.
- Preserve unrelated dirty work.
- Do not run full regression; use only focused tests and one isolated runtime probe.

### Task 1: Direct Mihomo configuration

**Files:**
- Modify: `Sources/SafarierNetwork/MihomoConfigBuilder.swift`
- Test: `Tests/SafarierNetworkTests/MihomoConfigTests.swift`

- [x] Add a failing test asserting the direct config has loopback SOCKS5 inbound, no proxy nodes/groups, and `MATCH,DIRECT`.
- [x] Run only the direct configuration test and observe failure.
- [x] Add `MihomoConfigBuilder.makeDirectConfiguration(inboundPort:password:)` and encoded output.
- [x] Run the focused test and confirm pass.

### Task 2: Direct process lifecycle

**Files:**
- Modify: `Sources/SafarierNetwork/SingboxProcessManager.swift`
- Modify: `Sources/SafarierNetwork/MihomoConfigBuilder.swift` if error mapping is needed
- Test: `Tests/SafarierNetworkTests/MihomoProcessTests.swift`

- [x] Add a focused lifecycle test using `SAFARIER_MIHOMO_BIN` that starts `startDirect`, confirms the loopback port is accepting, and stops it with no pending process.
- [x] Run only that test and observe failure.
- [x] Implement `startDirect(profileID:)` using the legacy process lifecycle and the direct Mihomo configuration; reject non-Mihomo engine use.
- [x] Run the focused lifecycle test and confirm pass.
- [x] Add the owned direct lifecycle needed by background preparation and test it with the existing owned process fixture seam if the public helper is exposed.

### Task 3: Runner preparation and cleanup

**Files:**
- Modify: `Sources/Safarier/RunnerPreparation.swift`
- Modify: `Sources/Safarier/RunnerMain.swift` and `Sources/SafarierWebKit/WebViewConfigurationFactory.swift`
- Modify: `Sources/SafarierCore/RunnerLaunchSpec.swift`
- Test: `Tests/SafarierCoreTests/RunnerLaunchSpecTests.swift` and the narrow existing App/Network tests that cover preparation

- [x] Add the environment test for removal of HTTP/HTTPS/ALL/NO proxy variables and run it red.
- [x] Implement proxy-variable removal while preserving PATH, SAFARIER_HOME, and TZ semantics.
- [x] Start the direct bridge when a resolved Profile has neither subscription node nor explicit proxy; pass the generated authenticated local SOCKS5 proxy to WebKit without rewriting the Profile and emit redacted outbound details.
- [x] Add interactive termination cleanup and background `OwnedResources` cleanup for the direct bridge.
- [x] Run the focused environment, WebKit configuration and process lifecycle tests.

### Task 4: Isolated runtime verification

**Files:**
- No production files unless diagnostics require a minimal redacted message adjustment.

- [x] Build the Safarier product with the repository's existing targeted build command.
- [x] Launch an isolated `SAFARIER_HOME` ephemeral direct Profile while macOS system proxy remains enabled.
- [x] Confirm WebKit connects to the local per-Runner SOCKS port, not `127.0.0.1:7897`, and the direct bridge process is the only local inbound.
- [x] Confirm bridge/process cleanup after probe exit.
- [x] Do not claim production installation or deployment unless separately requested.
