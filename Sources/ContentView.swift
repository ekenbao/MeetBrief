import AppKit
import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case docReader = "速读"
    case quickTranslate = "翻译"
    case meeting = "会议"
    case memory = "记忆"
    case followUp = "待办"
    case vocab = "词库"

    var id: String { rawValue }

    var englishSub: String {
        switch self {
        case .docReader: return "Briefing"
        case .quickTranslate: return "Translate"
        case .meeting: return "Session"
        case .memory: return "Archive"
        case .followUp: return "Follow-up"
        case .vocab: return "Lexicon"
        }
    }

    var codeIndex: String {
        switch self {
        case .docReader: return "01"
        case .quickTranslate: return "02"
        case .meeting: return "03"
        case .memory: return "04"
        case .followUp: return "05"
        case .vocab: return "06"
        }
    }

    var icon: String {
        switch self {
        case .docReader: return "doc.text"
        case .quickTranslate: return "arrow.left.arrow.right"
        case .meeting: return "waveform"
        case .memory: return "tray.full"
        case .followUp: return "checklist"
        case .vocab: return "book.closed"
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedTab: AppTab = .docReader
    @Published var isFloating: Bool = false
    @Published var settings: AISettings = AISettings.load()
    @Published var showSettings: Bool = false

    @Published var docInput: String = AIService.sampleDocument
    @Published var docResult: DocAnalysisResult?
    @Published var isAnalyzingDoc: Bool = false
    @Published var docError: String?


    @Published var meetingContext: String = ""
    @Published var meetingIntent: String = "主流程已完成，法务声明首屏排版微调中，异常态需多半天"
    @Published var meetingResult: MeetingPrepResult?
    @Published var isGeneratingMeeting: Bool = false
    @Published var meetingError: String?

    @Published var meetingSummary: MeetingSummaryResult?
    @Published var isSummarizingMeeting: Bool = false
    @Published var meetingSummaryError: String?
    @Published var lastArchivedProjectID: UUID?
    @Published var lastArchivedEntryID: UUID?

    @Published var translateInput: String = ""
    @Published var translateDirection: String = "自动"
    @Published var translateResult: QuickTranslateResult?
    @Published var isTranslating: Bool = false
    @Published var translateError: String?
    @Published var lastLookupCount: Int = 0

    @Published var autoMemoryEnabled: Bool = true
    @Published var selectedMemoryProjectID: UUID?

    @Published var vocabSearchText: String = ""
    @Published var vocabFilter: VocabFilter = .all
    @Published var showAddVocabSheet: Bool = false
    @Published var showDrillSheet: Bool = false
    @Published var showFullTranslation: Bool = true
    @Published var copiedToast: String?

    func runQuickTranslate(vocabStore: VocabStore) {
        let trimmed = translateInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isTranslating = true
        translateError = nil
        let currentSettings = settings
        let directionHint: String
        switch translateDirection {
        case "英→中": directionHint = "英译中"
        case "中→英": directionHint = "中译英"
        default: directionHint = "自动互译"
        }

        Task {
            do {
                let res = try await AIService.quickTranslate(trimmed, directionHint: directionHint, settings: currentSettings)
                await MainActor.run {
                    withAnimation(DS.springFluid) { self.translateResult = res }
                    self.isTranslating = false

                    let keyTerm = res.englishTerm.isEmpty ? trimmed : res.englishTerm
                    if keyTerm.count <= 80 && !keyTerm.contains("\n") {
                        let meaning = res.direction.contains("中译英") ? trimmed : res.translatedText
                        let track = vocabStore.recordLookup(
                            term: keyTerm,
                            phonetic: res.phonetic,
                            meaning: meaning,
                            example: res.example
                        )
                        self.lastLookupCount = track.count
                        if track.autoAdded {
                            self.showToast("「\(keyTerm)」查满 \(track.count) 次，已入词库")
                        }
                    } else {
                        self.lastLookupCount = 0
                    }
                }
            } catch {
                await MainActor.run {
                    self.translateError = error.localizedDescription
                    self.isTranslating = false
                }
            }
        }
    }

    func analyzeDocument(memoryStore: MemoryStore, followUpStore: FollowUpStore? = nil) {
        let trimmed = docInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isAnalyzingDoc = true
        docError = nil
        let currentSettings = settings
        let memContext = autoMemoryEnabled ? memoryStore.compactContextPrompt() : ""
        let shouldSaveMemory = autoMemoryEnabled

        Task {
            do {
                let res = try await AIService.analyzeDocument(trimmed, memoryContext: memContext, settings: currentSettings)
                await MainActor.run {
                    withAnimation(DS.springFluid) { self.docResult = res }
                    self.isAnalyzingDoc = false
                    var projectName = "速读文档"
                    if shouldSaveMemory && !res.memoryUpdates.isEmpty {
                        let names = memoryStore.applyExtractedUpdates(res.memoryUpdates, sourceType: "速读")
                        if !names.isEmpty {
                            projectName = names[0]
                            self.selectedMemoryProjectID = memoryStore.projects.first?.id
                            self.showToast("已归档至「\(names.joined(separator: "、"))」")
                        }
                    }
                    if !res.actionItems.isEmpty {
                        followUpStore?.syncFromActionItems(res.actionItems, projectName: projectName, sourceLabel: "速读")
                    }
                }
            } catch {
                await MainActor.run {
                    self.docError = error.localizedDescription
                    self.isAnalyzingDoc = false
                }
            }
        }
    }

    func generateMeetingReplies(liveTranscript: String = "") {
        let trimmed = meetingIntent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isGeneratingMeeting = true
        meetingError = nil
        let currentSettings = settings

        var contextParts: [String] = []
        let savedCtx = meetingContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !savedCtx.isEmpty { contextParts.append(savedCtx) }
        let liveTail = liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !liveTail.isEmpty { contextParts.append(String(liveTail.suffix(600))) }
        let combinedContext = contextParts.joined(separator: "\n")

        Task {
            do {
                let res = try await AIService.generateMeetingReplies(
                    context: combinedContext,
                    userIntent: trimmed,
                    settings: currentSettings
                )
                await MainActor.run {
                    withAnimation(DS.springFluid) { self.meetingResult = res }
                    self.isGeneratingMeeting = false
                }
            } catch {
                await MainActor.run {
                    self.meetingError = error.localizedDescription
                    self.isGeneratingMeeting = false
                }
            }
        }
    }

    func summarizeMeeting(transcript: String, recordingURL: URL?, targetProjectName: String? = nil, memoryStore: MemoryStore, followUpStore: FollowUpStore? = nil) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSummarizingMeeting = true
        meetingSummaryError = nil
        let currentSettings = settings
        let selectedProjCtx = memoryStore.projectContextPrompt(
            projectID: AppRuntime.shared.recorder.selectedProjectID,
            followUpItems: followUpStore?.items ?? []
        )
        let baseMemContext = memoryStore.compactContextPrompt()
        let memContext = selectedProjCtx.isEmpty ? baseMemContext : "\(selectedProjCtx)\n\n\(baseMemContext)"
        let recPath = recordingURL?.path ?? ""
        let sessionBookmarks = AppRuntime.shared.recorder.bookmarks
        let forcedProject = targetProjectName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        Task {
            do {
                let res = try await AIService.summarizeMeetingTranscript(trimmed, memoryContext: memContext, settings: currentSettings)
                await MainActor.run {
                    withAnimation(DS.springFluid) { self.meetingSummary = res }
                    self.isSummarizingMeeting = false

                    let fallbackSummary = res.summaryPoints.isEmpty ? trimmed : res.summaryPoints.joined(separator: "；")
                    var updatesToSave: [MemoryExtractionUpdate] = res.memoryUpdates.isEmpty
                        ? [MemoryExtractionUpdate(
                            projectName: forcedProject.isEmpty ? "会议归档" : forcedProject,
                            topic: res.headline.isEmpty ? "会议纪要" : res.headline,
                            summary: fallbackSummary,
                            openItems: res.actionItems,
                            changeNote: res.memoryDiffNote
                        )]
                        : res.memoryUpdates

                    if !forcedProject.isEmpty {
                        updatesToSave = updatesToSave.map { u in
                            var copy = u
                            copy.projectName = forcedProject
                            return copy
                        }
                    }

                    let fullText = res.translatedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? trimmed
                        : res.translatedTranscript

                    let names = memoryStore.applyExtractedUpdates(
                        updatesToSave,
                        sourceType: "会议",
                        recordingPath: recPath,
                        fullMinutes: fullText,
                        bookmarks: sessionBookmarks
                    )
                    let projName = names.first ?? (forcedProject.isEmpty ? "会议归档" : forcedProject)
                    let allActions = res.actionItems + updatesToSave.flatMap { $0.openItems }
                    if !allActions.isEmpty {
                        followUpStore?.syncFromActionItems(allActions, projectName: projName, sourceLabel: "会议")
                    }
                    if let targetProj = memoryStore.projects.first(where: { $0.name.lowercased() == projName.lowercased() }) ?? memoryStore.projects.first {
                        self.selectedMemoryProjectID = targetProj.id
                        self.lastArchivedProjectID = targetProj.id
                        self.lastArchivedEntryID = targetProj.entries.first?.id
                    }
                    AppRuntime.shared.recorder.hasSavedCurrentSession = true
                    if !names.isEmpty {
                        let prefix = recPath.isEmpty ? "纪要已存入" : "纪要与录音已存入"
                        self.showToast("\(prefix)「\(names.joined(separator: "、"))」")
                    }
                }
            } catch {
                await MainActor.run {
                    self.meetingSummaryError = error.localizedDescription
                    self.isSummarizingMeeting = false
                }
            }
        }
    }

    func copyToClipboard(_ text: String, label: String = "已复制") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(label)
    }

    func showToast(_ label: String) {
        withAnimation(DS.springSnappy) { copiedToast = label }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            withAnimation(DS.springFluid) {
                if self?.copiedToast == label { self?.copiedToast = nil }
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject private var vm = AppRuntime.shared.vm
    @ObservedObject private var tm = AppRuntime.shared.tm
    @ObservedObject private var vocabStore = AppRuntime.shared.vocabStore
    @ObservedObject private var memoryStore = AppRuntime.shared.memoryStore
    @ObservedObject private var followUpStore = AppRuntime.shared.followUpStore
    @ObservedObject private var speech = AppRuntime.shared.speech
    @ObservedObject private var recorder = AppRuntime.shared.recorder
    @Namespace private var navNamespace

    var body: some View {
        let p = tm.p
        ZStack {
            HardwareChassisBackground()

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    leftRail
                    EtchedDivider(vertical: true)
                        .ignoresSafeArea(edges: .top)

                    VStack(spacing: 0) {
                        headerStrip
                        EtchedDivider()

                        ZStack(alignment: .bottom) {
                            Group {
                                switch vm.selectedTab {
                                case .docReader:
                                    DocReaderView(vm: vm, vocabStore: vocabStore, memoryStore: memoryStore, followUpStore: followUpStore, speech: speech)
                                case .quickTranslate:
                                    QuickTranslateView(vm: vm, vocabStore: vocabStore, speech: speech)
                                case .meeting:
                                    MeetingRecorderView(
                                        vm: vm,
                                        recorder: recorder,
                                        vocabStore: vocabStore,
                                        memoryStore: memoryStore,
                                        followUpStore: followUpStore,
                                        speech: speech
                                    )
                                case .memory:
                                    ProjectMemoryView(vm: vm, memoryStore: memoryStore)
                                case .followUp:
                                    FollowUpView(vm: vm, followUpStore: followUpStore, memoryStore: memoryStore)
                                case .vocab:
                                    VocabView(vm: vm, vocabStore: vocabStore, speech: speech)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                            if let toast = vm.copiedToast {
                                Text(toast)
                                    .font(.system(size: 11.5, weight: .medium, design: tm.theme == .instrument ? .monospaced : .default))
                                    .foregroundStyle(p.textPrimary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(p.bgElevated, in: RoundedRectangle(cornerRadius: p.radius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.radius, style: .continuous).strokeBorder(p.borderStrong, lineWidth: 0.7))
                                    .shadow(color: .black.opacity(tm.isDarkMode ? 0.45 : 0.16), radius: 14, y: 5)
                                    .padding(.bottom, 18)
                                    .transition(.asymmetric(
                                        insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95)),
                                        removal: .opacity
                                    ))
                            }
                        }
                    }
                }

                if tm.theme == .instrument {
                    EtchedDivider()
                    instrumentFooterBar
                }
            }
        }
        .environmentObject(tm)
        .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        .frame(minWidth: 880, minHeight: 620)
        .background(WindowAccessor(isFloating: vm.isFloating, isTranslucent: tm.theme == .glass))
        .onAppear {
            followUpStore.bootstrapFromMemoryIfNeeded(memoryStore.projects)
        }
        .onChange(of: speech.lastStatusNote) { _, note in
            if let note = note, !note.isEmpty { vm.showToast(note) }
        }
        .sheet(isPresented: $vm.showSettings) {
            SettingsSheet(vm: vm, speech: speech)
                .environmentObject(tm)
                .preferredColorScheme(tm.isDarkMode ? .dark : .light)
        }
    }

    // MARK: - Signature Left Rail (Editorial Nocturne / Swiss Precision)

    private var leftRail: some View {
        let p = tm.p
        let isInstrument = tm.theme == .instrument
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 36)

            // Signature Brand Monogram (Theme-Adapted Acoustic Fold Mark)
            VStack(alignment: .leading, spacing: 5) {
                if isInstrument {
                    HStack(spacing: 8) {
                        MeetBriefBrandMark(size: 20)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("MEETBRIEF")
                                .font(p.metaFont(11))
                                .tracking(0.9)
                                .foregroundStyle(p.textPrimary)
                            Text("MODEL MB-01")
                                .font(p.metaFont(8))
                                .tracking(1.0)
                                .foregroundStyle(p.textMuted)
                        }
                    }
                } else if tm.theme == .glass {
                    HStack(spacing: 8) {
                        MeetBriefBrandMark(size: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("MeetBrief")
                                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(p.textPrimary)
                            Text("Spatial HUD")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(p.textMuted)
                        }
                    }
                } else {
                    HStack(spacing: 9) {
                        MeetBriefBrandMark(size: 24)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("MeetBrief")
                                .font(.system(size: 14.5, weight: .semibold, design: .serif))
                                .foregroundStyle(p.textPrimary)
                            Text("BRIEFING")
                                .font(p.metaFont(8.5))
                                .tracking(1.4)
                                .foregroundStyle(p.accent.opacity(0.85))
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 20)

            // Navigation Items
            VStack(spacing: isInstrument ? 6 : 4) {
                ForEach(AppTab.allCases) { tab in
                    let active = vm.selectedTab == tab
                    Button {
                        withAnimation(DS.springTab) { vm.selectedTab = tab }
                    } label: {
                        if isInstrument {
                            HStack(spacing: 8) {
                                ZStack {
                                    if active {
                                        Circle()
                                            .fill(p.accent.opacity(0.45))
                                            .frame(width: 9, height: 9)
                                            .blur(radius: 2)
                                    }
                                    Circle()
                                        .fill(active ? p.accent : p.borderStrong)
                                        .frame(width: 5, height: 5)
                                }
                                Text("[\(tab.codeIndex)]")
                                    .font(p.metaFont(10))
                                    .foregroundStyle(active ? p.accent : p.textMuted)
                                Text(tab.rawValue)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .medium, design: .monospaced))
                                    .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                                Spacer()
                                if tab == .followUp && followUpStore.pendingCount > 0 {
                                    Text("\(followUpStore.pendingCount)")
                                        .font(p.metaFont(9))
                                        .foregroundStyle(p.accent)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: active
                                                ? [p.keycapBottom, p.keycapTop.opacity(0.85)]
                                                : [p.keycapTop, p.keycapBottom],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: active
                                                ? [p.accent.opacity(0.7), p.accent.opacity(0.35)]
                                                : [Color.white.opacity(tm.isDarkMode ? 0.18 : 0.85), Color.black.opacity(tm.isDarkMode ? 0.55 : 0.22)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: active ? 1.05 : 0.9
                                    )
                            )
                            .shadow(
                                color: Color.black.opacity(active ? 0.08 : (tm.isDarkMode ? 0.48 : 0.16)),
                                radius: active ? 0.5 : 1.8,
                                y: active ? 0.2 : 1.4
                            )
                            .offset(y: active ? 0.6 : 0)
                            .contentShape(Rectangle())
                        } else {
                            HStack(spacing: 10) {
                                ZStack {
                                    if active {
                                        RoundedRectangle(cornerRadius: 1.5)
                                            .fill(p.accent)
                                            .frame(width: 2.5, height: 22)
                                            .matchedGeometryEffect(id: "railIndicator", in: navNamespace)
                                    } else {
                                        Color.clear.frame(width: 2.5, height: 22)
                                    }
                                }
                                Image(systemName: tab.icon)
                                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? p.accent : p.textSecondary)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(tab.rawValue)
                                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                                    Text(tab.englishSub)
                                        .font(.system(size: 9.5, design: .serif))
                                        .foregroundStyle(active ? p.accent.opacity(0.85) : p.textMuted)
                                }
                                Spacer()
                                if tab == .followUp && followUpStore.pendingCount > 0 {
                                    Text("\(followUpStore.pendingCount)")
                                        .font(p.metaFont(9.5))
                                        .foregroundStyle(p.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(p.accent.opacity(0.14), in: Capsule())
                                }
                            }
                            .padding(.vertical, 7)
                            .padding(.trailing, 10)
                            .padding(.leading, 6)
                            .background(
                                RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous)
                                    .fill(active ? p.accent.opacity(0.10) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            if isInstrument {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("VU L/R")
                            .font(p.metaFont(8.5))
                            .foregroundStyle(p.textMuted)
                        Text(recorder.isRecording ? "LIVE" : "IDLE")
                            .font(p.metaFont(9))
                            .foregroundStyle(recorder.isRecording ? p.accent : p.textMuted)
                    }
                    Spacer()
                    VUMeterView(meter: recorder.meter, isRecording: recorder.isRecording)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }

            Rectangle().fill(p.border).frame(height: 0.7).padding(.horizontal, 10)

            VStack(spacing: 7) {
                HStack(spacing: 5) {
                    Button {
                        withAnimation(DS.springFluid) {
                            tm.isDarkMode.toggle()
                            vm.settings.isDarkMode = tm.isDarkMode
                            vm.settings.save()
                        }
                    } label: {
                        Image(systemName: tm.isDarkMode ? "moon.fill" : "sun.max.fill")
                    }
                    .buttonStyle(IconChipButtonStyle(active: !tm.isDarkMode))
                    .help(tm.isDarkMode ? "切换浅色模式" : "切换深色模式")

                    Button {
                        withAnimation(DS.springSnappy) { vm.isFloating.toggle() }
                    } label: {
                        Image(systemName: vm.isFloating ? "pin.fill" : "pin")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(IconChipButtonStyle(active: vm.isFloating))
                    .help(vm.isFloating ? "取消置顶" : "窗口置顶")

                    Button {
                        vm.showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(IconChipButtonStyle())
                    .help("设置")
                }
            }
            .padding(11)
        }
        .frame(width: 150)
        .background(p.bgSidebar)
    }

    // MARK: - Top Minimal Status Strip

    private var headerStrip: some View {
        let p = tm.p
        let isInstrument = tm.theme == .instrument
        return HStack(spacing: 12) {
            if isInstrument {
                Text("MEETBRIEF // \(vm.selectedTab.codeIndex) \(vm.selectedTab.englishSub.uppercased())")
                    .font(p.metaFont(11))
                    .tracking(1.1)
                    .foregroundStyle(p.textPrimary)
            } else {
                HStack(spacing: 8) {
                    Text(vm.selectedTab.rawValue)
                        .font(p.displayFont(15.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("·")
                        .foregroundStyle(p.accent)
                    Text(vm.selectedTab.englishSub)
                        .font(.system(size: 12, design: .serif))
                        .italic()
                        .foregroundStyle(p.textSecondary)
                }
            }

            if !vm.settings.isConfigured {
                TagPill(text: isInstrument ? "DEMO" : "演示模式", color: p.amber)
            }

            Spacer()

            if recorder.isRecording {
                HStack(spacing: 6) {
                    RecordingPulseDot()
                    Text("REC \(recorder.formattedDuration)")
                        .font(p.metaFont(11))
                        .foregroundStyle(p.rose)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(p.rose.opacity(0.12), in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.rose.opacity(0.35), lineWidth: 0.7))
                .onTapGesture {
                    withAnimation(DS.springTab) {
                        vm.selectedTab = .meeting
                    }
                }
            } else {
                Text(isInstrument ? "INPUT: CORE AUDIO · 48.0 KHZ · 24-BIT" : (vm.settings.isConfigured ? vm.settings.model : "LOCAL PREVIEW"))
                    .font(p.metaFont(9.5))
                    .foregroundStyle(p.textMuted)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(isInstrument ? p.bgSidebar.opacity(0.8) : p.bgCanvas)
    }

    private var instrumentFooterBar: some View {
        let p = tm.p
        return HStack(spacing: 14) {
            Text("MEETBRIEF V1.0")
            Text("//")
            Text("MODEL: \(vm.settings.isConfigured ? vm.settings.model.uppercased() : "DEMO")")
            Text("//")
            Text("ASR: \(recorder.language.rawValue)")
            Spacer()
            Text("VOCAB: \(vocabStore.items.count) · PROJECTS: \(memoryStore.projects.count)")
            Text("//")
            Text(tm.isDarkMode ? "DARK" : "LIGHT")
                .foregroundStyle(p.accent)
        }
        .font(p.metaFont(9.5))
        .foregroundStyle(p.textMuted)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(p.bgSidebar)
    }


}

// MARK: - Tab: Document Reader (速读)

struct DocReaderView: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var vocabStore: VocabStore
    @ObservedObject var memoryStore: MemoryStore
    @ObservedObject var followUpStore: FollowUpStore
    @ObservedObject var speech: SpeechHelper

    var body: some View {
        let p = tm.p
        HSplitView {
            // Left: Input
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tm.theme == .instrument ? "01 // SOURCE" : "原文输入")
                        .font(tm.theme == .instrument ? p.metaFont(10.5) : .system(size: 12, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button("粘贴") {
                        if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
                            vm.docInput = str
                        }
                    }
                    .buttonStyle(IconChipButtonStyle())

                    Button("示例") {
                        vm.docInput = AIService.sampleDocument
                    }
                    .buttonStyle(IconChipButtonStyle())
                }

                DeepEditorBox(text: $vm.docInput, placeholder: "粘贴中英文邮件、文档或 PRD...")

                HStack {
                    Toggle("自动归档记忆", isOn: $vm.autoMemoryEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                    Spacer()
                    Button {
                        vm.analyzeDocument(memoryStore: memoryStore, followUpStore: followUpStore)
                    } label: {
                        HStack(spacing: 5) {
                            if vm.isAnalyzingDoc {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(vm.isAnalyzingDoc ? "提炼中" : "提炼 ⌘↵")
                        }
                    }
                    .buttonStyle(TactileButtonStyle(prominent: true))
                    .disabled(vm.isAnalyzingDoc || vm.docInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: [.command])
                }
            }
            .padding(16)
            .frame(minWidth: 290, idealWidth: 345)

            // Right: Results
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = vm.docError {
                        DeepCard(padding: 12) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(p.amber)
                                Text(error).font(.caption).foregroundStyle(p.textPrimary)
                            }
                        }
                    }

                    if let result = vm.docResult {
                        if !result.memoryDiffNote.isEmpty || !result.memoryUpdates.isEmpty {
                            DeepCard(padding: 12) {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "tray.full")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(p.accent)
                                        .padding(.top, 1)
                                    VStack(alignment: .leading, spacing: 3) {
                                        if !result.memoryDiffNote.isEmpty {
                                            Text(result.memoryDiffNote)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(p.textPrimary)
                                        }
                                        if !result.memoryUpdates.isEmpty {
                                            let names = Array(Set(result.memoryUpdates.map { $0.projectName })).joined(separator: " · ")
                                            Text("已归档：\(names)")
                                                .font(p.metaFont(10.5))
                                                .foregroundStyle(p.textSecondary)
                                        }
                                    }
                                    Spacer()
                                    Button("编辑") {
                                        withAnimation(DS.springTab) { vm.selectedTab = .memory }
                                    }
                                    .buttonStyle(IconChipButtonStyle(active: true))
                                }
                            }
                        }

                        CardSection(title: "核心结论", icon: "text.alignleft", tint: p.accent, indexLabel: "01") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(result.summaryPoints.enumerated()), id: \.offset) { idx, point in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("\(idx + 1).")
                                            .font(p.metaFont(11))
                                            .foregroundStyle(p.accent)
                                            .frame(width: 16, alignment: .leading)
                                        Text(point)
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.textPrimary)
                                            .lineSpacing(3.5)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }

                        CardSection(title: "行动项", icon: "checkmark.circle", tint: p.emerald, indexLabel: "02") {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(Array(result.actionItems.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Rectangle()
                                            .fill(p.emerald)
                                            .frame(width: 4, height: 4)
                                            .padding(.top, 6)
                                        Text(item)
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.textPrimary)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }

                        if !result.fullTranslation.isEmpty {
                            DeepCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        HStack(spacing: 6) {
                                            if tm.theme == .instrument {
                                                Text("[03]").font(p.metaFont(10.5)).foregroundStyle(p.accent)
                                            }
                                            Text("全文译文")
                                                .font(.system(size: 11.5, weight: .semibold, design: tm.theme == .instrument ? .monospaced : .default))
                                                .tracking(1.0)
                                                .foregroundStyle(tm.theme == .nocturne ? p.accent : p.textSecondary)
                                            TagPill(text: result.translationDirection, color: p.cyan)
                                        }
                                        Spacer()
                                        if result.translationDirection.contains("中译英") {
                                            SpeakButton(
                                                text: result.fullTranslation,
                                                engine: vm.settings.ttsEngine,
                                                voice: vm.settings.ttsVoice,
                                                rate: vm.settings.ttsRate,
                                                speech: speech
                                            )
                                        }
                                        Button {
                                            vm.copyToClipboard(result.fullTranslation, label: "已复制译文")
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                        }
                                        .buttonStyle(IconChipButtonStyle())

                                        Button(vm.showFullTranslation ? "收起" : "展开") {
                                            withAnimation(DS.springSnappy) { vm.showFullTranslation.toggle() }
                                        }
                                        .buttonStyle(IconChipButtonStyle())
                                    }

                                    Rectangle().fill(p.border).frame(height: 0.6)

                                    if vm.showFullTranslation {
                                        Text(result.fullTranslation)
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.textPrimary.opacity(0.9))
                                            .lineSpacing(5)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }

                        CardSection(title: "高频词汇", icon: "book.closed", tint: p.violet, indexLabel: "04") {
                            VStack(spacing: 8) {
                                ForEach(result.keyTerms) { term in
                                    HStack(alignment: .top, spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 7) {
                                                Text(term.term)
                                                    .font(p.termFont(14, weight: .semibold))
                                                    .foregroundStyle(p.textPrimary)
                                                if !term.phonetic.isEmpty {
                                                    Text(term.phonetic)
                                                        .font(p.metaFont(10.5))
                                                        .foregroundStyle(p.textMuted)
                                                }
                                            }
                                            Text(term.plainMeaning)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(p.textSecondary)
                                        }

                                        Spacer()

                                        HStack(spacing: 5) {
                                            SpeakButton(
                                                text: term.term,
                                                engine: vm.settings.ttsEngine,
                                                voice: vm.settings.ttsVoice,
                                                rate: vm.settings.ttsRate,
                                                speech: speech
                                            )
                                            let saved = vocabStore.contains(term: term.term)
                                            Button {
                                                vocabStore.add(term)
                                                vm.showToast("已收录词库")
                                            } label: {
                                                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                                            }
                                            .buttonStyle(IconChipButtonStyle(active: saved))
                                        }
                                    }
                                    .padding(10)
                                    .background(p.bgInput, in: RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: p.smallRadius, style: .continuous).strokeBorder(p.border.opacity(0.7), lineWidth: 0.5))
                                }
                            }
                        }

                        HStack {
                            Spacer()
                            Button {
                                vm.meetingContext = result.meetingContextSnippet
                                withAnimation(DS.springTab) {
                                    vm.selectedTab = .meeting
                                }
                            } label: {
                                Label("带入会议", systemImage: "arrow.right")
                            }
                            .buttonStyle(TactileButtonStyle(prominent: true))
                        }
                    } else {
                        EmptyStateCard(
                            icon: "doc.text",
                            title: "粘贴文档，⌘↵ 即刻提炼",
                            subtitle: "自动中英互译、提炼行动项并归档项目记忆"
                        )
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 380)
        }
    }
}


// MARK: - Settings Sheet

struct SettingsSheet: View {
    @EnvironmentObject var tm: ThemeManager
    @ObservedObject var vm: AppViewModel
    @ObservedObject var speech: SpeechHelper
    @Environment(\.dismiss) private var dismiss

    private let rateOptions: [(label: String, value: String)] = [
        ("慢速 (-15%)", "-15%"),
        ("清晰 (-5%)", "-5%"),
        ("正常 (+0%)", "+0%"),
        ("偏快 (+10%)", "+10%")
    ]

    var body: some View {
        let p = tm.p
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("设置")
                    .font(p.displayFont(16, weight: .semibold))
                Spacer()
                Button("完成") {
                    vm.settings.save()
                    dismiss()
                }
                .buttonStyle(TactileButtonStyle(prominent: true))
            }

            Form {
                Section("风格") {
                    Picker("界面主题", selection: $tm.theme) {
                        ForEach(AppTheme.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .onChange(of: tm.theme) { _, newTheme in
                        vm.settings.theme = newTheme
                        vm.settings.save()
                    }

                    Toggle("深色外观", isOn: $tm.isDarkMode)
                        .onChange(of: tm.isDarkMode) { _, newDark in
                            vm.settings.isDarkMode = newDark
                            vm.settings.save()
                        }
                }

                Section("模型") {
                    Picker("服务商", selection: $vm.settings.provider) {
                        ForEach(AIProvider.allCases) { pr in
                            Text(pr.rawValue).tag(pr)
                        }
                    }
                    .onChange(of: vm.settings.provider) { _, newValue in
                        switch newValue {
                        case .mimo:
                            vm.settings.model = "mimo-v2.6-flash"
                            vm.settings.baseURL = (vm.settings.apiKey.hasPrefix("tp-") || vm.settings.apiKey.hasPrefix("ttp-"))
                                ? "https://token-plan-cn.xiaomimimo.com/v1"
                                : "https://api.xiaomimimo.com/v1"
                        case .gemini:
                            vm.settings.model = "gemini-2.5-flash"
                        case .openAICompatible:
                            if vm.settings.model.hasPrefix("gemini-") || vm.settings.model.hasPrefix("mimo-") || vm.settings.model.isEmpty {
                                vm.settings.model = "gpt-4o-mini"
                            }
                            if vm.settings.baseURL.contains("xiaomimimo.com") || vm.settings.baseURL.isEmpty {
                                vm.settings.baseURL = "https://api.openai.com/v1"
                            }
                        }
                    }

                    SecureField("API Key", text: $vm.settings.apiKey)
                    TextField("模型", text: $vm.settings.model)

                    if vm.settings.provider == .mimo {
                        TextField("Base URL", text: $vm.settings.baseURL)
                        HStack(spacing: 6) {
                            Spacer()
                            Button("按量付费") { vm.settings.baseURL = "https://api.xiaomimimo.com/v1" }
                                .buttonStyle(IconChipButtonStyle(active: vm.settings.baseURL.contains("api.xiaomimimo")))
                            Button("Token Plan") { vm.settings.baseURL = "https://token-plan-cn.xiaomimimo.com/v1" }
                                .buttonStyle(IconChipButtonStyle(active: vm.settings.baseURL.contains("token-plan")))
                        }
                    } else if vm.settings.provider == .openAICompatible {
                        TextField("Base URL", text: $vm.settings.baseURL)
                    }
                }

                Section("语音") {
                    Picker("引擎", selection: $vm.settings.ttsEngine) {
                        ForEach(TTSEngine.allCases) { engine in
                            Text(engine.rawValue).tag(engine)
                        }
                    }

                    if vm.settings.ttsEngine == .edge {
                        Picker("音色", selection: $vm.settings.ttsVoice) {
                            ForEach(EdgeVoiceOption.presets) { option in
                                Text(option.label).tag(option.id)
                            }
                        }
                    }

                    Picker("语速", selection: $vm.settings.ttsRate) {
                        ForEach(rateOptions, id: \.value) { opt in
                            Text(opt.label).tag(opt.value)
                        }
                    }

                    HStack {
                        Text("本地音色：\(speech.bestSystemVoiceDescription())")
                            .font(.caption)
                            .foregroundStyle(p.textSecondary)
                        Spacer()
                        Button("系统语音") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(IconChipButtonStyle())

                        SpeakButton(
                            text: "Good point. Let me double-check and follow up right after the meeting.",
                            engine: vm.settings.ttsEngine,
                            voice: vm.settings.ttsVoice,
                            rate: vm.settings.ttsRate,
                            speech: speech,
                            showLabel: true
                        )
                    }
                }

                Section("悬浮提词条与全局快捷键") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("置顶悬浮提词条")
                                .font(.subheadline)
                            Text("开会共享屏幕时悬浮显示最新 2 行译文与 3 句回复建议")
                                .font(.caption)
                                .foregroundStyle(p.textSecondary)
                        }
                        Spacer()
                        Button(AppRuntime.shared.hudController.isVisible ? "隐藏浮窗" : "显示浮窗") {
                            AppRuntime.shared.hudController.toggle()
                        }
                        .buttonStyle(IconChipButtonStyle(active: AppRuntime.shared.hudController.isVisible))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("开始 / 停止录音").font(.caption).foregroundStyle(p.textSecondary)
                            Spacer()
                            Text("⌥ ⇧ R").font(.system(size: 11, weight: .semibold, design: .monospaced))
                        }
                        HStack {
                            Text("标记重点书签").font(.caption).foregroundStyle(p.textSecondary)
                            Spacer()
                            Text("⌥ ⇧ M").font(.system(size: 11, weight: .semibold, design: .monospaced))
                        }
                        HStack {
                            Text("显示 / 隐藏悬浮提词条").font(.caption).foregroundStyle(p.textSecondary)
                            Spacer()
                            Text("⌥ ⇧ H").font(.system(size: 11, weight: .semibold, design: .monospaced))
                        }
                    }
                }

                Section("API 用量估算") {
                    let usage = AppRuntime.shared.usageStore
                    HStack {
                        Text("累计调用 \(usage.totalCalls) 次 · 约 \(usage.totalEstimatedTokens) Tokens")
                            .font(.caption)
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        Button("清零") {
                            usage.reset()
                            vm.showToast("已清零用量统计")
                        }
                        .buttonStyle(IconChipButtonStyle())
                        .disabled(usage.totalCalls == 0)
                    }
                    if !usage.sortedRecords.isEmpty {
                        ForEach(usage.sortedRecords) { rec in
                            HStack {
                                Text(rec.providerRaw)
                                    .font(.caption)
                                    .foregroundStyle(p.textSecondary)
                                Spacer()
                                Text("\(rec.callCount) 次 · 约 \(rec.totalTokens) tok")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(p.textMuted)
                            }
                        }
                    }
                }

                Section("数据备份与迁移") {
                    HStack(spacing: 8) {
                        Button("导出 JSON 备份") {
                            if let msg = AppBackupManager.exportBackup(
                                memoryStore: AppRuntime.shared.memoryStore,
                                vocabStore: AppRuntime.shared.vocabStore,
                                followUpStore: AppRuntime.shared.followUpStore
                            ) {
                                vm.showToast(msg)
                            }
                        }
                        .buttonStyle(IconChipButtonStyle())

                        Button("导入 JSON 备份") {
                            if let msg = AppBackupManager.importBackup(
                                memoryStore: AppRuntime.shared.memoryStore,
                                vocabStore: AppRuntime.shared.vocabStore,
                                followUpStore: AppRuntime.shared.followUpStore
                            ) {
                                vm.showToast(msg)
                            }
                        }
                        .buttonStyle(IconChipButtonStyle())

                        Spacer()
                    }
                    Text("包含全部项目记忆、术语表、个人词库与待办事项。")
                        .font(.caption)
                        .foregroundStyle(p.textMuted)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.caption)
                    .foregroundStyle(p.accent)
                Text("API Key 已加密存储至 macOS 钥匙串，仅直连所选服务商。")
                    .font(.caption)
                    .foregroundStyle(p.textMuted)
            }
        }
        .padding(20)
        .frame(width: 500, height: 640)
        .background(p.bgCanvas)
    }
}
