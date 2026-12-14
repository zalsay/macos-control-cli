import AppKit
import SwiftUI

@main @MainActor
struct ExitConfirmationSmoke {
    static func main() async {
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
            FileHandle.standardError.write(Data("Exit sheet test timed out\n".utf8))
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 580),
                              styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.isOpaque = true
        defer { parent.close() }

        let normal = ManagerExitConfirmation.Request(exitTitle: "完整退出Safarier", force: false, pendingWork: 0, rows: [
            .init(name: "Manager", pid: 1200),
            .init(name: "Runner 浏览器", pid: 1201),
            .init(name: "SFA 服务", pid: 1202, detail: #""/Users/demo/.safarier-control""#),
            .init(name: "本 Manager 启动的 DSH", pid: 1203),
        ])
        let force = ManagerExitConfirmation.Request(exitTitle: normal.exitTitle, force: true, pendingWork: 2, rows: [normal.rows[1], normal.rows[2]])
        let pendingOnly = ManagerExitConfirmation.Request(exitTitle: normal.exitTitle, force: true, pendingWork: 2, rows: [])
        precondition(normal.actionTitle == normal.exitTitle && normal.pendingNotice == nil)
        precondition(force.pendingNotice?.contains("2") == true)
        precondition(pendingOnly.actionTitle == "中断控制工作并退出")

        for request in [normal, force] {
            for (key, characters): (UInt16, String) in [(36, "\r"), (53, "\u{1b}"), (76, "\u{3}")] {
                let confirmed = await response(to: request, on: parent) { sheet in
                    ManagerExitSheet.present(request, on: parent) { precondition(!$0, "Do not queue a second approval") }
                    guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                       windowNumber: sheet.windowNumber, context: nil, characters: characters,
                                                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key) else {
                        preconditionFailure("Unable to construct test key event")
                    }
                    sheet.sendEvent(event)
                }
                precondition(!confirmed, "Return, keypad Enter and Escape must only cancel")
            }
            for approval in [false, true] {
                let confirmed = await response(to: request, on: parent) { sheet in
                    // Local window events only: exercise the real SwiftUI buttons, not the host's input stream.
                    let point = NSPoint(x: sheet.frame.width - (approval ? 60 : 220), y: 38)
                    for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                            windowNumber: sheet.windowNumber, context: nil, eventNumber: 0,
                                                            clickCount: 1, pressure: 1) else {
                            preconditionFailure("Unable to construct test mouse event")
                        }
                        sheet.sendEvent(event)
                    }
                }
                precondition(confirmed == approval, "Cancel and confirm must produce different responses")
            }
        }

        var sheetHeights: [CGFloat] = []
        for count in [5, 20] {
            let rows = (0..<count).map { ManagerExitConfirmation.ProcessRow(name: "SFA 服务", pid: Int32(1200 + $0)) }
            let request = ManagerExitConfirmation.Request(exitTitle: normal.exitTitle, force: false, pendingWork: 0, rows: rows)
            _ = await response(to: request, on: parent) { sheet in
                sheetHeights.append(sheet.frame.height)
                parent.endSheet(sheet, returnCode: .cancel)
            }
        }
        precondition(sheetHeights[0] == sheetHeights[1], "Long process lists must scroll instead of expanding the sheet")

        if let output = ProcessInfo.processInfo.environment["SAFARIER_EXIT_PREVIEW"] {
            renderPreview(normal: normal, force: force, at: URL(fileURLWithPath: output))
        }
        print("Exit confirmation passed: 6 key cancellations, 4 button actions, duplicate-sheet guard, and bounded list height.")
    }

    static func response(to request: ManagerExitConfirmation.Request, on parent: NSWindow, perform: (NSWindow) -> Void) async -> Bool {
        await withCheckedContinuation { continuation in
            ManagerExitSheet.present(request, on: parent) { continuation.resume(returning: $0) }
            guard let sheet = parent.attachedSheet else { preconditionFailure("Expected a window-attached sheet") }
            precondition(parent.isOpaque)
            sheet.contentView?.layoutSubtreeIfNeeded()
            perform(sheet)
        }
    }

    static func renderPreview(normal: ManagerExitConfirmation.Request, force: ManagerExitConfirmation.Request, at url: URL) {
        let preview = HStack(alignment: .top, spacing: 0) {
            previewColumn("浅色", scheme: .light, normal: normal, force: force)
            previewColumn("深色", scheme: .dark, normal: normal, force: force)
        }
        let renderer = ImageRenderer(content: preview)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            preconditionFailure("Exit sheet failed to render")
        }
        try! png.write(to: url)
        print("Rendered \(url.path)")
    }

    static func previewColumn(_ label: String, scheme: ColorScheme, normal: ManagerExitConfirmation.Request, force: ManagerExitConfirmation.Request) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            ManagerExitConfirmation(request: normal, onResponse: { _ in })
            ManagerExitConfirmation(request: force, onResponse: { _ in })
        }
        .padding(24)
        .background(MetallicTheme.chromeBackground(for: scheme))
        .environment(\.colorScheme, scheme)
    }
}
