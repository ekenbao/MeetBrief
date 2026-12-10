import AppKit
import SwiftUI

/// 置顶悬浮提词条控制器（开会共享屏幕时不切窗，鼠标移开自动降低不透明度）
@MainActor
final class FloatingHUDController: ObservableObject {
    @Published var isVisible: Bool = false
    @Published var autoDimWhenIdle: Bool = true
    private var isHovering: Bool = false

    private var panel: NSPanel?

    func toggle() {
        if isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        if panel == nil {
            buildPanel()
        }
        panel?.orderFrontRegardless()
        isVisible = true
    }

    func hide() {
        panel?.orderOut(nil)
        isVisible = false
    }

    func toggleAutoDim() {
        autoDimWhenIdle.toggle()
        applyAlpha()
    }

    func setHovering(_ hovering: Bool) {
        isHovering = hovering
        applyAlpha()
    }

    private func applyAlpha() {
        guard let panel = panel else { return }
        let targetAlpha: CGFloat = (isHovering || !autoDimWhenIdle) ? 0.98 : 0.64
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = targetAlpha
        }
    }

    private func buildPanel() {
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 248),
            styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.minSize = NSSize(width: 380, height: 190)
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true

        if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            let x = vf.maxX - 490
            let y = vf.minY + 36
            p.setFrameOrigin(NSPoint(x: x, y: y))
        }

        let rootView = FloatingHUDView(controller: self)
            .environmentObject(AppRuntime.shared.tm)
            .environmentObject(AppRuntime.shared.recorder)
            .environmentObject(AppRuntime.shared.vm)
            .environmentObject(AppRuntime.shared.speech)
            .environmentObject(AppRuntime.shared.vocabStore)

        p.contentView = NSHostingView(rootView: rootView)
        p.alphaValue = 0.96
        self.panel = p
    }
}

private struct FloatingHUDView: View {
    @ObservedObject var controller: FloatingHUDController
    @EnvironmentObject var tm: ThemeManager
    @EnvironmentObject var recorder: MeetingRecorder
    @EnvironmentObject var vm: AppViewModel
    @EnvironmentObject var speech: SpeechHelper
    @EnvironmentObject var vocabStore: VocabStore

    private var p: ThemePalette { tm.p }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            liveLinesBox
            if !recorder.autoReplies.isEmpty {
                autoRepliesBox
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(p.bgCanvas.opacity(0.96))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(p.borderStrong, lineWidth: 0.9)
                )
        )
        .onHover { hovering in
            controller.setHovering(hovering)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(recorder.isRecording ? Color.red : p.textMuted)
                .frame(width: 7, height: 7)

            Text(recorder.isRecording ? "录音中 · \(recorder.formattedDuration)" : "悬浮提词条")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundColor(p.textPrimary)

            if let note = recorder.statusNote {
                Text(note)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(p.accent)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                recorder.toggleRecording(
                    vocabItems: vocabStore.items,
                    settings: vm.settings,
                    meetingContext: vm.meetingContext
                )
            } label: {
                Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(recorder.isRecording ? Color.red : p.accent)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(p.bgElevated))
            }
            .buttonStyle(.plain)
            .help("开始 / 停止录音 (⌥⇧R)")

            Button {
                recorder.addBookmark()
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 9.5))
                    if !recorder.bookmarks.isEmpty {
                        Text("\(recorder.bookmarks.count)")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    }
                }
                .foregroundColor(.orange)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(Capsule().fill(p.bgElevated))
            }
            .buttonStyle(.plain)
            .disabled(!recorder.isRecording && recorder.fullTranscript.isEmpty)
            .help("标记重点书签 (⌥⇧M)")

            Button {
                controller.toggleAutoDim()
            } label: {
                Image(systemName: controller.autoDimWhenIdle ? "eye.slash" : "eye")
                    .font(.system(size: 10))
                    .foregroundColor(p.textSecondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(controller.autoDimWhenIdle ? "移开自动半透明：已开启" : "移开自动半透明：已关闭")

            Button {
                controller.hide()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(p.textSecondary)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help("隐藏浮窗 (⌥⇧H)")
        }
    }

    private var liveLinesBox: some View {
        let lines = recorder.latestTwoDisplayLines
        return VStack(alignment: .leading, spacing: 4) {
            if lines.isEmpty {
                Text("开始录音后，这里会实时显示最新两行译文与回复建议…")
                    .font(.system(size: 12))
                    .foregroundColor(p.textMuted)
            } else {
                ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                    let isLatest = idx == lines.count - 1
                    Text(line)
                        .font(.system(size: isLatest ? 12.5 : 11.5, weight: isLatest ? .medium : .regular))
                        .foregroundColor(isLatest ? p.textPrimary : p.textSecondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(p.bgElevated.opacity(0.9))
        )
    }

    private var autoRepliesBox: some View {
        let topReplies = Array(recorder.autoReplies.prefix(3))
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(topReplies) { opt in
                replyRow(opt)
            }
        }
    }

    private func replyRow(_ opt: MeetingReplyOption) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(opt.tone)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(p.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(p.accent.opacity(0.16)))

            VStack(alignment: .leading, spacing: 1) {
                Text(opt.english)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(p.textPrimary)
                    .lineLimit(2)
                Text(opt.chinese)
                    .font(.system(size: 10.5))
                    .foregroundColor(p.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                vm.copyToClipboard(opt.english, label: "已复制英文回复")
            }

            Button {
                speech.speak(opt.english)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 10))
                    .foregroundColor(p.accent)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("朗读这句回复")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(p.bgCard.opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(p.border, lineWidth: 0.7)
                )
        )
    }
}
