import AppKit
import SwiftUI

struct WindowAccessor: NSViewRepresentable {
    let isFloating: Bool
    let isTranslucent: Bool

    func makeCoordinator() -> WindowCloseGuard {
        WindowCloseGuard()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            updateWindow(for: view, guardDelegate: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            updateWindow(for: nsView, guardDelegate: context.coordinator)
        }
    }

    private func updateWindow(for view: NSView, guardDelegate: WindowCloseGuard) {
        guard let window = view.window else { return }
        window.level = isFloating ? .floating : .normal
        window.collectionBehavior = isFloating ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
        window.isOpaque = !isTranslucent
        window.backgroundColor = isTranslucent ? .clear : .windowBackgroundColor
        if window.delegate !== guardDelegate {
            window.delegate = guardDelegate
        }
    }
}

final class WindowCloseGuard: NSObject, NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let recorder = AppRuntime.shared.recorder
        guard recorder.hasUnsavedSession else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = recorder.isRecording
            ? "当前正在录音中，确定要关闭窗口吗？"
            : "当前会议录音或转写尚未保存，确定要关闭窗口吗？"
        alert.informativeText = recorder.isRecording
            ? "窗口关闭后录音会在后台继续，建议先在界面停止并「存入项目记忆」或「存储原音频」。"
            : "建议先点击「存入项目记忆」或「存储原音频」，避免忘记保存本次会议内容。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "仍要关闭")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
