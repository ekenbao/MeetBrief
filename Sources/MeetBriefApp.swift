import AppKit
import SwiftUI

@MainActor
final class AppRuntime: ObservableObject {
    static let shared = AppRuntime()

    let vm = AppViewModel()
    let tm = ThemeManager(theme: AISettings.load().theme, isDarkMode: AISettings.load().isDarkMode)
    let vocabStore = VocabStore()
    let memoryStore = MemoryStore()
    let followUpStore = FollowUpStore()
    let usageStore = APIUsageStore()
    let speech = SpeechHelper()
    let recorder = MeetingRecorder()
    let hudController = FloatingHUDController()
    let hotkeyManager = GlobalHotkeyManager()
}

@main
struct MeetBriefApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var recorder = AppRuntime.shared.recorder
    @ObservedObject private var hudController = AppRuntime.shared.hudController
    @ObservedObject private var memoryStore = AppRuntime.shared.memoryStore

    var body: some Scene {
        WindowGroup("MeetBrief") {
            ContentView()
        }
        .defaultSize(width: 940, height: 670)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            if recorder.isRecording {
                Text("● 正在录音 · \(recorder.formattedDuration)")
                Divider()
            }

            Button("开始录音 (⌥⇧R)") {
                let rt = AppRuntime.shared
                rt.vm.selectedTab = .meeting
                if !rt.recorder.isRecording {
                    rt.recorder.toggleRecording(
                        vocabItems: rt.vocabStore.items,
                        settings: rt.vm.settings,
                        meetingContext: rt.vm.meetingContext
                    )
                }
            }
            .disabled(recorder.isRecording)

            Button("停止录音 (⌥⇧R)") {
                AppRuntime.shared.recorder.stopRecording()
            }
            .disabled(!recorder.isRecording)

            Button("标记重点书签 (⌥⇧M)") {
                AppRuntime.shared.recorder.addBookmark()
            }
            .disabled(!recorder.isRecording && recorder.fullTranscript.isEmpty)

            Divider()

            Button(hudController.isVisible ? "隐藏悬浮提词条 (⌥⇧H)" : "显示悬浮提词条 (⌥⇧H)") {
                hudController.toggle()
            }

            if let latestProject = memoryStore.projects.first {
                Button("打开最近纪要：\(latestProject.name)") {
                    let rt = AppRuntime.shared
                    rt.vm.selectedMemoryProjectID = latestProject.id
                    rt.vm.selectedTab = .memory
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                        window.makeKeyAndOrderFront(nil)
                    }
                }
            }

            Divider()

            Button("打开 MeetBrief") {
                NSApp.activate(ignoringOtherApps: true)
                if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
                    window.makeKeyAndOrderFront(nil)
                }
            }

            Divider()

            Button("退出") {
                NSApp.terminate(nil)
            }
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: MenuBarIconRenderer.makeIcon(isRecording: recorder.isRecording))
                if recorder.isRecording {
                    Text(recorder.formattedDuration)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }
        AppRuntime.shared.hotkeyManager.registerAll()
        NSApp.activate(ignoringOtherApps: true)
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        AppRuntime.shared.hotkeyManager.unregisterAll()
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let recorder = AppRuntime.shared.recorder
        guard recorder.hasUnsavedSession else {
            return .terminateNow
        }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = recorder.isRecording
            ? "正在录音中，确定要退出 MeetBrief 吗？"
            : "当前会议录音或转写尚未保存，确定要退出吗？"
        alert.informativeText = "退出前可先存储原音频，或取消退出返回界面「存入项目记忆」。"
        alert.addButton(withTitle: "取消")
        if !recorder.isRecording, recorder.lastRecordingURL != nil {
            alert.addButton(withTitle: "存储原音频并退出")
            alert.addButton(withTitle: "直接退出")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                return .terminateCancel
            } else if resp == .alertSecondButtonReturn {
                return recorder.exportOriginalAudio() ? .terminateNow : .terminateCancel
            } else {
                return .terminateNow
            }
        } else {
            alert.addButton(withTitle: "直接退出")
            let resp = alert.runModal()
            if resp == .alertFirstButtonReturn {
                return .terminateCancel
            } else {
                if recorder.isRecording { recorder.stopRecording() }
                return .terminateNow
            }
        }
    }
}

// MARK: - Exact check-frame.svg Menu Bar Icon (18x18pt Retina Template)

enum MenuBarIconRenderer {
    static func makeIcon(isRecording: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            let pad: CGFloat = 1.6
            let drawW = rect.width - pad * 2
            let drawH = rect.height - pad * 2
            let svgW: CGFloat = 100.0
            let svgH: CGFloat = 105.0
            let scale = min(drawW / svgW, drawH / svgH)
            let offX = (rect.width - svgW * scale) / 2.0
            let offY = (rect.height - svgH * scale) / 2.0

            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: offX + x * scale, y: offY + y * scale)
            }

            let T: CGFloat = 15.4
            let H: CGFloat = 77.0
            let yInnerBot: CGFloat = H - T
            let R: CGFloat = 14.8
            let r: CGFloat = 2.8
            let xCheckRightTop: CGFloat = 67.3
            let xCheckRightBot: CGFloat = xCheckRightTop - T

            let frame = NSBezierPath()
            frame.move(to: pt(0, yInnerBot))
            frame.line(to: pt(0, R))
            frame.curve(to: pt(R, 0), controlPoint1: pt(0, R * 0.45), controlPoint2: pt(R * 0.45, 0))
            frame.line(to: pt(100 - R, 0))
            frame.curve(to: pt(100, R), controlPoint1: pt(100 - R * 0.45, 0), controlPoint2: pt(100, R * 0.45))
            frame.line(to: pt(100, H - R))
            frame.curve(to: pt(100 - R, H), controlPoint1: pt(100, H - R * 0.45), controlPoint2: pt(100 - R * 0.45, H))
            frame.line(to: pt(xCheckRightBot, H))
            frame.line(to: pt(xCheckRightTop, yInnerBot))
            frame.line(to: pt(100 - T - r, yInnerBot))
            frame.curve(to: pt(100 - T, yInnerBot - r), controlPoint1: pt(100 - T, yInnerBot), controlPoint2: pt(100 - T, yInnerBot))
            frame.line(to: pt(100 - T, T + r))
            frame.curve(to: pt(100 - T - r, T), controlPoint1: pt(100 - T, T), controlPoint2: pt(100 - T, T))
            frame.line(to: pt(T + r, T))
            frame.curve(to: pt(T, T + r), controlPoint1: pt(T, T), controlPoint2: pt(T, T))
            frame.line(to: pt(T, yInnerBot))
            frame.close()

            let diagSpan = T * sqrt(2.0)
            let xTopLeft = xCheckRightTop - diagSpan
            let xBottomTip: CGFloat = 24.5
            let yBottomTip: CGFloat = yInnerBot + (xCheckRightTop - xBottomTip)
            let xInnerV: CGFloat = xBottomTip
            let yInnerV: CGFloat = yBottomTip - diagSpan
            let shortArm: CGFloat = 10.6
            let xLeftTop = xInnerV - shortArm
            let yLeftTop = yInnerV - shortArm
            let armHalf = T / sqrt(2.0)
            let xLeftBot = xLeftTop - armHalf
            let yLeftBot = yLeftTop + armHalf

            let check = NSBezierPath()
            check.move(to: pt(xCheckRightTop, yInnerBot))
            check.line(to: pt(xBottomTip, yBottomTip))
            check.line(to: pt(xLeftBot, yLeftBot))
            check.line(to: pt(xLeftTop, yLeftTop))
            check.line(to: pt(xInnerV, yInnerV))
            check.line(to: pt(xTopLeft, yInnerBot))
            check.close()

            if isRecording {
                NSColor.labelColor.setFill()
                frame.fill()
                NSColor(srgbRed: 1.0, green: 0.333, blue: 0.149, alpha: 1.0).setFill()
                check.fill()
            } else {
                NSColor.black.setFill()
                frame.fill()
                check.fill()
            }
            return true
        }
        img.isTemplate = !isRecording
        return img
    }
}
