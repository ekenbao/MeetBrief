import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum TranscriptDisplayTab: String, CaseIterable, Identifiable {
    case original = "原文"
    case translation = "中文译文"
    case bilingual = "双语"
    var id: String { rawValue }
}

struct MeetingRecorderView: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var recorder: MeetingRecorder
    @ObservedObject var vocabStore: VocabStore
    @ObservedObject var memoryStore: MemoryStore
    @ObservedObject var followUpStore: FollowUpStore
    @ObservedObject var speech: SpeechHelper
    @ObservedObject private var hudController = AppRuntime.shared.hudController
    @StateObject private var viewUI = MeetingRecorderUIState()

    private var linkedProject: ProjectMemory? {
        guard let pid = recorder.selectedProjectID else { return nil }
        return memoryStore.projects.first(where: { $0.id == pid })
    }

    var body: some View {
        let p = tm.p
        HSplitView {
            // Left: Streamlined Meeting Cockpit (Audio -> Unified Transcript/Translation -> Auto Replies -> Archive)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Live Audio Spectrum + Single Clean Primary Control Bar
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(tm.theme == .instrument ? "01 // AUDIO" : "实时音频")
                                .font(p.metaFont(10))
                                .tracking(0.8)
                                .foregroundStyle(p.textMuted)

                            if let proj = linkedProject {
                                HStack(spacing: 4) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 8.5))
                                    Text(proj.glossary.isEmpty ? proj.name : "\(proj.name)·\(proj.glossary.count)术语")
                                        .font(.system(size: 10, weight: .medium))
                                        .lineLimit(1)
                                    Button {
                                        recorder.selectedProjectID = nil
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .foregroundStyle(p.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(p.accent.opacity(0.12), in: Capsule())
                            }

                            if !recorder.demoSourceTitle.isEmpty {
                                Text(recorder.demoSourceTitle)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(p.bgInput, in: Capsule())
                            }

                            if let note = recorder.statusNote {
                                Text(note)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(p.accent)
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(p.accent.opacity(0.14), in: Capsule())
                            }

                            Spacer()

                            if recorder.isRecording {
                                HStack(spacing: 5) {
                                    RecordingPulseDot()
                                    Text(recorder.formattedDuration)
                                        .font(p.metaFont(11.5))
                                        .foregroundStyle(p.rose)
                                }
                            } else if recorder.isImportingAudio || recorder.isRetranscribing || recorder.isCompressingAudio {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text(recorder.isRetranscribing ? "高精度重写中" : (recorder.isImportingAudio ? "导入转写中" : "压缩中"))
                                        .font(p.metaFont(10))
                                        .foregroundStyle(p.accent)
                                }
                            } else {
                                Text("STANDBY")
                                    .font(p.metaFont(10))
                                    .foregroundStyle(p.textMuted)
                            }
                        }

                        LiveWaveformView(meter: recorder.meter, isRecording: recorder.isRecording)

                        // Single Primary Control Row (Progressive Disclosure: recording shows Bookmark+HUD; idle tucks secondary actions into "更多")
                        HStack(spacing: 8) {
                            HStack(spacing: 2) {
                                ForEach(RecordingSource.allCases) { src in
                                    let active = recorder.source == src
                                    Button {
                                        guard !recorder.isRecording else { return }
                                        withAnimation(DS.springSnappy) { recorder.source = src }
                                    } label: {
                                        Text(src.rawValue)
                                            .font(.system(size: 10.5, weight: active ? .semibold : .medium, design: tm.theme == .instrument ? .monospaced : .default))
                                            .foregroundStyle(active ? p.accent : p.textSecondary)
                                            .padding(.horizontal, 8)
                                            .frame(height: 22)
                                            .background(active ? p.bgElevated : Color.clear, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(recorder.isRecording)
                                    .help(src == .both ? "同时录制 Teams 对方声音与你自己的麦克风（推荐）" : (src == .systemAudio ? "仅录制电脑里 Teams / Zoom 对方声音" : "仅录制你自己的麦克风声音"))
                                }
                            }
                            .padding(2)
                            .frame(height: 26)
                            .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))

                            Picker("", selection: $recorder.language) {
                                ForEach(RecognitionLanguage.allCases) { lang in
                                    Text(lang.rawValue).tag(lang)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .disabled(recorder.isRecording)
                            .frame(width: 92)

                            Spacer()

                            if recorder.isRecording {
                                Button {
                                    recorder.addBookmark()
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "bookmark.fill")
                                            .font(.system(size: 10))
                                        Text(recorder.bookmarks.isEmpty ? "标重点" : "重点 \(recorder.bookmarks.count)")
                                    }
                                }
                                .buttonStyle(IconChipButtonStyle(active: !recorder.bookmarks.isEmpty))
                                .help("标记重点书签 (⌥⇧M)")

                                Button {
                                    hudController.toggle()
                                } label: {
                                    Image(systemName: "rectangle.on.rectangle.angled")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(IconChipButtonStyle(active: hudController.isVisible))
                                .help("显示 / 隐藏置顶悬浮提词条 (⌥⇧H)")
                            } else {
                                Menu {
                                    Button {
                                        vm.meetingResult = nil
                                        viewUI.isEditingTranscript = false
                                        recorder.runSimulationDemo(vocabItems: vocabStore.items, settings: vm.settings, meetingContext: vm.meetingContext)
                                    } label: {
                                        Label("模拟测试（粤英 / 英文播客）", systemImage: "play.circle")
                                    }

                                    Button {
                                        pickAndImportAudioFile()
                                    } label: {
                                        Label("导入本地音频补转写...", systemImage: "waveform.badge.plus")
                                    }
                                    .disabled(recorder.isImportingAudio)

                                    Divider()

                                    Menu {
                                        Button {
                                            recorder.selectedProjectID = nil
                                        } label: {
                                            Text(recorder.selectedProjectID == nil ? "✓ 自动识别" : "自动识别")
                                        }
                                        if !memoryStore.projects.isEmpty { Divider() }
                                        ForEach(memoryStore.projects) { proj in
                                            let selected = recorder.selectedProjectID == proj.id
                                            let title = proj.glossary.isEmpty ? proj.name : "\(proj.name)（\(proj.glossary.count)术语）"
                                            Button {
                                                recorder.selectedProjectID = proj.id
                                                viewUI.archiveProjectSelection = proj.name
                                            } label: {
                                                Text(selected ? "✓ \(title)" : title)
                                            }
                                        }
                                    } label: {
                                        Label("关联项目（注入术语）", systemImage: "folder.badge.gearshape")
                                    }

                                    Button {
                                        hudController.toggle()
                                    } label: {
                                        Label(hudController.isVisible ? "隐藏悬浮提词条 (⌥⇧H)" : "打开悬浮提词条 (⌥⇧H)", systemImage: "rectangle.on.rectangle.angled")
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "ellipsis.circle")
                                        Text("更多")
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 8.5, weight: .semibold))
                                    }
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(p.textSecondary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.65))
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                            }

                            Button {
                                viewUI.isEditingTranscript = false
                                recorder.toggleRecording(vocabItems: vocabStore.items, settings: vm.settings, meetingContext: vm.meetingContext)
                            } label: {
                                Label(
                                    recorder.isRecording ? "停止" : "开始录音",
                                    systemImage: recorder.isRecording ? "stop.fill" : "record.circle"
                                )
                            }
                            .buttonStyle(TactileButtonStyle(prominent: true, tint: recorder.isRecording ? p.rose : p.accent))
                        }

                        if !recorder.bookmarks.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(recorder.bookmarks) { bm in
                                        HStack(spacing: 4) {
                                            Image(systemName: "bookmark.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(p.amber)
                                            Text("[\(bm.formattedTime)]")
                                                .font(p.metaFont(10))
                                                .foregroundStyle(p.textPrimary)
                                            if !bm.snippet.isEmpty {
                                                Text(bm.snippet)
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(p.textSecondary)
                                                    .lineLimit(1)
                                                    .frame(maxWidth: 160, alignment: .leading)
                                            }
                                            Button {
                                                recorder.removeBookmark(id: bm.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 8.5, weight: .semibold))
                                                    .foregroundStyle(p.textMuted)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(p.bgInput, in: Capsule())
                                        .overlay(Capsule().strokeBorder(p.amber.opacity(0.45), lineWidth: 0.6))
                                    }
                                }
                            }
                        }
                    }

                    if let err = recorder.errorMessage {
                        DeepCard(padding: 10) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(p.amber)
                                Text(err).font(.caption).foregroundStyle(p.textPrimary)
                                Spacer()
                                if err.contains("权限") || err.contains("未授权") {
                                    Button("权限设置") {
                                        let target = recorder.source == .microphone
                                            ? "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
                                            : "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                                        if let url = URL(string: target) { NSWorkspace.shared.open(url) }
                                    }
                                    .buttonStyle(IconChipButtonStyle(active: true))
                                } else {
                                    Button {
                                        recorder.errorMessage = nil
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .buttonStyle(IconChipButtonStyle())
                                }
                            }
                        }
                    }

                    // 2. Unified Transcript & Translation Card (Segmented Tabs: 原文 | 中文译文 | 双语)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            HStack(spacing: 2) {
                                ForEach(TranscriptDisplayTab.allCases) { tab in
                                    let active = viewUI.transcriptTab == tab
                                    Button {
                                        withAnimation(DS.springSnappy) {
                                            viewUI.transcriptTab = tab
                                            if tab == .translation { viewUI.isEditingTranscript = false }
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(tab.rawValue)
                                            if tab == .translation && recorder.isTranslatingFull {
                                                ProgressView().controlSize(.mini).scaleEffect(0.75)
                                            }
                                        }
                                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? p.accent : p.textSecondary)
                                        .padding(.horizontal, 9)
                                        .frame(height: 22)
                                        .background(active ? p.bgElevated : Color.clear, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(2)
                            .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: p.smallRadius + 1, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))

                            highAccuracyStatusBadge(p: p)

                            Spacer()

                            if viewUI.isEditingTranscript {
                                Button("完成") {
                                    viewUI.isEditingTranscript = false
                                }
                                .buttonStyle(IconChipButtonStyle(active: true))
                            }

                            Menu {
                                if !recorder.transcriptText.isEmpty {
                                    Button {
                                        viewUI.transcriptTab = .original
                                        viewUI.isEditingTranscript.toggle()
                                    } label: {
                                        Label(viewUI.isEditingTranscript ? "完成编辑" : "编辑原文", systemImage: "pencil")
                                    }
                                }

                                Button {
                                    recorder.retranslateFullTranscript(settings: vm.settings)
                                } label: {
                                    Label("重新翻译全文", systemImage: "arrow.triangle.2.circlepath")
                                }
                                .disabled(recorder.isTranslatingFull || recorder.fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                if !recorder.fullTranslationText.isEmpty || !recorder.liveTranslationText.isEmpty {
                                    Button {
                                        let combined = [recorder.fullTranslationText, recorder.liveTranslationText]
                                            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                                            .joined(separator: "\n")
                                        vm.copyToClipboard(combined, label: "已复制译文")
                                    } label: {
                                        Label("复制中文译文", systemImage: "doc.on.doc")
                                    }
                                }

                                Divider()

                                Toggle("实时捕捉英文词句", isOn: $recorder.liveTranslateEnabled)
                                Toggle("自动生成中文译文", isOn: $recorder.liveFullTranslateEnabled)

                                Divider()

                                Button(role: .destructive) {
                                    withAnimation(DS.springSnappy) {
                                        recorder.clearTranscript()
                                        viewUI.isEditingTranscript = false
                                    }
                                } label: {
                                    Label("清空当前内容", systemImage: "trash")
                                }
                                .disabled(recorder.isRecording)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(p.textSecondary)
                                    .frame(width: 26, height: 24)
                                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }

                        let displayTranslation: String = {
                            let committed = recorder.fullTranslationText.trimmingCharacters(in: .whitespacesAndNewlines)
                            let live = recorder.liveTranslationText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if committed.isEmpty { return live }
                            if live.isEmpty { return committed }
                            return committed + "\n" + live
                        }()

                        if viewUI.transcriptTab == .original || viewUI.transcriptTab == .bilingual {
                            let boxHeight: CGFloat = viewUI.transcriptTab == .bilingual ? 128 : 210
                            if !recorder.transcriptText.isEmpty && !viewUI.isEditingTranscript {
                                HoverableTranscriptView(
                                    text: recorder.transcriptText,
                                    highlightedTerms: recorder.liveHits.map { $0.english },
                                    selectedTerm: recorder.hoveredEnglishTerm,
                                    accentColor: NSColor(p.accent),
                                    remoteColor: NSColor(p.emerald),
                                    textColor: NSColor(p.textPrimary),
                                    onSelectTerm: { term in
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            recorder.selectEnglishTerm(term)
                                        }
                                    }
                                )
                                .frame(height: boxHeight)
                                .padding(8)
                                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.75))
                            } else {
                                DeepEditorBox(text: $recorder.transcriptText, placeholder: "点击「开始录音」实时转写（或直接拖入音频文件 / 粘贴字幕）...", fontSize: 13)
                                    .frame(height: boxHeight)
                            }
                        }

                        if viewUI.transcriptTab == .translation || viewUI.transcriptTab == .bilingual {
                            let transHeight: CGFloat = viewUI.transcriptTab == .bilingual ? 114 : 210
                            if !displayTranslation.isEmpty {
                                HoverableTranscriptView(
                                    text: displayTranslation,
                                    highlightedTerms: [],
                                    selectedTerm: nil,
                                    accentColor: NSColor(p.accent),
                                    remoteColor: NSColor(p.emerald),
                                    textColor: NSColor(p.textPrimary),
                                    onSelectTerm: { _ in }
                                )
                                .frame(height: transHeight)
                                .padding(8)
                                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.75))
                            } else {
                                VStack(alignment: .leading) {
                                    Text("随会议转写实时生成完整中文译文，录音结束后自动高精度重写并刷新。")
                                        .font(.system(size: 12))
                                        .foregroundStyle(p.textMuted)
                                    Spacer()
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: transHeight)
                                .padding(10)
                                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.75))
                            }
                        }

                        if !recorder.liveRemoteText.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                TagPill(text: "对方", color: p.emerald)
                                Text(recorder.liveRemoteText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(2)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(p.emerald.opacity(0.08), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                        }

                        if !recorder.liveLocalText.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                TagPill(text: "我", color: p.accent)
                                Text(recorder.liveLocalText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(2)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(p.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                        }

                        if !recorder.liveSegmentText.isEmpty && recorder.liveRemoteText.isEmpty && recorder.liveLocalText.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(recorder.liveSegmentText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(2)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(p.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                        }
                    }

                    // 3. Auto-Updating Quick Replies
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(tm.theme == .instrument ? "03 // AUTO REPLY" : "可能用到的回复")
                                .font(tm.theme == .instrument ? p.metaFont(10.5) : .system(size: 12, weight: .semibold))
                                .foregroundStyle(p.textSecondary)

                            if recorder.isRefreshingAutoReplies || vm.isGeneratingMeeting {
                                ProgressView().controlSize(.mini)
                            } else if !recorder.autoReplies.isEmpty && vm.meetingResult == nil {
                                TagPill(text: "已随对话更新", color: p.emerald)
                            }

                            Spacer()

                            if vm.meetingResult != nil {
                                Button("恢复自动") {
                                    withAnimation(DS.springSnappy) { vm.meetingResult = nil }
                                }
                                .buttonStyle(IconChipButtonStyle())
                            }

                            Toggle("自动", isOn: $recorder.autoReplyEnabled)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .font(.system(size: 11))
                                .foregroundStyle(p.textSecondary)
                        }

                        let activeReplies: [MeetingReplyOption] = (vm.meetingResult?.replies.isEmpty == false)
                            ? (vm.meetingResult?.replies ?? [])
                            : recorder.autoReplies

                        if !activeReplies.isEmpty {
                            VStack(spacing: 7) {
                                ForEach(activeReplies) { reply in
                                    HStack(alignment: .top, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(reply.english)
                                                .font(p.termFont(13.5, weight: .medium))
                                                .foregroundStyle(p.textPrimary)
                                                .textSelection(.enabled)
                                            Text(reply.chinese)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(p.textSecondary)
                                        }
                                        Spacer()
                                        HStack(spacing: 4) {
                                            SpeakButton(
                                                text: reply.english,
                                                engine: vm.settings.ttsEngine,
                                                voice: vm.settings.ttsVoice,
                                                rate: vm.settings.ttsRate,
                                                speech: speech
                                            )
                                            Button { vm.copyToClipboard(reply.english) } label: {
                                                Image(systemName: "doc.on.doc")
                                            }
                                            .buttonStyle(IconChipButtonStyle())
                                        }
                                    }
                                    .padding(9)
                                    .background(p.bgCard, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.7))
                                }
                            }
                        } else {
                            VStack(spacing: 6) {
                                ForEach(BuiltinQuickPhrases.all.prefix(3)) { phrase in
                                    HStack(alignment: .top, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(phrase.english)
                                                .font(p.termFont(12.5, weight: .medium))
                                                .foregroundStyle(p.textPrimary)
                                                .textSelection(.enabled)
                                            Text(phrase.intent)
                                                .font(.system(size: 11))
                                                .foregroundStyle(p.textSecondary)
                                        }
                                        Spacer()
                                        HStack(spacing: 4) {
                                            SpeakButton(
                                                text: phrase.english,
                                                engine: vm.settings.ttsEngine,
                                                voice: vm.settings.ttsVoice,
                                                rate: vm.settings.ttsRate,
                                                speech: speech
                                            )
                                            Button { vm.copyToClipboard(phrase.english) } label: {
                                                Image(systemName: "doc.on.doc")
                                            }
                                            .buttonStyle(IconChipButtonStyle())
                                        }
                                    }
                                    .padding(8)
                                    .background(p.bgCard, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.6))
                                }
                            }
                        }

                        HStack(spacing: 6) {
                            TextField("想说别的？打中文回车（不打字会自动刷新）", text: $vm.meetingIntent)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border.opacity(0.8), lineWidth: 0.65))
                                .onSubmit {
                                    vm.generateMeetingReplies(liveTranscript: recorder.fullTranscript)
                                }

                            Button("生成") {
                                vm.generateMeetingReplies(liveTranscript: recorder.fullTranscript)
                            }
                            .buttonStyle(IconChipButtonStyle(active: true))
                            .disabled(vm.isGeneratingMeeting || vm.meetingIntent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if let err = vm.meetingError {
                            Text(err).font(.caption).foregroundStyle(p.amber)
                        }
                    }

                    EtchedDivider()

                    // 4. Unified End-of-Meeting Archive & Export Bar
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("归档")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(p.textSecondary)

                            Picker("", selection: $viewUI.archiveProjectSelection) {
                                Text("自动归类").tag("__AUTO__")
                                ForEach(memoryStore.projects) { proj in
                                    Text(proj.name).tag(proj.name)
                                }
                                Divider()
                                Text("+ 新建项目...").tag("__NEW__")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(maxWidth: 160)

                            Spacer()

                            let targetName: String? = {
                                if viewUI.archiveProjectSelection == "__AUTO__" { return nil }
                                if viewUI.archiveProjectSelection == "__NEW__" {
                                    let n = viewUI.newArchiveProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
                                    return n.isEmpty ? nil : n
                                }
                                return viewUI.archiveProjectSelection
                            }()
                            let needsNewName = viewUI.archiveProjectSelection == "__NEW__" && viewUI.newArchiveProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                            Menu {
                                if let summary = vm.meetingSummary {
                                    Button {
                                        let md = MeetingMarkdownExporter.format(
                                            summary: summary,
                                            projectName: linkedProject?.name,
                                            bookmarks: recorder.bookmarks,
                                            transcript: recorder.fullTranscript
                                        )
                                        vm.copyToClipboard(md, label: "已复制 Markdown 纪要")
                                    } label: {
                                        Label("复制 Markdown 纪要", systemImage: "doc.on.doc")
                                    }

                                    Button {
                                        let md = MeetingMarkdownExporter.format(
                                            summary: summary,
                                            projectName: linkedProject?.name,
                                            bookmarks: recorder.bookmarks,
                                            transcript: recorder.fullTranscript
                                        )
                                        if MeetingMarkdownExporter.saveMarkdownFile(content: md, suggestedName: summary.headline) {
                                            vm.showToast("已导出 Markdown 纪要")
                                        }
                                    } label: {
                                        Label("导出 .md 文件...", systemImage: "square.and.arrow.up")
                                    }

                                    Divider()
                                }

                                Button {
                                    if recorder.exportOriginalAudio() {
                                        vm.showToast("原音频已存储")
                                    }
                                } label: {
                                    Label("存储原音频...", systemImage: "waveform.and.arrow.down")
                                }
                                .disabled(recorder.isRecording || recorder.lastRecordingURL == nil)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "square.and.arrow.up")
                                    Text("导出")
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8.5, weight: .semibold))
                                }
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(p.textSecondary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border, lineWidth: 0.65))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .disabled(vm.meetingSummary == nil && (recorder.isRecording || recorder.lastRecordingURL == nil))

                            Button {
                                vm.summarizeMeeting(
                                    transcript: recorder.fullTranscript,
                                    recordingURL: recorder.lastRecordingURL,
                                    targetProjectName: targetName,
                                    memoryStore: memoryStore,
                                    followUpStore: followUpStore
                                )
                                if viewUI.archiveProjectSelection == "__NEW__", let created = targetName {
                                    viewUI.archiveProjectSelection = created
                                    viewUI.newArchiveProjectName = ""
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if vm.isSummarizingMeeting {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "tray.and.arrow.down")
                                    }
                                    Text(vm.isSummarizingMeeting ? "归档中" : "存入项目记忆")
                                }
                            }
                            .buttonStyle(TactileButtonStyle(prominent: true))
                            .disabled(vm.isSummarizingMeeting || needsNewName || recorder.fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if viewUI.archiveProjectSelection == "__NEW__" {
                            TextField("输入新项目名称（例如：UMP 首页改版）", text: $viewUI.newArchiveProjectName)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.accent.opacity(0.6), lineWidth: 0.75))
                        }

                        if let archivedPID = vm.lastArchivedProjectID,
                           let archivedEID = vm.lastArchivedEntryID,
                           let currentProj = memoryStore.projects.first(where: { $0.id == archivedPID }),
                           currentProj.entries.contains(where: { $0.id == archivedEID }) {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.emerald)
                                Text("已归档至「\(currentProj.name)」")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Menu {
                                    ForEach(memoryStore.projects.filter { $0.id != currentProj.id }) { target in
                                        Button("改归「\(target.name)」") {
                                            withAnimation(DS.springSnappy) {
                                                memoryStore.moveEntry(entryID: archivedEID, from: currentProj.id, to: target.id)
                                                vm.lastArchivedProjectID = target.id
                                                vm.selectedMemoryProjectID = target.id
                                            }
                                            vm.showToast("已移至「\(target.name)」")
                                        }
                                    }
                                    if memoryStore.projects.count > 1 { Divider() }
                                    Button("+ 新建项目并移入...") {
                                        viewUI.moveNewProjectName = ""
                                        viewUI.showMoveNewProjectSheet = true
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("改项目")
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 8.5, weight: .semibold))
                                    }
                                    .font(.system(size: 11, weight: .medium, design: tm.theme == .instrument ? .monospaced : .default))
                                    .foregroundStyle(p.accent)
                                    .padding(.horizontal, 8)
                                    .frame(height: 26)
                                    .background(p.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.accent.opacity(0.35), lineWidth: 0.65))
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()

                                Button("查看") {
                                    vm.selectedMemoryProjectID = currentProj.id
                                    withAnimation(DS.springTab) { vm.selectedTab = .memory }
                                }
                                .buttonStyle(IconChipButtonStyle())
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(p.emerald.opacity(0.08), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.emerald.opacity(0.28), lineWidth: 0.65))
                        }

                        if let err = vm.meetingSummaryError {
                            Text(err).font(.caption).foregroundStyle(p.amber)
                        }
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 380, idealWidth: 445)

            // Right: Focused Real-Time English Catcher
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(tm.theme == .instrument ? "LIVE ENGLISH // \(recorder.liveHits.count)" : "实时英文捕捉 (\(recorder.liveHits.count))")
                        .font(tm.theme == .instrument ? p.metaFont(10.5) : .system(size: 12, weight: .semibold))
                        .foregroundStyle(p.textSecondary)

                    if recorder.liveTranslatingCount > 0 {
                        ProgressView().controlSize(.mini)
                    }

                    if !recorder.pendingHits.isEmpty {
                        Button {
                            withAnimation(DS.springSnappy) {
                                recorder.selectEnglishTerm(nil)
                            }
                        } label: {
                            Text("+\(recorder.pendingHits.count) 条新词 · 刷新")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .buttonStyle(IconChipButtonStyle(active: true))
                    } else if recorder.hoveredEnglishTerm != nil {
                        Button("取消锁定") {
                            withAnimation(DS.springSnappy) {
                                recorder.selectEnglishTerm(nil)
                            }
                        }
                        .buttonStyle(IconChipButtonStyle())
                    }

                    Spacer()

                    if vm.meetingSummary != nil {
                        Button("查看纪要") {
                            withAnimation(DS.springTab) { vm.selectedTab = .memory }
                        }
                        .buttonStyle(IconChipButtonStyle(active: true))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(p.bgSidebar.opacity(0.35))

                EtchedDivider()

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if recorder.liveHits.isEmpty {
                                EmptyStateCard(
                                    icon: "waveform.and.magnifyingglass",
                                    title: "实时捕捉英文词句",
                                    subtitle: "开会时自动识别并翻译对方提到的英文，词库命中 0 Token 秒显"
                                )
                            } else {
                                ForEach(recorder.liveHits) { hit in
                                    let isHovered = recorder.hoveredEnglishTerm?.lowercased() == hit.english.lowercased()
                                    DeepCard(padding: 11) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 6) {
                                                Text(hit.english)
                                                    .font(p.termFont(14, weight: .semibold))
                                                    .foregroundStyle(isHovered ? p.accent : p.textPrimary)
                                                    .textSelection(.enabled)
                                                if !hit.phonetic.isEmpty {
                                                    Text(hit.phonetic)
                                                        .font(p.metaFont(10.5))
                                                        .foregroundStyle(p.textMuted)
                                                }
                                                Spacer()
                                                if !hit.speaker.isEmpty {
                                                    TagPill(
                                                        text: hit.speaker,
                                                        color: hit.speaker == SpeakerRole.local.rawValue ? p.accent : p.emerald
                                                    )
                                                }
                                                TagPill(
                                                    text: hit.fromLocalVocab ? "词库" : "AI",
                                                    color: hit.fromLocalVocab ? p.emerald : p.accent
                                                )
                                                Text(hit.timeLabel)
                                                    .font(p.metaFont(10))
                                                    .foregroundStyle(p.textMuted)
                                            }

                                            Text(hit.chinese)
                                                .font(.system(size: 13))
                                                .foregroundStyle(p.textPrimary.opacity(0.88))
                                                .textSelection(.enabled)

                                            if !hit.sourceSentence.isEmpty {
                                                Text(highlightedSentence(hit.sourceSentence, term: hit.english, accent: p.accent, base: p.textSecondary))
                                                    .font(.system(size: 11.5))
                                                    .lineSpacing(2.5)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 5)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                                    .textSelection(.enabled)
                                            }

                                            HStack {
                                                if !hit.note.isEmpty {
                                                    Text(hit.note)
                                                        .font(.system(size: 10.5))
                                                        .foregroundStyle(p.textMuted)
                                                }
                                                Spacer()
                                                SpeakButton(
                                                    text: hit.english,
                                                    engine: vm.settings.ttsEngine,
                                                    voice: vm.settings.ttsVoice,
                                                    rate: vm.settings.ttsRate,
                                                    speech: speech
                                                )
                                                let saved = vocabStore.contains(term: hit.english)
                                                Button {
                                                    let item = VocabItem(
                                                        term: hit.english,
                                                        phonetic: hit.phonetic,
                                                        plainMeaning: hit.chinese,
                                                        example: hit.sourceSentence,
                                                        sourceTag: "会议捕捉",
                                                        lookupCount: 1,
                                                        isFrequent: true
                                                    )
                                                    vocabStore.add(item)
                                                    vm.showToast("已收录词库")
                                                } label: {
                                                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                                                }
                                                .buttonStyle(IconChipButtonStyle(active: saved))
                                            }
                                        }
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                                            .strokeBorder(isHovered ? p.accent : Color.clear, lineWidth: isHovered ? 1.8 : 0)
                                    )
                                    .background(
                                        RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                                            .fill(isHovered ? p.accent.opacity(0.10) : Color.clear)
                                    )
                                    .shadow(color: isHovered ? p.accent.opacity(0.28) : .clear, radius: isHovered ? 10 : 0)
                                    .scaleEffect(isHovered ? 1.012 : 1.0)
                                    .animation(.easeOut(duration: 0.16), value: isHovered)
                                    .id(hit.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            recorder.selectEnglishTerm(hit.english)
                                        }
                                    }
                                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -5)), removal: .opacity))
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: recorder.hoveredEnglishTerm) { _, term in
                        guard let term = term?.lowercased(),
                              let match = recorder.liveHits.first(where: { $0.english.lowercased() == term }) else { return }
                        withAnimation(DS.springSnappy) {
                            proxy.scrollTo(match.id, anchor: .center)
                        }
                    }
                }
            }
            .frame(minWidth: 320)
        }
        .sheet(isPresented: $viewUI.showMoveNewProjectSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("新建项目并移入").font(p.displayFont(16, weight: .semibold))
                TextField("新项目名称", text: $viewUI.moveNewProjectName).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") { viewUI.showMoveNewProjectSheet = false }.buttonStyle(IconChipButtonStyle())
                    Button("移入") {
                        if let fromPID = vm.lastArchivedProjectID, let entryID = vm.lastArchivedEntryID {
                            let newP = memoryStore.createProject(name: viewUI.moveNewProjectName)
                            memoryStore.moveEntry(entryID: entryID, from: fromPID, to: newP.id)
                            vm.lastArchivedProjectID = newP.id
                            vm.selectedMemoryProjectID = newP.id
                            vm.showToast("已移至「\(newP.name)」")
                        }
                        viewUI.showMoveNewProjectSheet = false
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                    .disabled(viewUI.moveNewProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
            .background(p.bgCanvas)
            .environmentObject(tm)
            .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard !recorder.isRecording, let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let allowed = ["m4a", "wav", "mp3", "caf", "aac"]
                guard allowed.contains(url.pathExtension.lowercased()) else { return }
                Task { @MainActor in
                    recorder.importLocalAudioFile(url: url, vocabItems: vocabStore.items, settings: vm.settings)
                }
            }
            return true
        }
    }

    @ViewBuilder
    private func highAccuracyStatusBadge(p: ThemePalette) -> some View {
        switch recorder.highAccuracyState {
        case .running(let engine):
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
                Text("高精度重写中 · \(engine)")
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(p.accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(p.accent.opacity(0.12), in: Capsule())

        case .completed(let engine, let time):
            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 9.5))
                Text("已高精度重写 · \(engine)")
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(p.emerald)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(p.emerald.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(p.emerald.opacity(0.32), lineWidth: 0.6))
            .help("已完成高精度重写（\(engine) · \(time)）")

        case .failed(let reason):
            Button {
                recorder.retranscribeLastRecordingHighAccuracy(settings: vm.settings, silentOnFailure: false)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 9.5))
                    Text("重写失败 · 点此重试")
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(p.amber)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(p.amber.opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder(p.amber.opacity(0.35), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .help("上次高精度重写失败：\(reason)（点击重试）")

        case .idle:
            if !recorder.isRecording && !recorder.transcriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 4) {
                    Circle()
                        .fill(p.textMuted.opacity(0.65))
                        .frame(width: 5, height: 5)
                    Text("实时初稿")
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(p.bgInput, in: Capsule())
                .overlay(Capsule().strokeBorder(p.border, lineWidth: 0.6))
                .help("当前为实时语音识别初稿，尚未经过高精度重写")
            }
        }
    }

    private func pickAndImportAudioFile() {
        let panel = NSOpenPanel()
        panel.title = "选择要补转写的会议录音"
        panel.allowedContentTypes = [.audio, .mpeg4Audio, .wav, .mp3]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            recorder.importLocalAudioFile(url: url, vocabItems: vocabStore.items, settings: vm.settings)
        }
    }

    private func highlightedSentence(_ sentence: String, term: String, accent: Color, base: Color) -> AttributedString {
        var attr = AttributedString(sentence)
        attr.foregroundColor = base
        if let range = attr.range(of: term, options: .caseInsensitive) {
            attr[range].foregroundColor = accent
            attr[range].font = .system(size: 11.5, weight: .semibold)
        }
        return attr
    }
}

@MainActor
final class MeetingRecorderUIState: ObservableObject {
    @Published var transcriptTab: TranscriptDisplayTab = .original
    @Published var isEditingTranscript: Bool = false
    @Published var archiveProjectSelection: String = "__AUTO__"
    @Published var newArchiveProjectName: String = ""
    @Published var showMoveNewProjectSheet: Bool = false
    @Published var moveNewProjectName: String = ""
}

// MARK: - Click-to-Highlight Transcript NSTextView

struct HoverableTranscriptView: NSViewRepresentable {
    let text: String
    let highlightedTerms: [String]
    let selectedTerm: String?
    let accentColor: NSColor
    let remoteColor: NSColor
    let textColor: NSColor
    let onSelectTerm: (String?) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let textView = ClickableTermTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 2, height: 2)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.onSelectTerm = onSelectTerm

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ClickableTermTextView else { return }
        textView.onSelectTerm = onSelectTerm

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4.5
        let baseFont = NSFont.systemFont(ofSize: 13)
        let boldFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let tagFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)

        let attr = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: baseFont,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]
        )

        let nsText = text as NSString
        // 为 [对方] 与 [我] 角色前缀着不同颜色
        let roleTags: [(String, NSColor)] = [("[对方]", remoteColor), ("[我]", accentColor)]
        for (tag, color) in roleTags {
            var range = NSRange(location: 0, length: nsText.length)
            while range.location < nsText.length {
                let found = nsText.range(of: tag, options: [], range: range)
                if found.location == NSNotFound { break }
                attr.addAttributes([
                    .foregroundColor: color,
                    .font: tagFont,
                    .backgroundColor: color.withAlphaComponent(0.14)
                ], range: found)
                let next = found.location + found.length
                range = NSRange(location: next, length: nsText.length - next)
            }
        }

        var termRanges: [(NSRange, String)] = []
        let uniqueTerms = Array(Set(highlightedTerms)).sorted { $0.count > $1.count }

        for term in uniqueTerms where !term.isEmpty {
            var searchRange = NSRange(location: 0, length: nsText.length)
            while searchRange.location < nsText.length {
                let found = nsText.range(of: term, options: [.caseInsensitive], range: searchRange)
                if found.location == NSNotFound { break }
                let overlaps = termRanges.contains { NSIntersectionRange($0.0, found).length > 0 }
                if !overlaps {
                    termRanges.append((found, term))
                    let isSelected = selectedTerm?.lowercased() == term.lowercased()
                    attr.addAttributes([
                        .foregroundColor: accentColor,
                        .font: boldFont,
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: accentColor.withAlphaComponent(isSelected ? 0.95 : 0.38),
                        .backgroundColor: isSelected ? accentColor.withAlphaComponent(0.24) : NSColor.clear
                    ], range: found)
                }
                let nextLoc = found.location + found.length
                searchRange = NSRange(location: nextLoc, length: nsText.length - nextLoc)
            }
        }

        textView.termRanges = termRanges
        let currentSel = textView.selectedRanges
        textView.textStorage?.setAttributedString(attr)
        textView.selectedRanges = currentSel
    }
}

private final class ClickableTermTextView: NSTextView {
    var termRanges: [(NSRange, String)] = []
    var onSelectTerm: ((String?) -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func term(at event: NSEvent) -> String? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let pt = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPt = NSPoint(x: pt.x - origin.x, y: pt.y - origin.y)
        var fraction: CGFloat = 0
        let charIdx = lm.characterIndex(for: containerPt, in: tc, fractionOfDistanceBetweenInsertionPoints: &fraction)
        guard charIdx < (string as NSString).length else { return nil }
        for (range, term) in termRanges {
            if NSLocationInRange(charIdx, range) {
                return term
            }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if term(at: event) != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let matched = term(at: event) {
            onSelectTerm?(matched)
        } else {
            onSelectTerm?(nil)
            super.mouseDown(with: event)
        }
    }
}
