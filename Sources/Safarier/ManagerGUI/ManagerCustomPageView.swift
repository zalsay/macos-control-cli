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

/// Chrome 风格页签轮廓：顶部凸圆角，底部向外展开的凹圆角（倒圆角）。
struct ChromeTabShape: Shape {
    var topRadius: CGFloat = 8
    var bottomRadius: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let rB = max(0, min(bottomRadius, rect.width / 4, rect.height / 2))
        let rT = max(0, min(topRadius, (rect.width - 2 * rB) / 2, rect.height - rB))
        let minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY

        var path = Path()
        path.move(to: CGPoint(x: minX, y: maxY))
        if rB > 0 {
            path.addArc(
                center: CGPoint(x: minX, y: maxY - rB),
                radius: rB,
                startAngle: .degrees(90),
                endAngle: .degrees(0),
                clockwise: true
            )
        }
        path.addLine(to: CGPoint(x: minX + rB, y: minY + rT))
        if rT > 0 {
            path.addArc(
                center: CGPoint(x: minX + rB + rT, y: minY + rT),
                radius: rT,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
        }
        path.addLine(to: CGPoint(x: maxX - rB - rT, y: minY))
        if rT > 0 {
            path.addArc(
                center: CGPoint(x: maxX - rB - rT, y: minY + rT),
                radius: rT,
                startAngle: .degrees(270),
                endAngle: .degrees(0),
                clockwise: false
            )
        }
        path.addLine(to: CGPoint(x: maxX - rB, y: maxY - rB))
        if rB > 0 {
            path.addArc(
                center: CGPoint(x: maxX, y: maxY - rB),
                radius: rB,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
        }
        path.closeSubpath()
        return path
    }
}

enum EmbeddedBrowserTabLayout {
    static func showsTrailingSeparator(
        at index: Int,
        count: Int,
        selectedIndex: Int?,
        hoveredIndex: Int?
    ) -> Bool {
        guard index >= 0, index + 1 < count else { return false }
        if index == selectedIndex || index + 1 == selectedIndex { return false }
        if index == hoveredIndex || index + 1 == hoveredIndex { return false }
        return true
    }
}

struct EmbeddedBrowserTabScrollStrip<Selection: Hashable, Content: View>: View {
    static var stripHeight: CGFloat { 34 }
    static var topPadding: CGFloat { 5 }

    let selection: Selection?
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    content()
                }
                .padding(.horizontal, 10)
                .padding(.top, Self.topPadding)
                .frame(height: Self.stripHeight, alignment: .bottom)
            }
            .scrollIndicators(.never)
            .frame(height: Self.stripHeight)
            .background(MetallicTheme.chromeBackground(for: colorScheme).opacity(colorScheme == .dark ? 0.60 : 0.85))
            .onChange(of: selection) { _, target in
                guard let target else { return }
                if reduceMotion {
                    proxy.scrollTo(target)
                } else {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        proxy.scrollTo(target)
                    }
                }
            }
        }
    }
}

struct EmbeddedBrowserTabItem: View {
    static var topRadius: CGFloat { 8 }
    static var bottomRadius: CGFloat { 8 }
    static var height: CGFloat { 29 }

    let title: String
    let icon: NSImage?
    let isSelected: Bool
    var showsTrailingSeparator: Bool = false
    let onSelect: () -> Void
    let onClose: () -> Void
    var onHoverChange: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false
    @State private var isCloseHovered = false

    private var selectedFillColor: Color {
        if colorScheme == .dark {
            return MetallicTheme.brushedSilver.opacity(contrast == .increased ? 0.26 : 0.17)
        }
        return Color.white.opacity(contrast == .increased ? 1.0 : 0.96)
    }

    private var hoverFillColor: Color {
        if colorScheme == .dark {
            return MetallicTheme.brushedSilver.opacity(0.09)
        }
        return Color.white.opacity(0.50)
    }

    private var separatorColor: Color {
        if colorScheme == .dark {
            return MetallicTheme.brushedSilver.opacity(contrast == .increased ? 0.34 : 0.22)
        }
        return MetallicTheme.darkText.opacity(contrast == .increased ? 0.30 : 0.20)
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 14, height: 14)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    } else {
                        Image(systemName: "globe")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 14)
                    }
                    Text(title)
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isCloseHovered || isSelected ? Color.primary : Color.secondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.primary.opacity(isCloseHovered ? 0.12 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { isCloseHovered = $0 }
            .accessibilityLabel("关闭标签页")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: Self.height)
        .background {
            if isSelected {
                ChromeTabShape(topRadius: Self.topRadius, bottomRadius: Self.bottomRadius)
                    .fill(selectedFillColor)
                    .padding(.horizontal, -Self.bottomRadius)
                    .allowsHitTesting(false)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hoverFillColor)
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .trailing) {
            if showsTrailingSeparator {
                Capsule()
                    .fill(separatorColor)
                    .frame(width: 1, height: 15)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
            onHoverChange?(hovering)
        }
        .onDisappear {
            if isHovered {
                isHovered = false
                onHoverChange?(false)
            }
        }
    }
}

private struct EmbeddedBrowserView: View {
    @ObservedObject var browser: BrowserSession
    @State private var hoveredTabID: ObjectIdentifier?

    var body: some View {
        if let active = browser.selectedEmbeddedTab {
            VStack(spacing: 0) {
                if browser.openControllers.count > 1 {
                    let tabs = browser.openControllers
                    let selectedIndex = tabs.firstIndex(where: { $0 === browser.selectedEmbeddedTab })
                    let hoveredIndex = hoveredTabID.flatMap { id in
                        tabs.firstIndex(where: { ObjectIdentifier($0) == id })
                    }
                    EmbeddedBrowserTabScrollStrip(selection: browser.selectedEmbeddedTab) {
                        ForEach(Array(tabs.enumerated()), id: \.element) { index, tab in
                            let isSelected = index == selectedIndex
                            let isHovered = index == hoveredIndex
                            let tabID = ObjectIdentifier(tab)
                            EmbeddedBrowserTabItem(
                                title: tab.tabTitle,
                                icon: tab.tabIcon,
                                isSelected: isSelected,
                                showsTrailingSeparator: EmbeddedBrowserTabLayout.showsTrailingSeparator(
                                    at: index,
                                    count: tabs.count,
                                    selectedIndex: selectedIndex,
                                    hoveredIndex: hoveredIndex
                                ),
                                onSelect: { browser.selectEmbeddedTab(tab) },
                                onClose: { browser.closeEmbeddedTab(tab) },
                                onHoverChange: { hovering in
                                    if hovering {
                                        hoveredTabID = tabID
                                    } else if hoveredTabID == tabID {
                                        hoveredTabID = nil
                                    }
                                }
                            )
                            .frame(minWidth: 120, idealWidth: 180, maxWidth: 220)
                            .zIndex(isSelected ? 2 : (isHovered ? 1 : 0))
                            .id(tab)
                        }
                    }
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

    private func overviewTabRow(_ tab: BrowserWindowController) -> some View {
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
                        overviewTabRow(tab)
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
