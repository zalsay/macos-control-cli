import AppKit
import SwiftUI

struct DshSettingsDetailView: View {
    @ObservedObject private var service = DshService.shared

    private var token: String? {
        guard case .running(let url) = service.status else { return nil }
        return DshStartupURL.token(in: url)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("DSH 工作台")
                    .font(.title2.bold())
                let token = self.token
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("启动 Token")
                            .font(.headline)
                        if let token {
                            Text(verbatim: DshTokenPreview.masked(token))
                                .font(.system(.body, design: .monospaced))
                        }
                        Text(token == nil ? "DSH 运行后可查看当前 Token。" : "仅在受信任的设备上使用。重启服务后会换新。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let token {
                        DshTokenButton(token: token)
                    }
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum DshTokenPreview {
    static func masked(_ token: String) -> String {
        let mask = "••••"
        guard token.count > 8 else { return mask }
        return "\(token.prefix(4))\(mask)\(token.suffix(4))"
    }
}

private struct DshTokenButton: View {
    let token: String
    @State private var isShowing = false
    @State private var copied = false

    var body: some View {
        Button("查看 Token") { isShowing.toggle() }
            .onChange(of: token) {
                isShowing = false
                copied = false
            }
            .popover(isPresented: $isShowing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("DSH 启动 Token")
                        .font(.headline)
                    ScrollView {
                        Text(verbatim: token)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 76)
                    HStack {
                        Spacer()
                        Button(copied ? "已复制" : "复制 Token") {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(token, forType: .string)
                        }
                    }
                }
                .padding(14)
                .frame(width: 355)
                .onDisappear { copied = false }
            }
    }
}
