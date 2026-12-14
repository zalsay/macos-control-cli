import SwiftUI
import SafarierCore

/// Manager 浏览器的起始页和网络出口设置。
struct CustomBrowserPageEditorView: View {
    @ObservedObject var model: ManagerModel
    let original: CustomBrowserPage?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var name: String
    @State private var address: String
    @State private var outboundKind: OutboundKind
    @State private var proxyID: UUID?
    @State private var subscriptionID: UUID?
    @State private var nodeName: String?
    @State private var activePicker: OutboundPicker?
    @State private var errorText: String?

    private enum OutboundKind: Hashable {
        case direct, systemProxy, proxy, node

        init(page: CustomBrowserPage?) {
            if page?.useSystemProxy == true { self = .systemProxy }
            else if page?.subscriptionID != nil { self = .node }
            else if page?.proxyID != nil { self = .proxy }
            else { self = .direct }
        }
    }

    private enum OutboundPicker {
        case proxy, subscription, node

        var title: String {
            switch self {
            case .proxy: return "选择代理"
            case .subscription: return "选择订阅"
            case .node: return "选择节点"
            }
        }
    }

    init(model: ManagerModel, original: CustomBrowserPage?) {
        self.model = model
        self.original = original
        _name = State(initialValue: original?.name ?? "")
        _address = State(initialValue: original?.url?.absoluteString ?? "")
        _outboundKind = State(initialValue: OutboundKind(page: original))
        _proxyID = State(initialValue: original?.proxyID)
        _subscriptionID = State(initialValue: original?.subscriptionID)
        _nodeName = State(initialValue: original?.nodeName)
    }

    private var chromeBackground: Color { MetallicTheme.chromeBackground(for: colorScheme) }
    private var chromeOpacity: Double { MetallicTheme.chromeOpacity(for: colorScheme) }
    private var contentBackground: Color {
        colorScheme == .dark
            ? Color(red: 0x07 / 255.0, green: 0x0A / 255.0, blue: 0x10 / 255.0).opacity(0.95)
            : Color(red: 0xFA / 255.0, green: 0xFB / 255.0, blue: 0xFD / 255.0).opacity(0.95)
    }
    private var inputBackground: Color { Color.black.opacity(colorScheme == .dark ? 0.25 : 0.05) }
    private var inputBorderColor: Color { Color.white.opacity(colorScheme == .dark ? 0.12 : 0.18) }
    private var selectedSubscription: Subscription? { subscriptionID.flatMap(model.subscription) }
    private var selectedNode: SubscriptionNode? {
        guard let nodeName else { return nil }
        return selectedSubscription?.nodes.first { $0.name == nodeName }
    }
    private var outboundIsValid: Bool {
        switch outboundKind {
        case .direct, .systemProxy: return true
        case .proxy: return model.proxies.contains { $0.id == proxyID }
        case .node: return selectedNode != nil
        }
    }

    private func inputContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(inputBackground)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(inputBorderColor, lineWidth: 0.8))
            )
    }

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
            contentBackground
            AmbientLiquidBackdrop()

            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.2)

                ScrollView {
                    VStack(spacing: 16) {
                        basicInfoCard
                        outboundCard
                    }
                    .padding(20)
                }

                Divider().opacity(0.2)
                bottomBar
            }
            .disabled(activePicker != nil)
            .accessibilityHidden(activePicker != nil)
        }
        .frame(width: 640, height: 540)
        // 选择面板以整个编辑弹窗为边界，避免被滚动区或弹窗边缘裁切。
        .overlay {
            if let activePicker {
                selectionPanel(activePicker)
            }
        }
        .onChange(of: address) { _, _ in errorText = nil }
        .onChange(of: outboundKind) { _, _ in errorText = nil }
        .onChange(of: subscriptionID) { _, _ in
            if let nodes = selectedSubscription?.nodes, nodes.count == 1 {
                nodeName = nodes[0].name
            } else if selectedNode == nil {
                nodeName = nil
            }
            errorText = nil
        }
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(MetallicTheme.prominentGradient)
                    .frame(width: 42, height: 42)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(MetallicTheme.chromeBorder(for: colorScheme), lineWidth: 0.8))
                Image(systemName: "globe")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MetallicTheme.darkText)
            }
            Text("浏览器设置")
                .font(.system(size: 16, weight: .bold))
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(chromeBackground.opacity(chromeOpacity))
    }

    private var basicInfoCard: some View {
        LiquidGlassCard(title: "页面信息", systemImage: "globe") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("浏览器名称").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    inputContainer {
                        TextField("例如：工作台", text: $name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("起始网址（可选）").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    inputContainer {
                        TextField("https://example.com", text: $address)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, design: .monospaced))
                    }
                }
            }
        }
    }

    private var outboundCard: some View {
        LiquidGlassCard(title: "网络出口", systemImage: "network") {
            VStack(alignment: .leading, spacing: 14) {
                Picker("出站方式", selection: $outboundKind) {
                    Text("直连").tag(OutboundKind.direct)
                    Text("本机代理").tag(OutboundKind.systemProxy)
                    Text("独立代理").tag(OutboundKind.proxy)
                    Text("订阅节点").tag(OutboundKind.node)
                }
                .pickerStyle(.segmented)

                switch outboundKind {
                case .direct:
                    Label("页面将直接连接网络", systemImage: "link")
                        .font(.caption).foregroundStyle(.secondary)
                case .systemProxy:
                    Label("跟随 macOS 系统代理设置", systemImage: "network")
                        .font(.caption).foregroundStyle(.secondary)
                case .proxy:
                    selectionField("代理", value: model.proxies.first { $0.id == proxyID }?.name, picker: .proxy)
                case .node:
                    selectionField("订阅", value: selectedSubscription?.name, picker: .subscription)
                    selectionField("节点", value: selectedNode?.name, picker: .node)
                        .disabled(selectedSubscription == nil)
                }
            }
        }
    }

    private func selectionField(_ title: String, value: String?, picker: OutboundPicker) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Button {
                activePicker = picker
            } label: {
                HStack(spacing: 8) {
                    Text(value ?? "\(picker.title)…")
                        .foregroundStyle(value == nil ? .secondary : .primary)
                        .lineLimit(1)
                    if picker == .node, let selectedNode {
                        ProtocolBadge(type: selectedNode.type)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidGlassShapeButtonStyle(
                variant: .regular, hovered: false, shape: RoundedRectangle(cornerRadius: 8)
            ))
            .accessibilityLabel(title)
            .accessibilityValue(value ?? "\(picker.title)…")
        }
    }

    private func selectionPanel(_ picker: OutboundPicker) -> some View {
        ZStack {
            Color.black.opacity(0.3)
                .onTapGesture { activePicker = nil }
                .accessibilityHidden(true)

            LiquidGlassCard(title: picker.title, systemImage: "network") {
                LiquidGlassIconButton(systemImage: "xmark") { activePicker = nil }
                    .help("取消选择")
                    .accessibilityLabel("取消选择")
                    .keyboardShortcut(.cancelAction)
            } content: {
                switch picker {
                case .proxy:
                    selectionList(model.proxies, name: \.name, selection: $proxyID)
                case .subscription:
                    selectionList(model.subscriptions, name: \.name, selection: $subscriptionID)
                case .node:
                    NodePickerView(nodes: selectedSubscription?.nodes ?? [], selection: nodeName, nodeSpeeds: model.nodeSpeeds) {
                        nodeName = $0
                        activePicker = nil
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .fixedSize()
            .background(contentBackground, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func selectionList<Item: Identifiable>(_ items: [Item], name: KeyPath<Item, String>, selection: Binding<UUID?>) -> some View where Item.ID == UUID {
        ScrollView {
            VStack(spacing: 4) {
                selectionRow("不选择", isSelected: selection.wrappedValue == nil) {
                    selection.wrappedValue = nil
                }
                ForEach(items) { item in
                    selectionRow(item[keyPath: name], isSelected: selection.wrappedValue == item.id) {
                        selection.wrappedValue = item.id
                    }
                }
            }
        }
        .frame(width: 400, height: 240)
    }

    private func selectionRow(_ name: String, isSelected: Bool, select: @escaping () -> Void) -> some View {
        Button {
            select()
            activePicker = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(MetallicTheme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(MetallicTheme.accent.opacity(isSelected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).font(.caption).lineLimit(2)
            } else if let original, model.runState(original.id) != .stopped {
                Label("浏览器正在运行，配置将在下次启动时生效", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            LiquidGlassButton(title: "取消", systemImage: nil, variant: .regular, size: .regular) { dismiss() }
                .keyboardShortcut(.cancelAction)
            LiquidGlassButton(title: "保存修改", systemImage: "checkmark", variant: .prominent, size: .regular) { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(!outboundIsValid)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(chromeBackground.opacity(chromeOpacity))
    }

    private func save() {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = input.isEmpty ? nil : URL(string: input)
        let scheme = url?.scheme?.lowercased() ?? ""
        guard input.isEmpty || (["http", "https"].contains(scheme) && url?.host?.isEmpty == false) else {
            errorText = "请输入完整的 HTTP 或 HTTPS 网址。"
            return
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = CustomBrowserPage(id: original?.id ?? model.defaultBrowserProfileID, name: title.isEmpty ? url?.host ?? "浏览器" : title, url: url,
            proxyID: outboundKind == .proxy ? proxyID : nil, subscriptionID: outboundKind == .node ? subscriptionID : nil,
            nodeName: outboundKind == .node ? nodeName : nil, useSystemProxy: outboundKind == .systemProxy ? true : nil,
            createdAt: original?.createdAt ?? Date())
        do {
            try model.saveCustomPage(page, isNew: original == nil)
            dismiss()
        } catch {
            errorText = DisplayText.describe(error)
        }
    }
}
