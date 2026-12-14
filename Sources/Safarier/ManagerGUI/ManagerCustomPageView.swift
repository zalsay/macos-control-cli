import AppKit
import SwiftUI
import WebKit
import SafarierCore
import SafarierWebKit

/// Owns the Manager browser's network route and persistent profile.
@MainActor
final class ManagerCustomPageSession: ObservableObject {
    @Published private(set) var browser: BrowserSession?
    @Published private(set) var errorText: String?

    private let profile: Profile
    private let binding: ProxyBinding
    private let workspace: SafarierWorkspace
    private let restoreTabs: Bool
    private let useSystemProxy: Bool
    private var startup: Task<Void, Never>?
    private var lock: ProfileLock?
    private var outbound: RunnerPreparation.OwnedResources?

    var webView: BrowserWebView? { browser?.selectedEmbeddedTab?.webView }
    var passwordSavePrompt: WebCredential? { browser?.selectedEmbeddedTab?.passwordSavePrompt }
    let pageID: UUID
    var startURL: URL? { profile.startURL }

    init(profile: Profile, binding: ProxyBinding, workspace: SafarierWorkspace, restoreTabs: Bool = true, useSystemProxy: Bool = false) {
        self.profile = profile
        self.pageID = profile.id
        self.binding = binding
        self.workspace = workspace
        self.restoreTabs = restoreTabs
        self.useSystemProxy = useSystemProxy
    }

    convenience init(page: CustomBrowserPage, binding: ProxyBinding, workspace: SafarierWorkspace, restoreTabs: Bool = true) {
        self.init(profile: page.browserProfile, binding: binding, workspace: workspace,
                  restoreTabs: restoreTabs, useSystemProxy: page.useSystemProxy == true)
    }

    func matches(_ profile: Profile, binding: ProxyBinding, useSystemProxy: Bool) -> Bool {
        guard profile.id == self.profile.id, profile.name == self.profile.name,
              profile.startURL == self.profile.startURL, useSystemProxy == self.useSystemProxy else { return false }
        switch (self.binding, binding) {
        case (.direct, .direct): return true
        case (.missing(let id), .missing(let otherID)): return id == otherID
        case (.missingNode(let name, let node), .missingNode(let otherName, let otherNode)):
            return name == otherName && node == otherNode
        case (.proxy(let current), .proxy(let candidate)): return current == candidate
        case (.node(let currentSub, let currentNode), .node(let sub, let node)):
            return currentSub.id == sub.id && currentNode == node
        default: return false
        }
    }

    func start() {
        guard startup == nil else { return }
        guard browser == nil else { return }
        errorText = nil
        switch binding {
        case .missing, .missingNode:
            errorText = "原出站配置已不可用。请打开浏览器设置重新选择代理或节点。"
            return
        default:
            break
        }

        startup = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { startup = nil }
            var prepared: RunnerPreparation.OwnedResources?
            do {
                let proxy: ProxySettings?
                let node: (subscription: Subscription, node: SubscriptionNode)?
                switch binding {
                case .direct: proxy = nil; node = nil
                case .proxy(let settings): proxy = settings; node = nil
                case .node(let subscription, let selected): proxy = nil; node = (subscription, selected)
                case .missing, .missingNode: return
                }
                // The same persistent store may still be in use by an older Runner.
                lock = try ProfileLock.acquire(profileID: profile.id, in: workspace.locksDirectory)
                let outbound = try await RunnerPreparation.prepareOwnedOutbound(profile: profile, proxy: proxy, boundNode: node,
                                                                               workspace: workspace, useSystemProxy: useSystemProxy)
                prepared = outbound.resources
                try Task.checkCancellation()
                let output = try WebViewConfigurationFactory(credentials: KeychainCredentialStore()).make(
                    profile: outbound.profile, proxy: outbound.proxy,
                    directBridge: outbound.directBridge.map { ($0.proxy, $0.password) }
                )
                let browser = BrowserSession(profile: outbound.profile, output: output, outboundDescription: outbound.description,
                                             diagnostics: .standardError(), workspace: workspace, embedded: true)
                browser.startEmbedded(url: profile.startURL, restore: restoreTabs)
                self.outbound = outbound.resources
                self.browser = browser
            } catch {
                prepared?.requestStop()
                lock = nil
                guard !Task.isCancelled else { return }
                if case ProfileLockError.alreadyRunning = error {
                    errorText = "此浏览器配置正在另一个窗口中使用。请关闭那个窗口后重试。"
                } else {
                    errorText = DisplayText.describe(error)
                }
            }
        }
    }

    func close() {
        startup?.cancel()
        browser?.closeEmbeddedBrowser()
        browser = nil
        outbound?.requestStop()
        outbound = nil
        lock = nil
    }

    func resolvePasswordSave(_ choice: BrowserWindowController.PasswordSaveChoice, id: UUID) {
        browser?.selectedEmbeddedTab?.resolvePasswordSave(choice, id: id)
    }
}

struct ManagerCustomPageView: View {
    @ObservedObject var session: ManagerCustomPageSession

    var body: some View {
        if let error = session.errorText {
            VStack(spacing: 12) {
                Text("无法打开浏览器").font(.headline)
                Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("重试") { session.start() }
            }
            .padding()
        } else if let browser = session.browser {
            EmbeddedBrowserView(browser: browser)
        } else {
            ProgressView("正在打开浏览器…")
        }
    }
}

struct EmbeddedBrowserToolbar: View {
    @ObservedObject var session: ManagerCustomPageSession

    var body: some View {
        if let browser = session.browser { ToolbarContent(browser: browser) }
    }

    private struct ToolbarContent: View {
        @ObservedObject var browser: BrowserSession

        var body: some View {
            if let active = browser.selectedEmbeddedTab {
                BrowserViewHost(view: active.embeddedToolbar, onAttach: active.focusAddressIfWanted)
            }
        }
    }
}

private struct EmbeddedBrowserView: View {
    @ObservedObject var browser: BrowserSession

    var body: some View {
        if let active = browser.selectedEmbeddedTab {
            VStack(spacing: 0) {
                if browser.openControllers.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            ForEach(browser.openControllers, id: \.self) { tab in
                                tabRow(tab)
                                    .frame(minWidth: 120, idealWidth: 180, maxWidth: 220)
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 32)
                    Divider()
                }

                BrowserViewHost(view: active.browserContent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(browser.showsEmbeddedTabOverview)
                    .overlay {
                        if browser.showsEmbeddedTabOverview { overview }
                    }
            }
        }
    }

    private func tabRow(_ tab: BrowserWindowController) -> some View {
        let isSelected = browser.selectedEmbeddedTab === tab
        return HStack(spacing: 8) {
            Button { browser.selectEmbeddedTab(tab) } label: {
                HStack(spacing: 6) {
                    if let icon = tab.tabIcon {
                        Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "globe").foregroundStyle(.secondary)
                    }
                    Text(tab.tabTitle).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Button { browser.closeEmbeddedTab(tab) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭标签页")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            if isSelected {
                SidebarSelectionFill(selected: true, hovered: false, radius: 6)
            } else {
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08))
            }
        }
    }

    private var overview: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                ForEach(browser.openControllers, id: \.self) { tab in
                    VStack(alignment: .leading, spacing: 10) {
                        tabRow(tab)
                        if let url = tab.displayURL {
                            Text(url.host ?? url.absoluteString)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(16)
        }
        .background(.regularMaterial)
        .accessibilityLabel("所有标签页")
        .onExitCommand { browser.showsEmbeddedTabOverview = false }
    }
}

struct BrowserViewHost: NSViewRepresentable {
    let view: NSView
    var onAttach: (() -> Void)?

    final class Container: NSView {
        var hostedView: NSView?
        var onAttach: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { onAttach?() }
        }

        func install(_ view: NSView) {
            guard hostedView !== view || view.superview !== self else { return }
            hostedView?.removeFromSuperview()
            hostedView = view
            view.removeFromSuperview()
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            if window != nil { onAttach?() }
        }
    }

    func makeNSView(context: Context) -> Container {
        let container = Container()
        updateNSView(container, context: context)
        return container
    }

    func updateNSView(_ container: Container, context: Context) {
        container.onAttach = onAttach
        container.install(view)
    }
}
