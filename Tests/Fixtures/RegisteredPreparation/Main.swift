import Foundation
import SafarierCore

@main struct RegisteredPreparationRegression {
    @MainActor static func main() async throws {
        #if SAFARIER_BOUND_LOCAL_RELEASE && !SAFARIER_INTERNAL_TEST_APP
        try await checkRegisteredNavigation()
        return
        #else
        let workspace = SafarierWorkspace(), profile = Profile(id: UUID()), spec = RunnerLaunchSpec()
        let plan = RunnerPreparationPlan(profile: profile)
        let context = RunnerBinderContext(profileID: profile.id), session = BrowserSession(profile: profile)
        let slot = BoundRunnerServiceSlot(registeredSession: session, registeredLaunchPlan: plan)
        try slot.install(context)
        // Mirrors the live boundary: one complete check fits; three do not.
        // This tests App orchestration, not the real deadline or identity collectors.
        context.delay = .milliseconds(400)
        context.cutoff = .now + .seconds(1)
        do { try await slot.prepare(context: context, profile: profile, spec: spec, workspace: workspace) }
        catch { fatalError("registered preparation exhausted its remaining budget before binding: \(error)") }
        context.delay = .zero
        guard case .success(.state) = await slot.handle(AutomationRequest(action: .getState)) else { fatalError("prepared service was not dispatched") }
        guard case .success(.state) = await slot.handle(AutomationRequest(action: .selectFiles(["/tmp/cover.png"]))) else {
            fatalError("registered slot did not dispatch selection to its bound service")
        }
        precondition(session.creations == 1)
        do {
            try await slot.prepare(context: context, profile: profile, spec: spec, workspace: workspace)
            fatalError("bound slot accepted a second preparation")
        } catch {}
        slot.beginClosing()
        guard case .failure = await slot.handle(AutomationRequest(action: .getState)) else { fatalError("closed slot dispatched") }

        // A full validation still denies stale identity, profile or proxy binding,
        // expiration and cancellation before service creation or dispatch.
        for mode in 0..<7 {
            let context = RunnerBinderContext(profileID: profile.id), session = BrowserSession(profile: profile)
            let candidate: RunnerPreparationPlan?
            switch mode {
            case 0: candidate = plan; context.identityAllowed = false
            case 1: candidate = RunnerPreparationPlan(profile: Profile(id: UUID()))
            case 2: candidate = RunnerPreparationPlan(profile: profile, binding: "changed-proxy")
            case 3: candidate = plan; context.delay = .milliseconds(60); context.cutoff = .now + .milliseconds(20)
            case 4: candidate = plan; context.delay = .seconds(1)
            case 5: candidate = nil
            default: candidate = plan
            }
            let slot = BoundRunnerServiceSlot(registeredSession: session, registeredLaunchPlan: candidate)
            try slot.install(context)
            let requestSpec = mode == 6 ? RunnerLaunchSpec(registeredInteractive: false) : spec
            let preparing = Task { @MainActor in
                try await slot.prepare(context: context, profile: profile, spec: requestSpec, workspace: workspace)
            }
            if mode == 4 { try await Task.sleep(for: .milliseconds(20)); preparing.cancel() }
            do { try await preparing.value; fatalError("invalid preparation accepted: \(mode)") } catch {}
            precondition(session.creations == 0, "failed preparation created a service: \(mode)")
            guard case .failure = await slot.handle(AutomationRequest(action: .getState)) else { fatalError("failed preparation dispatched: \(mode)") }
        }
        let backgroundContext = RunnerBinderContext(profileID: profile.id)
        backgroundContext.identityAllowed = false
        let backgroundSlot = BoundRunnerServiceSlot()
        try backgroundSlot.install(backgroundContext)
        do {
            try await backgroundSlot.prepare(context: backgroundContext, profile: profile,
                spec: RunnerLaunchSpec(registeredInteractive: false), workspace: workspace)
            fatalError("background preparation skipped identity validation")
        } catch let error as AutomationError {
            precondition(error.code == .targetChanged, "background preparation reached resources before validation")
        }
        print("PASS registered prepare: remaining budget, single bind, closed slot, identity/profile/plan/timeout/cancellation/missing plan/invalid mode rejection")
        #endif
    }

    @MainActor private static func checkRegisteredNavigation() async throws {
        let workspace = SafarierWorkspace(), profile = Profile(id: UUID())
        let browser = BrowserSession(profile: profile), plan = RunnerPreparationPlan(profile: profile)
        let registered = BoundRunnerServiceSlot(registeredSession: browser, registeredLaunchPlan: plan)
        let background = BoundRunnerServiceSlot()
        for (slot, isRegistered) in [(registered, true), (background, false)] {
            let context = RunnerBinderContext(profileID: profile.id)
            try slot.install(context)
            try await slot.prepare(context: context, profile: profile, spec: RunnerLaunchSpec(registeredInteractive: isRegistered), workspace: workspace)
        }

        for address in ["https://example.com/search?q=fixture", "http://127.0.0.1:8080/fixture"] {
            let request = AutomationRequest(action: .navigate(url: URL(string: address)!))
            guard case .success(.navigationSubmitted(viewVersion: 2)) = await registered.handle(request) else {
                fatalError("release registered slot rejected explicit web navigation")
            }
            await expectPolicyDenial(request.action, in: background)
        }
        for address in ["file:///tmp/fixture", "safarier:fixture"] {
            await expectPolicyDenial(.navigate(url: URL(string: address)!), in: registered)
        }
        let point = ViewportPoint(x: 185, y: 496)
        let pageInputs: [AutomationAction] = [
            .click(point: point, viewVersion: 1, count: 1),
            .click(point: point, viewVersion: 1, count: 2),
            .navigateByInput(input: .click(point: point), viewVersion: 1),
            .navigateByInput(input: .enter, viewVersion: 1),
            .scroll(point: point, viewVersion: 1, deltaX: 0, deltaY: -160),
            .insertText("你好，请问有 2 件装吗？"),
            .insertText("arbitrary page input")
        ]
        for action in pageInputs {
            guard case .success(.state) = await registered.handle(AutomationRequest(action: action)) else {
                fatalError("registered page input rejected outside the fixture form")
            }
            await expectPolicyDenial(action, in: background)
        }
        for key in AutomationKey.allCases {
            let shifts = [.tab, .left, .right, .up, .down, .home, .end].contains(key) ? [false, true] : [false]
            for shift in shifts {
                let action = AutomationAction.key(name: key, shift: shift)
                guard case .success(.state) = await registered.handle(AutomationRequest(action: action)) else {
                    fatalError("registered key rejected: \(key) shift=\(shift)")
                }
                if !shift && [.backspace, .left, .right].contains(key) {
                    guard case .success(.state) = await background.handle(AutomationRequest(action: action)) else {
                        fatalError("fixture key rejected")
                    }
                } else {
                    await expectPolicyDenial(action, in: background)
                }
            }
        }
        await expectPolicyDenial(.unsupported, in: registered)
        print("PASS registered navigation, clicks, typing, keys, Enter and scroll; background restrictions retained")
    }

    @MainActor private static func expectPolicyDenial(_ action: AutomationAction, in slot: BoundRunnerServiceSlot) async {
        guard case .failure(let error) = await slot.handle(AutomationRequest(action: action)), error.code == .uiPolicyUnavailable else {
            fatalError("release slot dispatched a restricted action")
        }
    }
}
