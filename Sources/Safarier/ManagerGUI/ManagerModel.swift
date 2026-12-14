import AppKit
import CryptoKit
import SwiftUI
import SafarierCore
import SafarierNetwork
import SafarierWebKit

enum RunState {
    case stopped
    /// 已经起了 Runner 进程，还没拿到 profile 锁。
    case starting
    case running
}

/// profile 的出站：直连、独立代理，或订阅节点（启动时经 sing-box 转成本地 SOCKS5）。
enum ProxyBinding {
    case direct
    case proxy(ProxySettings)
    /// proxyID 指向的代理已经被删除。
    case missing(UUID)
    case node(Subscription, SubscriptionNode)
    /// 绑定的订阅被删了，或刷新后没有这个名字的节点了。
    case missingNode(subscription: String?, node: String)
}

/// 图形管理器的状态。数据都在 SafarierWorkspace 的 JSON 里，这里只是读进来的副本；
/// 命令行在别处改了数据，窗口回到前台时会重新读。
@MainActor
final class ManagerModel: ObservableObject {
    enum Selection: Hashable {
        case profile(UUID)
        case subscription(UUID)
        case dshWeb
        case browser
    }

    enum Tab: String, CaseIterable, Identifiable {
        case profiles = "profiles"
        case subscriptions = "subscriptions"
        case dsh = "dsh"
        case browser = "browser"
        case settings = "settings"

        var id: String { rawValue }
    }

    enum Sheet: Identifiable {
        case newProfile
        case editProfile(Profile)
        case newSubscription
        case editCustomPage(CustomBrowserPage?)
        case jevConfig

        var id: String {
            switch self {
            case .newProfile: return "new-profile"
            case .editProfile(let profile): return "edit-\(profile.id.uuidString)"
            case .newSubscription: return "new-subscription"
            case .editCustomPage(let page): return page.map { "custom-page-\($0.id)" } ?? "new-custom-page"
            case .jevConfig: return "jev-config"
            }
        }
    }

    enum Confirmation {
        case deleteProfile(Profile)
        case purgeProfile(Profile)
        case deleteSubscription(Subscription)
    }

    struct Message: Identifiable {
        let id = UUID()
        var title: String
        var detail: String
    }

    let workspace: SafarierWorkspace

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var customPages: [CustomBrowserPage] = []
    @Published private(set) var proxies: [ProxySettings] = []
    @Published private(set) var subscriptions: [Subscription] = []
    @Published private(set) var running: Set<UUID> = []
    @Published private(set) var starting: Set<UUID> = []
    /// 正在拉取的订阅。
    @Published private(set) var refreshing: Set<UUID> = []
    /// 正在清理网站数据的 profile。
    @Published private(set) var purging: Set<UUID> = []
    /// 节点的测速结果缓存 (node.id -> NodeSpeedResult)
    @Published public private(set) var nodeSpeeds: [UUID: NodeSpeedResult] = [:]
    /// 正在测速的单个节点 ID 集合
    @Published public private(set) var testingNodeIDs: Set<UUID> = []
    /// 正在进行批量测速的订阅 ID 集合
    @Published public private(set) var batchTestingSubscriptionIDs: Set<UUID> = []
    private var batchTestTasks: [UUID: Task<Void, Never>] = [:]
    @Published var selectedTab: Tab = .profiles
    @Published var selection: Selection? {
        didSet {
            switch selection {
            case .profile:
                if selectedTab != .profiles { selectedTab = .profiles }
            case .subscription:
                if selectedTab != .subscriptions { selectedTab = .subscriptions }
            case .dshWeb:
                if selectedTab != .dsh { selectedTab = .dsh }
            case .browser:
                if selectedTab != .browser { selectedTab = .browser }
            case nil:
                break
            }
        }
    }
    @Published var sheet: Sheet?
    @Published var confirmation: Confirmation?
    @Published var message: Message?
    @Published private(set) var hostOperation: ManagerHostAction?

    @Published private(set) var browserSession: ManagerCustomPageSession?
    var browserStartPage: CustomBrowserPage? { customPages.first }
    let defaultBrowserProfileID: UUID
    private var monitor: Timer?
    private var activationObserver: NSObjectProtocol?
    private let hostService: any ManagerHostServicing
    private var hostAuthorization: [UUID: HostAuthorizationReceipt] = [:]

    init(workspace: SafarierWorkspace, hostService: (any ManagerHostServicing)? = nil) {
        self.workspace = workspace
        let identity = Array(SHA256.hash(data: Data(workspace.root.standardizedFileURL.path.utf8)))
        defaultBrowserProfileID = UUID(uuid: (
            identity[0], identity[1], identity[2], identity[3], identity[4], identity[5], identity[6], identity[7],
            identity[8], identity[9], identity[10], identity[11], identity[12], identity[13], identity[14], identity[15]
        ))
        self.hostService = hostService ?? ManagerHostDaemonService()
        reload()
        if let firstProfile = profiles.first {
            selection = .profile(firstProfile.id)
            selectedTab = .profiles
        } else if let firstSub = subscriptions.first {
            selection = .subscription(firstSub.id)
            selectedTab = .subscriptions
        } else {
            selectedTab = .profiles
        }
    }

    func switchTab(_ tab: Tab) {
        selectedTab = tab
        switch tab {
        case .profiles:
            if case .profile = selection {} else {
                selection = profiles.first.map { .profile($0.id) }
            }
        case .subscriptions:
            if case .subscription = selection {} else {
                selection = subscriptions.first.map { .subscription($0.id) }
            }
        case .dsh:
            selection = .dshWeb
        case .browser:
            openBrowser()
        case .settings:
            break
        }
    }

    // MARK: - 读取

    func reload() {
        do {
            let profiles: [Profile]
            do { profiles = try workspace.profiles.all() }
            catch { ManagerAutomationHooks.profilePermissionsChanged?([]); throw error }
            ManagerAutomationHooks.profilePermissionsChanged?(Set(profiles.filter(\.allowsAgentAccess).map(\.id)))
            let proxies = try workspace.proxies.all()
            let subscriptions = try workspace.subscriptions.all()
            if profiles != self.profiles { self.profiles = profiles }
            if proxies != self.proxies { self.proxies = proxies }
            if subscriptions != self.subscriptions { self.subscriptions = subscriptions }
        } catch {
            report("读取数据失败", error)
        }
        do {
            let pages = try workspace.customPages.all()
            if pages != customPages { customPages = pages }
            if browserSession != nil { prepareBrowser() }
        } catch {
            report("读取固定页面失败", error)
        }
        refreshRunningState()
        switch selection {
        case .profile(let id) where profile(id) == nil: selection = nil
        case .subscription(let id) where subscription(id) == nil: selection = nil
        default: break
        }
    }

    /// Runner 是独立进程，状态只能看锁：定时轮询，回到前台时顺便重读数据。
    func startMonitoring() {
        guard monitor == nil else { return }
        monitor = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshRunningState() }
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func refreshRunningState() {
        let now = Set(profiles.map(\.id).filter(workspace.isRunning))
        if now != running { running = now }
        if !starting.isDisjoint(with: now) { starting.subtract(now) }
        // Runner 被 SIGKILL 或崩溃时留下的 sing-box：没有 Runner 在跑的 profile 才清理。
        for profile in profiles where !now.contains(profile.id) && !starting.contains(profile.id) {
            SingboxProcessManager.reapOrphanIfIdle(profileID: profile.id, workspace: workspace)
        }
    }

    /// 绑定了这个订阅里某个节点的环境。
    func profiles(using subscription: Subscription) -> [Profile] {
        (profiles + customPages.map(\.browserProfile)).filter { $0.subscriptionID == subscription.id }
    }

    func profile(_ id: UUID) -> Profile? { profiles.first { $0.id == id } }
    func subscription(_ id: UUID) -> Subscription? { subscriptions.first { $0.id == id } }

    var selectedProfile: Profile? {
        guard case .profile(let id) = selection else { return nil }
        return profile(id)
    }

    func runState(_ id: UUID) -> RunState {
        if running.contains(id) { return .running }
        return starting.contains(id) ? .starting : .stopped
    }

    func proxyBinding(for profile: Profile) -> ProxyBinding {
        if let subscriptionID = profile.subscriptionID {
            let name = profile.nodeName ?? ""
            guard let subscription = subscription(subscriptionID) else { return .missingNode(subscription: nil, node: name) }
            guard let node = subscription.nodes.first(where: { $0.name == name }) else {
                return .missingNode(subscription: subscription.name, node: name)
            }
            return .node(subscription, node)
        }
        guard let id = profile.proxyID else { return .direct }
        return proxies.first { $0.id == id }.map(ProxyBinding.proxy) ?? .missing(id)
    }

    func saveCustomPage(_ page: CustomBrowserPage, isNew: Bool) throws {
        if isNew { try workspace.customPages.insert(page) }
        else { try workspace.customPages.update(page) }
        reload()
    }

    func openBrowser() {
        selection = .browser
        prepareBrowser()
        if browserSession?.errorText != nil { browserSession?.start() }
    }

    private func prepareBrowser() {
        let profile = browserStartPage?.browserProfile ?? Profile(id: defaultBrowserProfileID, name: "浏览器", mode: .persistent)
        let binding = proxyBinding(for: profile)
        let useSystemProxy = browserStartPage?.useSystemProxy == true
        if browserSession?.matches(profile, binding: binding, useSystemProxy: useSystemProxy) == true { return }
        let previous = browserSession
        let restoreTabs = previous == nil || previous?.startURL == profile.startURL
        previous?.close()
        let session = ManagerCustomPageSession(profile: profile, binding: binding, workspace: workspace,
                                               restoreTabs: restoreTabs, useSystemProxy: useSystemProxy)
        browserSession = session
        session.start()
    }

    var activeBrowserTab: BrowserWindowController? {
        guard selectedTab == .browser, sheet == nil else { return nil }
        return browserSession?.browser?.selectedEmbeddedTab
    }

    func closeBrowserSession() {
        browserSession?.close()
        browserSession = nil
    }

    // MARK: - Runner

    func launch(_ profile: Profile) {
        guard runState(profile.id) == .stopped else { return }
        // Runner 找不到节点对应的代理内核（sing-box 或 mihomo）也会失败退出，这里先拦下来，提示更直接。
        if profile.subscriptionID != nil {
            var engine = ProxyCoreEngine.singbox
            if case .node(_, let node) = proxyBinding(for: profile) { engine = node.proxyEngine }
            let executable = engine.defaultExecutableURL
            if !FileManager.default.isExecutableFile(atPath: executable.path) {
                report("无法启动「\(profile.name)」", SingboxProcessError.executableNotFound(executable))
                return
            }
        }
        let logURL = workspace.runnerLogURL(for: profile.id)
        let logOffset = (try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? UInt64) ?? 0
        let spawner = FoundationProcessSpawner { [weak self] exit in
            Task { @MainActor in
                self?.runnerExited(profile, exit, logURL: logURL, logOffset: logOffset)
            }
        }
        do {
            #if SAFARIER_BOUND_LOCAL_CANDIDATE
            if let launch = ManagerAutomationHooks.launchRegisteredInteractive {
                try launch(profile, spawner)
            } else {
                try workspace.launch(profile, launcher: RunnerLauncher(spawner: spawner, logDirectory: workspace.logsDirectory))
            }
            #else
            try workspace.launch(profile, launcher: RunnerLauncher(spawner: spawner, logDirectory: workspace.logsDirectory))
            #endif
            starting.insert(profile.id)
            // 进程活着却一直没拿到锁（卡住）时，别让按钮永远停在"正在启动"。
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                self?.starting.remove(profile.id)
            }
        } catch {
            report("无法启动「\(profile.name)」", error)
        }
    }

    private func runnerExited(_ profile: Profile, _ exit: ProcessExit, logURL: URL, logOffset: UInt64) {
        starting.remove(profile.id)
        refreshRunningState()
        guard exit.isFailure else { return }
        let reason = exit.uncaughtSignal ? "Runner 被信号 \(exit.status) 结束。" : "Runner 退出码 \(exit.status)。"
        let detail = [reason, Self.logTail(logURL, from: logOffset), "日志：\(logURL.path)"].compactMap { $0 }
        message = Message(title: "「\(profile.name)」启动失败或异常退出", detail: detail.joined(separator: "\n\n"))
    }

    /// 本次启动之后新写入日志的最后几行。
    private static func logTail(_ url: URL, from offset: UInt64, maxLines: Int = 12) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n").suffix(maxLines)
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func bringToFront(_ profile: Profile) {
        _ = try? RunnerForeground.activate(profileID: profile.id, workspace: workspace, verificationTimeout: 0)
    }

    /// 和在 Runner 里按 ⌘Q 一样，正常退出、释放锁。
    func stop(_ profile: Profile) {
        guard let pid = workspace.runnerPID(profile.id) else { return }
        if let app = NSRunningApplication(processIdentifier: pid), app.terminate() { return }
        kill(pid, SIGTERM)
    }

    func hostActionEnabled(_ action: ManagerHostAction, for profile: Profile?) -> Bool {
        guard let profile, ManagerHostMenuPolicy.enabled(action, profile: profile, busy: hostOperation != nil)
        else { return false }
        switch action {
        case .authorize: return hostAuthorization[profile.id]?.status != "pending"
        case .authorizationStatus: return hostAuthorization[profile.id] != nil
        default: return true
        }
    }

    func performHostAction(_ action: ManagerHostAction, for profile: Profile) {
        guard hostActionEnabled(action, for: profile) else { return }
        hostOperation = action
        Task { [weak self] in
            guard let self else { return }
            defer { self.hostOperation = nil }
            do {
                if action == .authorize || action == .authorizationStatus {
                    let requestID = action == .authorizationStatus ? hostAuthorization[profile.id]?.requestID : nil
                    guard action == .authorize || requestID != nil else { return }
                    let receipt = try await hostService.authorization(profileID: profile.id, requestID: requestID)
                    hostAuthorization[profile.id] = receipt
                    let guidance = receipt.status == "pending"
                        ? "\n请处理 macOS 提示，再通过「查看授权结果」查询。"
                        : ""
                    message = Message(title: "「\(profile.name)」Host 授权结果", detail: receipt.statusDescription + guidance)
                    return
                }
                let detail = try await hostService.perform(action, profileID: profile.id)
                let title: String
                switch action {
                case .start: title = "已启动「\(profile.name)」Host"
                case .status: title = "「\(profile.name)」Host 状态"
                case .stop:
                    hostAuthorization[profile.id] = nil
                    title = "已停止「\(profile.name)」Host"
                case .authorize, .authorizationStatus: return
                }
                message = Message(title: title, detail: detail)
            } catch {
                report("「\(profile.name)」Host 操作失败", error)
            }
        }
    }

    // MARK: - profile

    func save(_ profile: Profile, isNew: Bool) throws {
        if isNew {
            try workspace.profiles.insert(profile)
        } else {
            try workspace.profiles.update(profile)
        }
        // Re-read persisted permissions before a later reload can fail on unrelated data.
        let persisted = try? workspace.profiles.all()
        ManagerAutomationHooks.profilePermissionsChanged?(Set((persisted ?? []).filter(\.allowsAgentAccess).map(\.id)))
        reload()
        selection = .profile(profile.id)
    }

    /// 复制环境：设置全部照抄、换新 ID，名字加「副本」后缀；网站数据（Cookie、登录状态）不复制。
    @discardableResult
    func duplicate(_ profile: Profile) -> Profile? {
        let name = Profile.duplicateName(for: profile.name, existing: Set(profiles.map(\.name)))
        let copy = profile.duplicated(name: name)
        do {
            try workspace.profiles.insert(copy)
        } catch {
            report("复制「\(profile.name)」失败", error)
            return nil
        }
        reload()
        selection = .profile(copy.id)
        return copy
    }

    /// 先清数据再删记录：清除失败时记录还在，可以重试（与命令行 `profile delete --purge-data` 一致）。
    func delete(_ profile: Profile, purgeData: Bool) {
        guard runState(profile.id) == .stopped, !purging.contains(profile.id) else { return }
        Task {
            do {
                if purgeData, profile.mode == .persistent {
                    purging.insert(profile.id)
                    defer { purging.remove(profile.id) }
                    try await DataStoreManager().removePersistentData(for: profile.id)
                }
                _ = try BookmarkStore(workspace: workspace, profileID: profile.id).deleteProfile {
                    try workspace.profiles.delete(id: profile.id)
                }
                workspace.removeRunnerArtifacts(for: profile.id)
                reload()
            } catch BookmarkStore.Error.profileDeletedCleanupFailed {
                workspace.removeRunnerArtifacts(for: profile.id)
                reload()
                message = Message(title: "环境已删除，收藏清理未完成", detail: BookmarkStore.Error.profileDeletedCleanupFailed.localizedDescription)
            } catch {
                report("删除「\(profile.name)」失败", error)
            }
        }
    }

    func purgeData(_ profile: Profile) {
        guard profile.mode == .persistent, runState(profile.id) == .stopped, !purging.contains(profile.id) else { return }
        purging.insert(profile.id)
        Task {
            defer { purging.remove(profile.id) }
            do {
                try await DataStoreManager().removePersistentData(for: profile.id)
                message = Message(title: "已清理「\(profile.name)」", detail: "Cookie、登录状态、本地存储和缓存都已删除，环境配置保留。")
            } catch {
                report("清理「\(profile.name)」的数据失败", error)
            }
        }
    }

    // MARK: - 订阅

    /// 与命令行 `sub add` 一致：订阅网址先拉取成功再保存；直接粘贴的节点链接先解析成功，原文存成本机文件，订阅地址指向它。
    /// 混着不支持的协议（hysteria2 等）时导入其余节点，并提示跳过了哪些。
    func addSubscription(name: String, input: String) async throws {
        let id = UUID()
        let url: URL
        let result: SubscriptionParseResult
        if let remote = InlineSubscription.subscriptionURL(from: input) {
            url = remote
            result = try await SubscriptionFetcher().fetchResult(from: remote)
        } else {
            let stored = try InlineSubscription.store(input, id: id, in: workspace.root)
            url = stored.url
            result = stored.result
        }
        let subscription = Subscription(id: id, name: name, url: url, updatedAt: Date(), nodes: result.nodes)
        do {
            try workspace.subscriptions.insert(subscription)
        } catch {
            InlineSubscription.remove(url, in: workspace.root)
            throw error
        }
        reload()
        selection = .subscription(subscription.id)
        if result.hasNotices {
            message = Message(title: "已添加「\(name)」", detail: DisplayText.importSummary(result))
        }
    }

    /// 订阅是不是直接粘贴的节点链接（保存在本机）。
    func isInline(_ subscription: Subscription) -> Bool {
        InlineSubscription.isInline(subscription.url, in: workspace.root)
    }

    func refresh(_ subscription: Subscription) {
        guard !refreshing.contains(subscription.id) else { return }
        refreshing.insert(subscription.id)
        Task {
            defer { refreshing.remove(subscription.id) }
            do {
                let result = try await SubscriptionFetcher().fetchResult(from: subscription.url)
                let nodes = result.nodes
                // 拉取期间记录可能在别处被改动或删除：以文件里的最新记录为准，只换节点。
                guard var latest = try workspace.subscriptions.record(id: subscription.id) else { return }
                // 订阅这次返回的内容里没有节点（服务器偶尔返回空内容）：不拿空列表覆盖已有节点，否则绑定它们的环境全部失效。
                if nodes.isEmpty, !latest.nodes.isEmpty {
                    message = Message(title: "刷新「\(subscription.name)」没有拿到节点", detail: "订阅这次返回的内容里没有可用节点，保留原来的 \(latest.nodes.count) 个节点。")
                    return
                }
                latest.nodes = nodes
                latest.updatedAt = Date()
                try workspace.subscriptions.update(latest)
                reload()
                if result.hasNotices {
                    message = Message(title: "已刷新「\(subscription.name)」", detail: DisplayText.importSummary(result))
                }
            } catch {
                report("刷新「\(subscription.name)」失败", error)
            }
        }
    }

    func refreshAllSubscriptions() {
        subscriptions.forEach(refresh)
    }

    // MARK: - 节点测速

    /// 单个节点测速
    func testSpeed(node: SubscriptionNode) {
        let nodeID = node.id
        guard !testingNodeIDs.contains(nodeID) else { return }
        testingNodeIDs.insert(nodeID)
        Task {
            let result = await NodeSpeedTester.test(node: node)
            self.nodeSpeeds[nodeID] = result
            self.testingNodeIDs.remove(nodeID)
        }
    }

    /// 一键测速订阅内的所有节点（受控并发）
    func testAllSpeed(subscription: Subscription) {
        let subID = subscription.id
        guard !batchTestingSubscriptionIDs.contains(subID) else { return }
        batchTestingSubscriptionIDs.insert(subID)

        let nodes = subscription.nodes
        for node in nodes {
            testingNodeIDs.insert(node.id)
        }

        let task = Task { [weak self] in
            _ = await NodeSpeedTester.testBatch(nodes: nodes, maxConcurrent: 12) { [weak self] nodeID, result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.nodeSpeeds[nodeID] = result
                    self.testingNodeIDs.remove(nodeID)
                }
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.batchTestingSubscriptionIDs.remove(subID)
                self.batchTestTasks.removeValue(forKey: subID)
                for node in nodes {
                    self.testingNodeIDs.remove(node.id)
                }
            }
        }
        batchTestTasks[subID] = task
    }

    /// 取消某订阅的批量测速
    func cancelBatchSpeedTest(subscriptionID: UUID) {
        if let task = batchTestTasks.removeValue(forKey: subscriptionID) {
            task.cancel()
        }
        batchTestingSubscriptionIDs.remove(subscriptionID)
        if let sub = subscriptions.first(where: { $0.id == subscriptionID }) {
            for node in sub.nodes {
                testingNodeIDs.remove(node.id)
            }
        }
    }

    func delete(_ subscription: Subscription) {
        let users = profiles(using: subscription)
        guard users.isEmpty else {
            message = Message(
                title: "订阅「\(subscription.name)」还在使用",
                detail: "以下环境或固定页面使用了它的节点：\(users.map(\.name).joined(separator: "、"))。请先修改对应的出站配置。"
            )
            return
        }
        do {
            try workspace.subscriptions.delete(id: subscription.id)
            InlineSubscription.remove(subscription.url, in: workspace.root)
            reload()
        } catch {
            report("删除订阅「\(subscription.name)」失败", error)
        }
    }

    func report(_ title: String, _ error: Error) {
        message = Message(title: title, detail: DisplayText.describe(error))
    }
}
