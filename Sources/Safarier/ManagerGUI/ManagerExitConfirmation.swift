import AppKit
import SwiftUI

struct ManagerExitConfirmation: View {
    struct ProcessRow: Identifiable {
        let name: String
        let pid: Int32
        var detail: String? = nil
        var id: Int32 { pid }
    }

    struct Request {
        let exitTitle: String
        let force: Bool
        let pendingWork: Int
        let rows: [ProcessRow]

        var title: String { force ? "强制退出 Safarier？" : "\(exitTitle)？" }
        var actionTitle: String {
            guard force else { return exitTitle }
            return rows.isEmpty ? "中断控制工作并退出" : "强制结束并退出"
        }
        var summary: String {
            if !force {
                return "将关闭当前安装的 Runner、受管理的 DSH 和 SFA 服务（含独立运行目录），然后退出 Manager。请先保存浏览器工作。"
            }
            if rows.isEmpty {
                return "继续会中断控制工作并退出 Manager。取消将保留 Manager；已退出的进程不会重新启动。"
            }
            return "以下进程未能正常退出。强制结束可能丢失未保存的页面或中断控制会话。取消将保留 Manager；已退出的进程不会重新启动。"
        }
        var pendingNotice: String? {
            guard pendingWork > 0 else { return nil }
            return force ? "将中断 \(pendingWork) 项控制工作" : "当前有 \(pendingWork) 项控制工作，强制退出会中断这些工作"
        }
    }

    let request: Request
    let onResponse: (Bool) -> Void
    @Environment(\.colorScheme) private var scheme
    private let rowHeight: CGFloat = 42

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: request.force ? "exclamationmark.triangle.fill" : "power")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(request.force ? Color.red : MetallicTheme.iconColor(for: scheme))
                    .frame(width: 40, height: 40)
                    .background(LiquidGlassBackground(radius: 12))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    Text(request.title)
                        .font(.system(size: 21, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(request.summary)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let notice = request.pendingNotice {
                Label(notice, systemImage: "bolt.horizontal.circle")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
            }

            if !request.rows.isEmpty { processList }

            HStack(spacing: 10) {
                Spacer()
                LiquidGlassButton(title: "取消", systemImage: nil, minWidth: 75) { onResponse(false) }
                    .help("取消（Esc 或回车）")
                LiquidGlassButton(title: request.actionTitle, systemImage: request.force ? "exclamationmark.triangle" : "power",
                                  variant: request.force ? .destructive : .prominent) { onResponse(true) }
            }
        }
        .padding(24)
        .frame(width: 508)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            LiquidGlassBackground(radius: 18)
                .background(MetallicTheme.chromeBackground(for: scheme), in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private var processList: some View {
        let label = request.force ? "剩余进程" : "将退出的进程"
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(label).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(request.rows.count) 项").font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 2)

            let rows = VStack(spacing: 0) {
                ForEach(request.rows) { row in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name).font(.system(size: 12, weight: .medium))
                            if let detail = row.detail {
                                Text(detail)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .truncationMode(.middle)
                                    .help(detail)
                            }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("PID \(String(row.pid))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                    .padding(.horizontal, 12)
                    .frame(height: rowHeight)
                    .overlay(alignment: .bottom) {
                        if row.id != request.rows.last?.id { Divider().padding(.horizontal, 12) }
                    }
                }
            }
            Group {
                if request.rows.count > 4 {
                    ScrollView { rows }
                        .frame(height: rowHeight * 4.5)
                } else {
                    rows
                }
            }
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
            .clipShape(RoundedRectangle(cornerRadius: 11))
        }
    }
}

/// A window-modal prompt, never a separate app-modal or behind-window blur surface.
@MainActor
final class ManagerExitSheet: NSWindow {
    private var responding = false

    static func present(_ request: ManagerExitConfirmation.Request, on parent: NSWindow, completion: @escaping (Bool) -> Void) {
        guard parent.attachedSheet == nil else { completion(false); return }
        let sheet = ManagerExitSheet(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.backgroundColor = .windowBackgroundColor
        sheet.title = request.title
        sheet.titleVisibility = .hidden
        sheet.titlebarAppearsTransparent = true
        sheet.titlebarSeparatorStyle = .none
        sheet.contentViewController = NSHostingController(rootView: ManagerExitConfirmation(request: request) { [weak sheet] in
            sheet?.respond(confirmed: $0)
        })
        if let size = sheet.contentView?.fittingSize { sheet.setContentSize(size) }
        parent.beginSheet(sheet) { completion($0 == .OK) }
    }

    override func sendEvent(_ event: NSEvent) {
        // Intercept Return, Escape and keypad Enter before a focused button can approve.
        if event.type == .keyDown, [36, 53, 76].contains(event.keyCode),
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            respond(confirmed: false)
            return
        }
        super.sendEvent(event)
    }

    private func respond(confirmed: Bool) {
        guard !responding, let sheetParent else { return }
        responding = true
        sheetParent.endSheet(self, returnCode: confirmed ? .OK : .cancel)
    }
}
