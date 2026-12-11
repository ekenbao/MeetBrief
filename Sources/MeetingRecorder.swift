import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit
import Speech

enum RecordingSource: String, CaseIterable, Identifiable {
    case both = "对方 + 麦克风"
    case systemAudio = "仅对方"
    case microphone = "仅麦克风"

    var id: String { rawValue }
}

enum RecognitionLanguage: String, CaseIterable, Identifiable {
    case cantonese = "粤语(香港)"
    case english = "英文"
    case mandarin = "普通话"

    var id: String { rawValue }

    var localeIdentifier: String {
        switch self {
        case .cantonese: return "zh-HK"
        case .english: return "en-US"
        case .mandarin: return "zh-CN"
        }
    }
}

enum HighAccuracyState: Equatable {
    case idle
    case running(engine: String)
    case completed(engine: String, time: String)
    case failed(reason: String)
}

@MainActor
final class MeetingRecorder: NSObject, ObservableObject {
    @Published var isRecording: Bool = false
    @Published var source: RecordingSource = .both
    @Published var language: RecognitionLanguage = .cantonese
    @Published var liveTranslateEnabled: Bool = true
    @Published var elapsedSeconds: Int = 0
    @Published var transcriptText: String = ""
    @Published var liveSegmentText: String = ""
    @Published var liveRemoteText: String = ""
    @Published var liveLocalText: String = ""
    @Published var liveHits: [LiveEnglishHit] = []
    @Published var pendingHits: [LiveEnglishHit] = []
    @Published var liveTranslatingCount: Int = 0
    let meter = AudioMeterModel()
    @Published var lastRecordingURL: URL?
    @Published var lastRecordingSizeLabel: String?
    @Published var hasSavedCurrentSession: Bool = false
    @Published var errorMessage: String?
    private var lastSessionWasSimulation: Bool = false

    var hasUnsavedSession: Bool {
        if isRecording { return !isSimulating }
        if hasSavedCurrentSession || lastSessionWasSimulation { return false }
        let hasAudio: Bool = {
            guard elapsedSeconds > 0, let url = lastRecordingURL,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int64 else { return false }
            return size > 8_192
        }()
        let hasText = !fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasAudio || hasText
    }

    @discardableResult
    func exportOriginalAudio() -> Bool {
        guard let srcURL = lastRecordingURL, FileManager.default.fileExists(atPath: srcURL.path) else {
            return false
        }
        let panel = NSSavePanel()
        panel.title = "存储原音频"
        panel.nameFieldStringValue = srcURL.lastPathComponent
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let destURL = panel.url {
            do {
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                try FileManager.default.copyItem(at: srcURL, to: destURL)
                hasSavedCurrentSession = true
                return true
            } catch {
                errorMessage = "保存原音频失败：\(error.localizedDescription)"
                return false
            }
        }
        return false
    }

    @Published var isSimulating: Bool = false
    @Published var demoSourceTitle: String = ""
    @Published var fullTranslationText: String = ""
    @Published var liveTranslationText: String = ""
    @Published var liveFullTranslateEnabled: Bool = true
    @Published var isTranslatingFull: Bool = false
    @Published var autoReplyEnabled: Bool = true
    @Published var autoReplies: [MeetingReplyOption] = []
    @Published var isRefreshingAutoReplies: Bool = false
    @Published var hoveredEnglishTerm: String? = nil

    // v1.2: Project binding, bookmarks, M4A compression, audio import & high-accuracy re-transcription
    @Published var selectedProjectID: UUID? = nil
    @Published var bookmarks: [MeetingBookmark] = []
    @Published var isCompressingAudio: Bool = false
    @Published var isImportingAudio: Bool = false
    @Published var isRetranscribing: Bool = false
    @Published var highAccuracyState: HighAccuracyState = .idle
    @Published var statusNote: String? = nil

    var latestTwoDisplayLines: [String] {
        let translated = (fullTranslationText + (liveTranslationText.isEmpty ? "" : "\n" + liveTranslationText))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !translated.isEmpty {
            return Array(translated.suffix(2))
        }
        let raw = fullTranscript
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(raw.suffix(2))
    }

    func addBookmark(label: String = "") {
        let snippetSource = !liveRemoteText.isEmpty ? liveRemoteText
            : (!liveLocalText.isEmpty ? liveLocalText : (transcriptText.components(separatedBy: .newlines).last ?? ""))
        let cleanedSnippet = String(snippetSource.trimmingCharacters(in: .whitespacesAndNewlines).prefix(68))
        let bm = MeetingBookmark(
            timestamp: TimeInterval(elapsedSeconds),
            label: label.isEmpty ? "重点 #\(bookmarks.count + 1)" : label,
            snippet: cleanedSnippet
        )
        bookmarks.append(bm)
        statusNote = "已标记重点 [\(bm.formattedTime)]"
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await MainActor.run {
                if self?.statusNote == "已标记重点 [\(bm.formattedTime)]" {
                    self?.statusNote = nil
                }
            }
        }
    }

    func removeBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
    }

    private var timer: Timer?
    private var debounceTask: Task<Void, Never>?
    private var autoReplyTask: Task<Void, Never>?
    private var liveFullTranslateTask: Task<Void, Never>?
    private var lastLiveTranslatedCount: Int = 0
    private var simulationTask: Task<Void, Never>?
    private var demoPlayer: AVAudioPlayer?
    private var demoRecognitionTask: SFSpeechRecognitionTask?
    private var fallbackScenarioIndex: Int = 0
    private let demoSynthesizer = AVSpeechSynthesizer()
    private let playedDemoStorageKey = "MeetBrief.PlayedDemoURLs.v1"

    private var audioEngine: AVAudioEngine?
    private var scStream: SCStream?
    private var streamOutput: AudioStreamOutput?
    private var streamDelegate: StreamErrorDelegate?
    private var captureQueue: DispatchQueue?
    private var audioFile: AVAudioFile?
    private var dualMixer: DualAudioMixer?

    // Single active speech recognition session (macOS assistantd 仅允许单路并发，否则报 #209)，通过声道能量自动切换 [对方] / [我]
    private var activeRecognizer: SFSpeechRecognizer?
    private var activeRecognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var activeRecognitionTask: SFSpeechRecognitionTask?
    private var activeSilenceTask: Task<Void, Never>?
    private var speechRestartTask: Task<Void, Never>?
    private var activeSpeechRole: SpeakerRole = .remote
    private var lastSpeakerSwitchAt: Date = .distantPast
    private var speechErrorCount = 0
    private let speechFeeder = SpeechAudioFeeder()

    private var shouldKeepTranscribing = false
    private var activeContextualStrings: [String] = []

    // Live English detection & dedup state (per session)
    private var seenEnglishPhrases: Set<String> = []
    private var lastAutoReplyLength: Int = 0
    private var cachedMeetingContext: String = ""
    private var cachedProjectContext: String = ""
    private var cachedSettings: AISettings = AISettings.load()
    private var cachedVocabSnapshot: [VocabItem] = []

    private static let stopWords: Set<String> = [
        "a", "an", "am", "are", "as", "at", "be", "by", "do", "eh", "er", "go",
        "he", "hi", "i", "if", "in", "is", "it", "me", "my", "no", "of", "oh",
        "ok", "okay", "on", "or", "so", "to", "uh", "um", "up", "us", "we", "ya", "ye", "yes"
    ]

    private static let baseHKTechHints: [String] = [
        "Teams", "Figma", "UI", "UX", "PRD", "API", "QA", "UAT", "sprint", "deploy",
        "release", "deadline", "EOD", "COB", "ASAP", "FYI", "FYR", "PFA",
        "follow up", "sign off", "walk through", "loop in", "touch base",
        "pending", "on hold", "revert", "align", "prototype", "handoff", "edge case",
        "bug", "fix", "ticket", "demo", "deck", "feedback", "comment", "confirm"
    ]

    var recordingsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MeetBrief/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var fullTranscript: String {
        var parts: [String] = []
        let base = transcriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty { parts.append(base) }
        let rem = liveRemoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rem.isEmpty { parts.append("[\(SpeakerRole.remote.rawValue)] \(rem)") }
        let loc = liveLocalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !loc.isEmpty { parts.append("[\(SpeakerRole.local.rawValue)] \(loc)") }
        let seg = liveSegmentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !seg.isEmpty
            && !seg.hasPrefix("正在从网络")
            && !seg.hasPrefix("网络音源：")
            && !seg.hasPrefix("正在监听")
            && !seg.hasPrefix("识别提示") {
            parts.append(seg)
        }
        return parts.joined(separator: "\n")
    }

    var formattedDuration: String {
        let h = elapsedSeconds / 3600
        let m = (elapsedSeconds % 3600) / 60
        let s = elapsedSeconds % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private func loadPlayedDemoURLs() -> [String] {
        UserDefaults.standard.stringArray(forKey: playedDemoStorageKey) ?? []
    }

    private func recordPlayedDemoURL(_ url: String) {
        var list = loadPlayedDemoURLs()
        list.removeAll { $0 == url }
        list.append(url)
        if list.count > 120 {
            list.removeFirst(list.count - 120)
        }
        UserDefaults.standard.set(list, forKey: playedDemoStorageKey)
    }

    func toggleRecording(vocabItems: [VocabItem], settings: AISettings, meetingContext: String = "") {
        if isRecording {
            stopRecording()
        } else {
            Task { await startRecording(vocabItems: vocabItems, settings: settings, meetingContext: meetingContext) }
        }
    }

    func runSimulationDemo(vocabItems: [VocabItem], settings: AISettings, meetingContext: String = "") {
        if isRecording { stopRecording() }
        errorMessage = nil
        highAccuracyState = .idle
        demoSourceTitle = ""
        hasSavedCurrentSession = false
        lastSessionWasSimulation = true
        cachedSettings = settings
        cachedVocabSnapshot = vocabItems
        cachedMeetingContext = meetingContext
        seenEnglishPhrases.removeAll()
        lastAutoReplyLength = 0
        autoReplies.removeAll()
        demoRecognitionTask?.cancel()
        demoRecognitionTask = nil
        demoPlayer?.stop()
        demoPlayer = nil
        demoSynthesizer.stopSpeaking(at: .immediate)
        isRecording = true
        isSimulating = true
        elapsedSeconds = 0
        liveRemoteText = ""
        liveLocalText = ""
        let currentLang = language
        liveSegmentText = (currentLang == .english)
            ? "正在从网络随机拉取全新英文播客音频..."
            : "正在生成全新香港职场「粤英夹杂」双角色模拟对话..."

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsedSeconds += 1
            }
        }

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = fmt.string(from: Date())
        let demoMP3URL = recordingsDirectoryURL.appendingPathComponent("Meeting_Demo_\(stamp).mp3")

        simulationTask?.cancel()
        simulationTask = Task { [weak self] in
            guard let self = self else { return }

            let waveTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 75_000_000)
                    await MainActor.run {
                        guard let self = self, self.isSimulating else { return }
                        if let player = self.demoPlayer, player.isPlaying {
                            player.updateMeters()
                            let db = player.averagePower(forChannel: 0)
                            let norm = CGFloat(max(0.08, min(1.0, (db + 48.0) / 42.0)))
                            self.pushAudioLevel(norm)
                        } else if self.demoSynthesizer.isSpeaking {
                            self.pushAudioLevel(CGFloat.random(in: 0.22...0.88))
                        } else {
                            self.pushAudioLevel(CGFloat.random(in: 0.05...0.12))
                        }
                    }
                }
            }

            // A. 当语言选择「英文」时：从网上公开英文播客 HTTPS RSS 随机抓取一期全新真人音频
            if currentLang == .english,
               let fetched = await self.fetchRandomOnlinePodcastClip(saveTo: demoMP3URL),
               !Task.isCancelled {
                await MainActor.run {
                    self.lastRecordingURL = demoMP3URL
                    self.refreshSavedFileSize()
                    self.demoSourceTitle = "\(fetched.feedName) · \(fetched.title)"
                    self.liveSegmentText = "网络音源：\(self.demoSourceTitle)"
                }

                let speechAllowed = await self.requestSpeechPermission()
                await MainActor.run {
                    if let p = try? AVAudioPlayer(contentsOf: demoMP3URL) {
                        p.isMeteringEnabled = true
                        p.prepareToPlay()
                        self.demoPlayer = p
                        p.play()
                    }
                }

                if speechAllowed, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-GB")) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable {
                    let req = SFSpeechURLRecognitionRequest(url: demoMP3URL)
                    req.shouldReportPartialResults = true
                    if #available(macOS 13.0, *) { req.addsPunctuation = true }
                    await MainActor.run {
                        self.demoRecognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, _ in
                            Task { @MainActor in
                                guard let self = self, self.isSimulating else { return }
                                if let res = result {
                                    let text = res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !text.isEmpty {
                                        self.liveRemoteText = text
                                        self.liveSegmentText = ""
                                        self.scheduleDebouncedEnglishScan(for: text, speaker: SpeakerRole.remote.rawValue)
                                        self.scheduleLiveFullTranslation(for: text, role: .remote)
                                        self.scheduleAutoReplyRefresh(immediate: false)
                                    }
                                    if res.isFinal && !text.isEmpty {
                                        self.liveFullTranslateTask?.cancel()
                                        self.liveTranslationText = ""
                                        self.lastLiveTranslatedCount = 0
                                        self.appendTranscriptLine(role: .remote, text: text)
                                        self.liveRemoteText = ""
                                        self.scanAndTranslateEnglish(in: text, speaker: SpeakerRole.remote.rawValue)
                                        self.scheduleAutoReplyRefresh(immediate: true)
                                    }
                                }
                            }
                        }
                    }
                } else if !speechAllowed {
                    await MainActor.run {
                        self.errorMessage = "正在播放网络真人英文音频，但未授予语音识别权限，暂时无法实时转写文字。"
                    }
                }

                var ticks = 0
                while !Task.isCancelled && ticks < 550 {
                    let playing = await MainActor.run { self.demoPlayer?.isPlaying ?? false }
                    if !playing { break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    ticks += 1
                }
                waveTask.cancel()
                await MainActor.run {
                    if self.isSimulating { self.stopRecording() }
                }
                return
            }

            // B. 默认「粤语(香港)」或普通话：生成全新「粤英夹杂」香港职场双角色对话（AI 实时创作 + 12 套不重样内置池兜底）
            var activeTitle = ""
            var activeLines: [(role: SpeakerRole, voice: String, text: String)] = []

            if settings.isConfigured {
                let recentKey = "MeetBrief.RecentHKDemoTopics.v1"
                let recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
                if let generated = try? await AIService.generateCantoneseEnglishDemoDialogue(recentTopics: recent, settings: settings),
                   !Task.isCancelled {
                    activeTitle = "粤英模拟 · \(generated.title)"
                    var updatedRecent = recent
                    updatedRecent.append(generated.title)
                    if updatedRecent.count > 12 { updatedRecent.removeFirst(updatedRecent.count - 12) }
                    UserDefaults.standard.set(updatedRecent, forKey: recentKey)

                    activeLines = generated.lines.map { item in
                        let voice = (item.role == .remote) ? "zh-HK-HiuMaanNeural" : "zh-HK-WanLungNeural"
                        return (item.role, voice, item.text)
                    }
                }
            }

            if activeLines.isEmpty {
                let builtInPool: [(id: String, title: String, lines: [(role: SpeakerRole, voice: String, text: String)])] = [
                    ("hk01", "首頁與診所搜尋 Handoff", [
                        (.remote, "zh-HK-HiuMaanNeural", "早晨各位，今日呢個 quick sync 主要想 align 吓新版本首頁同 clinic search 嘅 UI handoff。"),
                        (.local, "zh-HK-WanLungNeural", "收到，我啱啱 update 咗 Figma，filter drawer 嘅 loading state 同 empty state 都補齊晒。"),
                        (.remote, "zh-HK-HiuMaanNeural", "另外 backend 提醒 API response 有時會 latency 偏高，所以 skeleton screen 一定要加返上去。"),
                        (.local, "zh-HK-WanLungNeural", "冇問題，我哋 Friday COB 前 freeze design，下星期一正式 kick off。")
                    ]),
                    ("hk02", "收據上傳 OCR 容錯", [
                        (.remote, "zh-HK-HiuMaanNeural", "Hi team，啱啱 UAT 測到 receipt upload 嗰邊有個 regression，OCR 識別完有時會 timeout。"),
                        (.local, "zh-HK-WanLungNeural", "收到，我會加返個 retry banner 同 fallback manual input，確保 user 唔會卡死。"),
                        (.remote, "zh-HK-HiuMaanNeural", "好，唔該今日 EOD 前 update 埋 Figma spec，QA 聽朝要 retest。"),
                        (.local, "zh-HK-WanLungNeural", "Noted，我改完即刻喺 Teams ping 返 QA 同你 confirm。")
                    ]),
                    ("hk03", "首屏 CTA 與合規聲明", [
                        (.remote, "zh-HK-HiuMaanNeural", "Client 睇完上輪 prototype，整體幾滿意，但係想將 primary CTA 調返去 above the fold。"),
                        (.local, "zh-HK-WanLungNeural", "明白，另外 compliance 話 disclaimer 字號唔可以細過 12pt，我會重新 balance 吓 spacing。"),
                        (.remote, "zh-HK-HiuMaanNeural", "OK，你整兩個 layout option，聽日 stand-up 俾大家做 final sign off。"),
                        (.local, "zh-HK-WanLungNeural", "冇問題，我準備埋 mobile 同 desktop 兩個 breakpoint 俾大家揀。")
                    ]),
                    ("hk04", "Sprint Scope 與多語言排期", [
                        (.remote, "zh-HK-HiuMaanNeural", "今個 sprint scope 有啲 tight，multi-language toggle 可能會先 put on hold 到下個 release。"),
                        (.local, "zh-HK-WanLungNeural", "Noted，咁我喺 current build 先 hide 咗個 switcher，等下周再 touch base 確認排期。"),
                        (.remote, "zh-HK-HiuMaanNeural", "另外 copywriting 嗰邊仲等緊 legal revert，暫時用住 placeholder text 先。"),
                        (.local, "zh-HK-WanLungNeural", "明白，我會喺 Figma 標清楚邊幾段係 pending final copy。")
                    ]),
                    ("hk05", "Dark Mode 變數與圖標交付", [
                        (.remote, "zh-HK-HiuMaanNeural", "Engineering 啱啱問幾時可以交齊 dark mode 嘅 color token 同最新 app icon asset。"),
                        (.local, "zh-HK-WanLungNeural", "我差唔多 export 完，contrast ratio 全部跟足 WCAG AA standard 核對過。"),
                        (.remote, "zh-HK-HiuMaanNeural", "太好啦，記得順手 check 埋 Android adaptive icon 嘅 safe zone 唔好切邊。"),
                        (.local, "zh-HK-WanLungNeural", "放心，今日下午三點前 upload 上 Zeplin 同 Figma 通知大家。")
                    ]),
                    ("hk06", "TPA 門診理賠表單走查", [
                        (.remote, "zh-HK-HiuMaanNeural", "TPA 診所同事反映 claim form 填完之後，submit button 有時喺細 mon 會俾 keyboard 遮住。"),
                        (.local, "zh-HK-WanLungNeural", "好提議，我將個 sticky footer 改成 scroll-aware，鍵盤彈起時會自動頂上去。"),
                        (.remote, "zh-HK-HiuMaanNeural", "仲有 validation error message 最好 inline 顯示，唔好用 toast 一閃而過。"),
                        (.local, "zh-HK-WanLungNeural", "收到，我今日整好 interactive prototype 同你 walk through 一次。")
                    ]),
                    ("hk07", "電子會員卡離線與亮度", [
                        (.remote, "zh-HK-HiuMaanNeural", "有啲長者 user 去到診所 basement 冇網絡，開唔到 e-card QR code，呢個 edge case 點搞？"),
                        (.local, "zh-HK-WanLungNeural", "我建議加個 local cache，就算 offline 都可以正常 show 到最新一次 sync 嘅 QR code。"),
                        (.remote, "zh-HK-HiuMaanNeural", "正呀，順便喺開卡畫面自動拉高 screen brightness，方便前台 scanner 一掃即中。"),
                        (.local, "zh-HK-WanLungNeural", "Agree，我寫入 handoff spec 叫 iOS 同 Android 兩邊一齊做。")
                    ]),
                    ("hk08", "登入生物識別與 OTP 超時", [
                        (.remote, "zh-HK-HiuMaanNeural", "最近收到幾單 feedback 話 SMS OTP 延遲，user 狂撳 resend 搞到 trigger 咗 rate limit。"),
                        (.local, "zh-HK-WanLungNeural", "明白，我加返個 60 秒 countdown timer 同清晰提示，另外推薦大家開啟 Face ID quick login。"),
                        (.remote, "zh-HK-HiuMaanNeural", "如果 Face ID 連續失敗三次，記得要 smooth fallback 去輸入密碼，唔好彈死循環。"),
                        (.local, "zh-HK-WanLungNeural", "Noted with thanks，我畫埋個完整嘅 error recovery flow 俾 QA。")
                    ]),
                    ("hk09", "預約提醒推送與日曆同步", [
                        (.remote, "zh-HK-HiuMaanNeural", "產品想喺預約成功頁面加個 Add to Calendar button，減少病人 no-show rate。"),
                        (.local, "zh-HK-WanLungNeural", "可以呀，順便做個 push notification permission pre-prompt，解釋清楚係用嚟提佢覆診。"),
                        (.remote, "zh-HK-HiuMaanNeural", "好主意，呢個 pre-prompt 嘅 copy 記得簡短直接，唔好長篇大論。"),
                        (.local, "zh-HK-WanLungNeural", "收到，我整埋繁中同英文兩版文案聽朝放上去 review。")
                    ]),
                    ("hk10", "地圖定位權限與門店聚合", [
                        (.remote, "zh-HK-HiuMaanNeural", "中環同旺角診所太密集，map view 嘅 pin 全部疊埋一齊，user 好難撳中。"),
                        (.local, "zh-HK-WanLungNeural", "我會轉用 marker clustering，放大先拆開顯示，仲可以一撳直接彈出 clinic preview card。"),
                        (.remote, "zh-HK-HiuMaanNeural", "如果 user deny 咗 location permission 呢？記得俾個快捷入口手動揀地區。"),
                        (.local, "zh-HK-WanLungNeural", "冇問題，默認 fallback 去港九新界地區篩選，體驗唔會斷層。")
                    ]),
                    ("hk11", "雙端 UI 走查差異收斂", [
                        (.remote, "zh-HK-HiuMaanNeural", "啱啱做完 design QA，發現 Android 嘅 bottom sheet 圓角同 shadow 同 iOS 唔一致。"),
                        (.local, "zh-HK-WanLungNeural", "我啱啱都留意到，仲有 typography line-height 喺大字號模式有輕微 truncation。"),
                        (.remote, "zh-HK-HiuMaanNeural", "我開咗張 Jira ticket list 晒啲 visual bug，你得閒幫手 tag 吓 priority。"),
                        (.local, "zh-HK-WanLungNeural", "OK，我食完 lunch 即刻 triage 完，優先 fix 晒 P0 嗰幾項。")
                    ]),
                    ("hk12", "客服工單與截圖上傳體驗", [
                        (.remote, "zh-HK-HiuMaanNeural", "Support team 話用戶報障經常講唔清邊頁出錯，想喺 feedback modal 支援直接 attach screenshot。"),
                        (.local, "zh-HK-WanLungNeural", "收到，我可以做個 multi-image picker，最多傳三張圖，順手加個進度條同刪除制。"),
                        (.remote, "zh-HK-HiuMaanNeural", "記得 compress 咗先 upload，免得用戶用 4G 傳高清圖等到 timeout。"),
                        (.local, "zh-HK-WanLungNeural", "明白，我會同 backend 對齊最大 file size limit 同 error banner 文案。")
                    ])
                ]

                let playedKey = "MeetBrief.PlayedHKDemoIDs.v1"
                let played = Set(UserDefaults.standard.stringArray(forKey: playedKey) ?? [])
                let unplayed = builtInPool.filter { !played.contains($0.id) }
                let picked = (unplayed.isEmpty ? builtInPool : unplayed).randomElement() ?? builtInPool[0]
                var nextPlayed = unplayed.isEmpty ? [picked.id] : Array(played) + [picked.id]
                if nextPlayed.count > builtInPool.count { nextPlayed = [picked.id] }
                UserDefaults.standard.set(nextPlayed, forKey: playedKey)

                activeTitle = "粤英模拟 · \(picked.title)"
                activeLines = picked.lines
            }

            await MainActor.run {
                self.demoSourceTitle = activeTitle
                self.liveSegmentText = ""
            }

            let hkVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "zh-HK" }
            let simVoice = hkVoices.first(where: { $0.quality == .premium })
                ?? hkVoices.first(where: { $0.quality == .enhanced })
                ?? AVSpeechSynthesisVoice(language: "zh-HK")
                ?? AVSpeechSynthesisVoice(language: "zh-CN")
            var combinedMP3 = Data()

            for entry in activeLines {
                guard !Task.isCancelled else { break }
                let line = entry.text
                await MainActor.run {
                    if entry.role == .remote {
                        self.liveRemoteText = line
                        self.liveLocalText = ""
                    } else {
                        self.liveLocalText = line
                        self.liveRemoteText = ""
                    }
                }

                if let mp3 = try? await EdgeTTSClient.synthesize(text: line, voice: entry.voice, rate: "+0%"),
                   !mp3.isEmpty, !Task.isCancelled {
                    combinedMP3.append(mp3)
                    try? combinedMP3.write(to: demoMP3URL, options: .atomic)
                    await MainActor.run {
                        self.lastRecordingURL = demoMP3URL
                        self.refreshSavedFileSize()
                        self.demoPlayer?.stop()
                        if let p = try? AVAudioPlayer(data: mp3) {
                            p.isMeteringEnabled = true
                            p.prepareToPlay()
                            self.demoPlayer = p
                            p.play()
                        }
                    }
                    var waited = 0
                    while !Task.isCancelled && waited < 90 {
                        let playing = await MainActor.run { self.demoPlayer?.isPlaying ?? false }
                        if !playing { break }
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        waited += 1
                    }
                } else {
                    await MainActor.run {
                        self.demoSynthesizer.stopSpeaking(at: .immediate)
                        let utt = AVSpeechUtterance(string: line)
                        utt.voice = simVoice
                        utt.rate = 0.50
                        self.demoSynthesizer.speak(utt)
                    }
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    var waited = 0
                    while !Task.isCancelled && waited < 60 {
                        let stillSpeaking = await MainActor.run { self.demoSynthesizer.isSpeaking }
                        if !stillSpeaking { break }
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        waited += 1
                    }
                }

                guard !Task.isCancelled else { break }
                await MainActor.run {
                    self.appendTranscriptLine(role: entry.role, text: line)
                    self.liveRemoteText = ""
                    self.liveLocalText = ""
                    self.scanAndTranslateEnglish(in: line, speaker: entry.role.rawValue)
                    self.scheduleAutoReplyRefresh(immediate: entry.role == .remote)
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            waveTask.cancel()
            await MainActor.run {
                if self.isSimulating { self.stopRecording() }
            }
        }
    }

    private func fetchRandomOnlinePodcastClip(saveTo destURL: URL) async -> (feedName: String, title: String, url: String)? {
        let feeds: [(name: String, url: String)] = [
            ("BBC Business Daily", "https://podcasts.files.bbci.co.uk/p002vsxs.rss"),
            ("BBC Tech Life", "https://podcasts.files.bbci.co.uk/p002w6r2.rss"),
            ("BBC 6 Minute English", "https://podcasts.files.bbci.co.uk/p02pc9tn.rss"),
            ("BBC The English We Speak", "https://podcasts.files.bbci.co.uk/p02pc9zn.rss"),
            ("BBC Learning Vocabulary", "https://podcasts.files.bbci.co.uk/p02pc9xz.rss"),
            ("BBC Global News", "https://podcasts.files.bbci.co.uk/p02nq0gn.rss")
        ].shuffled()

        let playedSet = Set(loadPlayedDemoURLs())

        for feed in feeds {
            guard let feedURL = URL(string: feed.url) else { continue }
            var req = URLRequest(url: feedURL)
            req.timeoutInterval = 8
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let xml = String(data: data, encoding: .utf8) else {
                continue
            }

            // 优先匹配 BBC 的 HTTPS 安全直链 <ppg:enclosureSecure>，否则回退 <enclosure> 并强制升级 HTTPS（防止 macOS ATS 拦截 http://）
            guard let secureRegex = try? NSRegularExpression(pattern: "<ppg:enclosureSecure[^>]+url=\"([^\"]+\\.mp3[^\"]*)\"", options: [.caseInsensitive]),
                  let encRegex = try? NSRegularExpression(pattern: "<enclosure[^>]+url=\"([^\"]+\\.mp3[^\"]*)\"", options: [.caseInsensitive]),
                  let titleRegex = try? NSRegularExpression(pattern: "<title>(?:<!\\[CDATA\\[)?([^<]+?)(?:\\]\\]>)?<\\/title>", options: [.caseInsensitive]) else {
                continue
            }

            let ns = xml as NSString
            let fullRange = NSRange(location: 0, length: ns.length)
            var matches = secureRegex.matches(in: xml, range: fullRange)
            if matches.isEmpty {
                matches = encRegex.matches(in: xml, range: fullRange)
            }

            var candidates: [(title: String, url: String)] = []
            for m in matches.prefix(35) {
                var mp3URL = ns.substring(with: m.range(at: 1))
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "/proto/http/", with: "/proto/https/")
                if mp3URL.hasPrefix("http://") {
                    mp3URL = "https://" + mp3URL.dropFirst("http://".count)
                }
                let lookbackStart = max(0, m.range.location - 1200)
                let subRange = NSRange(location: lookbackStart, length: m.range.location - lookbackStart)
                var epTitle = feed.name
                if let tm = titleRegex.matches(in: xml, range: subRange).last {
                    epTitle = ns.substring(with: tm.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                candidates.append((epTitle, mp3URL))
            }

            let unplayed = candidates.filter { !playedSet.contains($0.url) }
            guard let picked = (unplayed.isEmpty ? candidates : unplayed).randomElement(),
                  let audioURL = URL(string: picked.url) else {
                continue
            }

            var audioReq = URLRequest(url: audioURL)
            audioReq.timeoutInterval = 10
            // 拉取前 ~420KB（64kbps 单声道约 50 秒真实广播音频），秒级下载且完整可播
            audioReq.setValue("bytes=0-420000", forHTTPHeaderField: "Range")
            if let (audioData, audioResp) = try? await URLSession.shared.data(for: audioReq),
               let aHttp = audioResp as? HTTPURLResponse, (200...299).contains(aHttp.statusCode),
               audioData.count > 24_000 {
                do {
                    try audioData.write(to: destURL, options: .atomic)
                    recordPlayedDemoURL(picked.url)
                    return (feed.name, picked.title, picked.url)
                } catch {
                    continue
                }
            }
        }
        return nil
    }

    func startRecording(vocabItems: [VocabItem], settings: AISettings, meetingContext: String = "") async {
        errorMessage = nil
        statusNote = nil
        highAccuracyState = .idle
        demoSourceTitle = ""
        lastRecordingSizeLabel = nil
        hasSavedCurrentSession = false
        lastSessionWasSimulation = false
        bookmarks.removeAll()
        cachedSettings = settings
        cachedVocabSnapshot = vocabItems
        let projectCtx = AppRuntime.shared.memoryStore.projectContextPrompt(
            projectID: selectedProjectID,
            followUpItems: AppRuntime.shared.followUpStore.items
        )
        cachedProjectContext = projectCtx
        cachedMeetingContext = [projectCtx, meetingContext].filter { !$0.isEmpty }.joined(separator: "\n")
        seenEnglishPhrases.removeAll()
        lastAutoReplyLength = 0
        liveSegmentText = ""
        liveRemoteText = ""
        liveLocalText = ""

        var micGranted = true
        if source == .microphone || source == .both {
            micGranted = await AVCaptureDevice.requestAccess(for: .audio)
            if !micGranted && source == .microphone {
                errorMessage = "未获得麦克风权限，点右侧打开「隐私与安全性 → 麦克风」勾选 MeetBrief。"
                return
            }
        }

        let speechAllowed = await requestSpeechPermission()
        let outURL = makeRecordingFileURL()
        lastRecordingURL = outURL

        var merged = Set(Self.baseHKTechHints)
        for item in vocabItems where item.term.count <= 32 {
            merged.insert(item.term)
        }
        if let pid = selectedProjectID,
           let proj = AppRuntime.shared.memoryStore.projects.first(where: { $0.id == pid }) {
            for g in proj.glossary where g.term.count <= 40 {
                merged.insert(g.term)
            }
        }
        activeContextualStrings = Array(merged)
        let locale = Locale(identifier: language.localeIdentifier)
        activeRecognizer = SFSpeechRecognizer(locale: locale)
        speechErrorCount = 0
        lastSpeakerSwitchAt = Date()

        if speechAllowed {
            shouldKeepTranscribing = true
            let initialRole: SpeakerRole = (source == .microphone) ? .local : .remote
            activeSpeechRole = initialRole
            speechFeeder.setActiveRole(initialRole)
            startSpeechSession(for: initialRole)
        } else {
            errorMessage = "未获得语音识别权限：仍会保留录音文件，但不会实时转文字。"
        }

        do {
            switch source {
            case .both:
                try await startDualCapture(outputURL: outURL, includeMic: micGranted)
                if !micGranted {
                    errorMessage = "麦克风未授权，当前仅录制对方声音（可在「隐私与安全性 → 麦克风」勾选 MeetBrief）。"
                }
            case .microphone:
                try startMicrophoneCapture(outputURL: outURL)
            case .systemAudio:
                try await startSystemAudioCapture(outputURL: outURL)
            }

            isRecording = true
            isSimulating = false
            elapsedSeconds = 0
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.elapsedSeconds += 1
                }
            }
        } catch {
            stopRecording()
            try? FileManager.default.removeItem(at: outURL)
            lastRecordingURL = nil
            lastRecordingSizeLabel = nil
            elapsedSeconds = 0
            if source == .systemAudio || source == .both {
                errorMessage = "系统音频录制未授权：点右侧「权限设置」开启 MeetBrief，重启应用后再试（也可先点「模拟测试」）。"
            } else {
                errorMessage = "启动录音失败：\(error.localizedDescription)"
            }
        }
    }

    func stopRecording() {
        let hasContent = !fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shouldAutoRetranscribe = elapsedSeconds >= 2 || hasContent
        isRecording = false
        isSimulating = false
        shouldKeepTranscribing = false
        simulationTask?.cancel()
        simulationTask = nil
        demoRecognitionTask?.cancel()
        demoRecognitionTask = nil
        demoPlayer?.stop()
        demoPlayer = nil
        demoSynthesizer.stopSpeaking(at: .immediate)
        meter.reset()
        timer?.invalidate()
        timer = nil
        debounceTask?.cancel()
        debounceTask = nil
        autoReplyTask?.cancel()
        autoReplyTask = nil
        liveFullTranslateTask?.cancel()
        liveFullTranslateTask = nil
        liveTranslationText = ""
        lastLiveTranslatedCount = 0
        activeSilenceTask?.cancel()
        activeSilenceTask = nil
        speechRestartTask?.cancel()
        speechRestartTask = nil

        let remChunk = liveRemoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remChunk.isEmpty {
            appendTranscriptLine(role: .remote, text: remChunk)
            liveRemoteText = ""
            if liveTranslateEnabled {
                scanAndTranslateEnglish(in: remChunk, speaker: SpeakerRole.remote.rawValue)
            }
        }
        let locChunk = liveLocalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !locChunk.isEmpty {
            appendTranscriptLine(role: .local, text: locChunk)
            liveLocalText = ""
            if liveTranslateEnabled {
                scanAndTranslateEnglish(in: locChunk, speaker: SpeakerRole.local.rawValue)
            }
        }
        liveSegmentText = ""

        speechFeeder.setRequest(nil)
        activeRecognitionRequest?.endAudio()
        activeRecognitionTask?.cancel()
        activeRecognitionRequest = nil
        activeRecognitionTask = nil
        speechErrorCount = 0
        streamDelegate = nil

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        audioFile = nil

        let mixerRef = dualMixer
        dualMixer = nil

        if let stream = scStream {
            let outputRef = streamOutput
            let qRef = captureQueue
            let recordedURL = lastRecordingURL
            Task {
                try? await stream.stopCapture()
                qRef?.sync {
                    outputRef?.closeFile()
                }
                mixerRef?.close()
                await MainActor.run {
                    self.refreshSavedFileSize()
                    if let wavURL = recordedURL {
                        self.compressWavToM4AIfNeeded(wavURL: wavURL, autoRetranscribeAfter: shouldAutoRetranscribe)
                    } else if shouldAutoRetranscribe {
                        self.triggerAutoRetranscribeIfEligible()
                    }
                }
            }
            scStream = nil
            streamOutput = nil
            captureQueue = nil
        } else {
            mixerRef?.close()
            refreshSavedFileSize()
            if let wavURL = lastRecordingURL {
                compressWavToM4AIfNeeded(wavURL: wavURL, autoRetranscribeAfter: shouldAutoRetranscribe)
            } else if shouldAutoRetranscribe {
                triggerAutoRetranscribeIfEligible()
            }
        }
    }

    /// 录音结束后后台无损/高质量转为 .m4a，完成后自动调用当前 API（或本地 Whisper）做高精度重写
    private func compressWavToM4AIfNeeded(wavURL: URL, autoRetranscribeAfter: Bool) {
        guard wavURL.pathExtension.lowercased() == "wav",
              FileManager.default.fileExists(atPath: wavURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: wavURL.path),
              let size = attrs[.size] as? Int64, size > 8_192 else {
            if autoRetranscribeAfter {
                triggerAutoRetranscribeIfEligible()
            }
            return
        }
        let m4aURL = wavURL.deletingPathExtension().appendingPathExtension("m4a")
        isCompressingAudio = true
        let asset = AVURLAsset(url: wavURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            isCompressingAudio = false
            if autoRetranscribeAfter {
                triggerAutoRetranscribeIfEligible()
            }
            return
        }
        exporter.outputURL = m4aURL
        exporter.outputFileType = .m4a
        exporter.shouldOptimizeForNetworkUse = true
        exporter.exportAsynchronously { [weak self] in
            let completed = (exporter.status == .completed)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isCompressingAudio = false
                if completed,
                   FileManager.default.fileExists(atPath: m4aURL.path) {
                    try? FileManager.default.removeItem(at: wavURL)
                    if self.lastRecordingURL == wavURL {
                        self.lastRecordingURL = m4aURL
                        self.refreshSavedFileSize()
                    }
                    AppRuntime.shared.memoryStore.updateRecordingPath(from: wavURL.path, to: m4aURL.path)
                    let hasText = !self.fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if autoRetranscribeAfter && AIService.canAutoRetranscribeAudio(settings: self.cachedSettings, hasTranscript: hasText) {
                        self.triggerAutoRetranscribeIfEligible()
                    } else {
                        self.statusNote = "录音已自动压缩为 .m4a"
                        Task { [weak self] in
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            await MainActor.run {
                                if self?.statusNote == "录音已自动压缩为 .m4a" { self?.statusNote = nil }
                            }
                        }
                    }
                } else if autoRetranscribeAfter {
                    self.triggerAutoRetranscribeIfEligible()
                }
            }
        }
    }

    private func triggerAutoRetranscribeIfEligible() {
        guard !isRecording, !isRetranscribing else { return }
        let hasText = !fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAudio: Bool = {
            guard let url = lastRecordingURL,
                  FileManager.default.fileExists(atPath: url.path),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int64 else { return false }
            return size > 8_192
        }()
        guard hasText || hasAudio else { return }
        guard AIService.canAutoRetranscribeAudio(settings: cachedSettings, hasTranscript: hasText) else { return }
        retranscribeLastRecordingHighAccuracy(settings: cachedSettings, silentOnFailure: true)
    }

    /// 导入本地音频文件（.m4a / .wav / .mp3 / .caf）进行离线或高精度转写
    func importLocalAudioFile(url: URL, vocabItems: [VocabItem], settings: AISettings) {
        if isRecording { stopRecording() }
        errorMessage = nil
        highAccuracyState = .idle
        isImportingAudio = true
        statusNote = "正在导入并转写 \(url.lastPathComponent)..."
        cachedSettings = settings
        cachedVocabSnapshot = vocabItems
        let projectCtx = AppRuntime.shared.memoryStore.projectContextPrompt(
            projectID: selectedProjectID,
            followUpItems: AppRuntime.shared.followUpStore.items
        )
        cachedProjectContext = projectCtx
        cachedMeetingContext = projectCtx
        hasSavedCurrentSession = false
        lastSessionWasSimulation = false
        bookmarks.removeAll()
        seenEnglishPhrases.removeAll()

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let destURL = recordingsDirectoryURL.appendingPathComponent("Imported_\(fmt.string(from: Date())).\(ext)")

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                try FileManager.default.copyItem(at: url, to: destURL)
                await MainActor.run {
                    self.lastRecordingURL = destURL
                    self.refreshSavedFileSize()
                    self.demoSourceTitle = "导入音频 · \(url.lastPathComponent)"
                }

                // 优先使用 Gemini 原生音频理解（若已配置 Gemini Key），否则使用系统原生 SFSpeechURLRecognitionRequest
                let usedHighAccuracy = (settings.provider == .gemini && settings.isConfigured)
                let transcribed: String
                if usedHighAccuracy {
                    transcribed = try await AIService.transcribeAudioHighAccuracy(
                        fileURL: destURL,
                        languageHint: self.language.rawValue,
                        projectContext: projectCtx,
                        settings: settings
                    )
                } else {
                    transcribed = try await self.transcribeFileWithAppleSpeech(fileURL: destURL)
                }

                await MainActor.run {
                    self.transcriptText = transcribed
                    self.fullTranslationText = ""
                    self.liveSegmentText = ""
                    self.isImportingAudio = false
                    self.statusNote = "导入音频转写完成"
                    if usedHighAccuracy {
                        self.highAccuracyState = .completed(engine: settings.provider.rawValue, time: self.currentTimeLabel())
                    } else {
                        self.highAccuracyState = .idle
                    }
                    if self.liveTranslateEnabled {
                        self.scanAndTranslateEnglish(in: transcribed, speaker: "音频")
                    }
                    if self.liveFullTranslateEnabled {
                        self.retranslateFullTranscript(settings: settings)
                    }
                }
            } catch {
                await MainActor.run {
                    self.isImportingAudio = false
                    self.statusNote = nil
                    self.errorMessage = "导入转写失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func transcribeFileWithAppleSpeech(fileURL: URL) async throws -> String {
        let allowed = await requestSpeechPermission()
        guard allowed else {
            throw AIServiceError.custom("未获得语音识别权限，请在「系统设置 → 隐私与安全性 → 语音识别」勾选 MeetBrief。")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.localeIdentifier)),
              recognizer.isAvailable else {
            throw AIServiceError.custom("当前系统不支持「\(language.rawValue)」离线文件转写，请切换识别语言或配置 Gemini Key。")
        }
        let req = SFSpeechURLRecognitionRequest(url: fileURL)
        req.shouldReportPartialResults = false
        if #available(macOS 13.0, *) { req.addsPunctuation = true }
        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: req) { result, error in
                guard !resumed else { return }
                if let err = error {
                    resumed = true
                    continuation.resume(throwing: err)
                } else if let res = result, res.isFinal {
                    resumed = true
                    continuation.resume(returning: res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
    }

    /// 会后自动高精度重写/重转写（自动适配 Gemini 音频 / 本地 Whisper / 当前已配置的任意大模型 API）
    func retranscribeLastRecordingHighAccuracy(settings: AISettings, silentOnFailure: Bool = false) {
        let existing = fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let audioURL = lastRecordingURL
        let hasAudio = audioURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        guard hasAudio || !existing.isEmpty else {
            if !silentOnFailure { errorMessage = "当前没有可重写的录音或转写内容。" }
            return
        }
        if !silentOnFailure { errorMessage = nil }
        isRetranscribing = true
        let engineLabel = settings.isConfigured ? settings.provider.rawValue : "演示模式"
        highAccuracyState = .running(engine: engineLabel)
        statusNote = nil
        cachedSettings = settings
        let projectCtx = AppRuntime.shared.memoryStore.projectContextPrompt(
            projectID: selectedProjectID,
            followUpItems: AppRuntime.shared.followUpStore.items
        )
        cachedProjectContext = projectCtx

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let text = try await AIService.transcribeAudioHighAccuracy(
                    fileURL: hasAudio ? audioURL : nil,
                    existingTranscript: existing,
                    languageHint: self.language.rawValue,
                    projectContext: projectCtx,
                    settings: settings
                )
                await MainActor.run {
                    guard !self.isRecording else { return }
                    self.transcriptText = text
                    self.fullTranslationText = ""
                    self.isRetranscribing = false
                    self.highAccuracyState = .completed(engine: engineLabel, time: self.currentTimeLabel())
                    if self.liveTranslateEnabled {
                        self.scanAndTranslateEnglish(in: text, speaker: "高精度")
                    }
                    if self.liveFullTranslateEnabled {
                        self.retranslateFullTranscript(settings: settings)
                    }
                }
            } catch {
                await MainActor.run {
                    self.isRetranscribing = false
                    self.highAccuracyState = .failed(reason: error.localizedDescription)
                    if !silentOnFailure {
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    func clearTranscript() {
        transcriptText = ""
        fullTranslationText = ""
        hasSavedCurrentSession = false
        lastSessionWasSimulation = false
        lastRecordingURL = nil
        lastRecordingSizeLabel = nil
        elapsedSeconds = 0
        bookmarks.removeAll()
        highAccuracyState = .idle
        statusNote = nil
        liveTranslationText = ""
        liveSegmentText = ""
        liveRemoteText = ""
        liveLocalText = ""
        demoSourceTitle = ""
        lastLiveTranslatedCount = 0
        liveFullTranslateTask?.cancel()
        liveFullTranslateTask = nil
        liveHits.removeAll()
        pendingHits.removeAll()
        hoveredEnglishTerm = nil
        seenEnglishPhrases.removeAll()
        autoReplies.removeAll()
        lastAutoReplyLength = 0
    }

    func retranslateFullTranscript(settings: AISettings) {
        let sourceText = fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else { return }
        cachedSettings = settings
        let projCtx = AppRuntime.shared.memoryStore.projectContextPrompt(
            projectID: selectedProjectID,
            followUpItems: AppRuntime.shared.followUpStore.items
        )
        cachedProjectContext = projCtx
        liveFullTranslateTask?.cancel()
        liveTranslationText = ""
        isTranslatingFull = true
        Task { [weak self] in
            do {
                let translated = try await AIService.translateTranscriptChunk(sourceText, projectContext: projCtx, settings: settings)
                await MainActor.run {
                    guard let self = self else { return }
                    if !translated.isEmpty {
                        self.fullTranslationText = translated
                    }
                    self.isTranslatingFull = false
                }
            } catch {
                await MainActor.run {
                    self?.isTranslatingFull = false
                }
            }
        }
    }

    private func appendTranscriptLine(role: SpeakerRole, text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let stamp = formattedDuration
        let line = "[\(stamp)] [\(role.rawValue)] \(cleaned)"
        transcriptText = transcriptText.isEmpty ? line : (transcriptText + "\n" + line)
        translateCommittedLine(line)
    }

    private func translateCommittedLine(_ line: String) {
        guard liveFullTranslateEnabled else { return }
        let currentSettings = cachedSettings
        let projCtx = cachedProjectContext
        isTranslatingFull = true
        Task { [weak self] in
            do {
                let translated = try await AIService.translateTranscriptChunk(line, projectContext: projCtx, settings: currentSettings)
                await MainActor.run {
                    guard let self = self else { return }
                    if !translated.isEmpty {
                        self.fullTranslationText = self.fullTranslationText.isEmpty
                            ? translated
                            : (self.fullTranslationText + "\n" + translated)
                    }
                    self.isTranslatingFull = false
                }
            } catch {
                await MainActor.run {
                    self?.isTranslatingFull = false
                }
            }
        }
    }

    private func scheduleLiveFullTranslation(for text: String, role: SpeakerRole) {
        guard liveFullTranslateEnabled else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 16 else { return }
        if abs(trimmed.count - lastLiveTranslatedCount) < 24 && !liveTranslationText.isEmpty { return }
        liveFullTranslateTask?.cancel()
        liveFullTranslateTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            guard let self = self else { return }
            let (currentSettings, projCtx) = await MainActor.run { () -> (AISettings, String) in
                self.lastLiveTranslatedCount = trimmed.count
                self.isTranslatingFull = true
                return (self.cachedSettings, self.cachedProjectContext)
            }
            let tagged = "[\(role.rawValue)] \(trimmed)"
            do {
                let translated = try await AIService.translateTranscriptChunk(tagged, projectContext: projCtx, settings: currentSettings)
                await MainActor.run {
                    if !Task.isCancelled && !translated.isEmpty {
                        self.liveTranslationText = translated
                    }
                    self.isTranslatingFull = false
                }
            } catch {
                await MainActor.run {
                    self.isTranslatingFull = false
                }
            }
        }
    }

    private func refreshSavedFileSize() {
        guard let url = lastRecordingURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? Int64, bytes > 0 else {
            lastRecordingSizeLabel = nil
            return
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        lastRecordingSizeLabel = formatter.string(fromByteCount: bytes)
    }

    // MARK: - Live English Phrase Detection & Low-Token Incremental Translation

    private func scheduleDebouncedEnglishScan(for text: String, speaker: String) {
        guard liveTranslateEnabled else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.scanAndTranslateEnglish(in: text, speaker: speaker)
            }
        }
    }

    func scheduleAutoReplyRefresh(immediate: Bool = false) {
        guard autoReplyEnabled else { return }
        autoReplyTask?.cancel()
        autoReplyTask = Task { [weak self] in
            let delay: UInt64 = immediate ? 300_000_000 : 3_200_000_000
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await self?.refreshAutoRepliesNow(force: immediate)
        }
    }

    private func refreshAutoRepliesNow(force: Bool) async {
        guard autoReplyEnabled else { return }
        let snapshot = fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard snapshot.count >= 10 else { return }
        if !force && abs(snapshot.count - lastAutoReplyLength) < 16 { return }
        lastAutoReplyLength = snapshot.count
        isRefreshingAutoReplies = true
        let currentSettings = cachedSettings
        let ctx = cachedMeetingContext
        do {
            let replies = try await AIService.suggestAutoReplies(transcript: snapshot, meetingContext: ctx, settings: currentSettings)
            if !replies.isEmpty {
                self.autoReplies = replies
            }
        } catch {
        }
        isRefreshingAutoReplies = false
    }

    func scanAndTranslateEnglish(in text: String, speaker: String = "") {
        guard liveTranslateEnabled else { return }
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let phrases = extractEnglishPhrases(from: sentence)
        for phrase in phrases {
            let key = phrase.lowercased()
            guard !seenEnglishPhrases.contains(key) else { continue }
            seenEnglishPhrases.insert(key)

            let nowLabel = currentTimeLabel()

            // 1. 优先查本地词库（0 Token 秒出）
            if let localMatch = cachedVocabSnapshot.first(where: {
                let t = $0.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return t == key || (key.count >= 4 && t.contains(key))
            }) {
                let hit = LiveEnglishHit(
                    english: phrase,
                    chinese: localMatch.plainMeaning,
                    phonetic: localMatch.phonetic,
                    note: "命中你的词库（\(localMatch.sourceTag)）",
                    sourceSentence: sentence,
                    speaker: speaker,
                    fromLocalVocab: true,
                    timeLabel: nowLabel
                )
                appendLiveHit(hit)
                continue
            }

            // 2. 词库没有的新英文词/短句，才发一次极简增量翻译请求
            let currentSettings = cachedSettings
            liveTranslatingCount += 1
            Task {
                do {
                    let res = try await AIService.quickTranslate(phrase, directionHint: "英译中", settings: currentSettings)
                    await MainActor.run {
                        self.liveTranslatingCount = max(0, self.liveTranslatingCount - 1)
                        let hit = LiveEnglishHit(
                            english: phrase,
                            chinese: res.translatedText,
                            phonetic: res.phonetic,
                            note: res.usageNote,
                            sourceSentence: sentence,
                            speaker: speaker,
                            fromLocalVocab: false,
                            timeLabel: nowLabel
                        )
                        self.appendLiveHit(hit)
                    }
                } catch {
                    await MainActor.run {
                        self.liveTranslatingCount = max(0, self.liveTranslatingCount - 1)
                    }
                }
            }
        }
    }

    private func appendLiveHit(_ hit: LiveEnglishHit) {
        if hoveredEnglishTerm != nil {
            pendingHits.insert(hit, at: 0)
        } else {
            liveHits.insert(hit, at: 0)
        }
    }

    func selectEnglishTerm(_ term: String?) {
        if let t = term, hoveredEnglishTerm?.lowercased() == t.lowercased() {
            hoveredEnglishTerm = nil
            flushPendingHits()
        } else {
            hoveredEnglishTerm = term
            if term == nil {
                flushPendingHits()
            }
        }
    }

    func flushPendingHits() {
        guard !pendingHits.isEmpty else { return }
        liveHits.insert(contentsOf: pendingHits, at: 0)
        pendingHits.removeAll()
    }

    private func extractEnglishPhrases(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "[A-Za-z][A-Za-z0-9'\\-/ ]{1,60}[A-Za-z0-9]|[A-Za-z]{2,}", options: []) else {
            return []
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var results: [String] = []
        for m in matches {
            let raw = ns.substring(with: m.range).trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = raw.lowercased()
            if raw.count < 2 || Self.stopWords.contains(lower) { continue }
            results.append(raw)
        }
        return results
    }

    private func currentTimeLabel() -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        return fmt.string(from: Date())
    }

    // MARK: - Dual-Channel Speech Recognition (硬件分离 [对方] vs [我])

    private func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    private func startSpeechSession(for role: SpeakerRole) {
        guard let recognizer = activeRecognizer else {
            errorMessage = "当前系统不支持「\(language.rawValue)」语音识别，请切换识别语言后重试。"
            return
        }
        guard recognizer.isAvailable else {
            errorMessage = "「\(language.rawValue)」语音识别暂不可用：请确认已开启「系统设置 → 键盘 → 听写」并保持网络畅通，或切换识别语言重试。"
            return
        }

        activeSilenceTask?.cancel()
        speechRestartTask?.cancel()
        speechFeeder.setRequest(nil)
        activeRecognitionRequest?.endAudio()
        activeRecognitionTask?.cancel()
        activeRecognitionRequest = nil
        activeRecognitionTask = nil

        activeSpeechRole = role
        speechFeeder.setActiveRole(role)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = activeContextualStrings
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }

        if self.transcriptText.isEmpty && self.liveRemoteText.isEmpty && self.liveLocalText.isEmpty {
            self.liveSegmentText = "正在监听音频（\(self.language.rawValue)）..."
        }

        self.activeRecognitionRequest = request
        self.speechFeeder.setRequest(request)

        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self = self else { return }
                guard self.activeRecognitionRequest === request else { return }

                if let result = result {
                    self.speechErrorCount = 0
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty && (self.liveSegmentText.hasPrefix("正在监听") || self.liveSegmentText.hasPrefix("识别提示")) {
                        self.liveSegmentText = ""
                    }
                    if result.isFinal {
                        self.commitChannel(role: role, text: text, restart: true)
                    } else if !text.isEmpty {
                        if role == .remote {
                            self.liveRemoteText = text
                        } else {
                            self.liveLocalText = text
                        }
                        self.scheduleDebouncedEnglishScan(for: text, speaker: role.rawValue)
                        self.scheduleLiveFullTranslation(for: text, role: role)
                        if text.count >= 120 {
                            self.commitChannel(role: role, text: text, restart: true)
                        } else {
                            self.scheduleSilenceCommit(for: role)
                        }
                    }
                } else if let err = error {
                    let pending = (role == .remote) ? self.liveRemoteText : self.liveLocalText
                    self.commitChannel(role: role, text: pending, restart: false)

                    let nsErr = err as NSError
                    // 1110 = 无语音超时，203 = 重试，216/301 = 主动取消，属正常会话轮转
                    let isCancel = [216, 301].contains(nsErr.code)
                    let isBenign = [203, 216, 301, 1110].contains(nsErr.code)
                    if !isCancel && self.transcriptText.isEmpty && self.liveRemoteText.isEmpty && self.liveLocalText.isEmpty {
                        self.liveSegmentText = "识别提示(\(role.rawValue) #\(nsErr.code))：\(nsErr.localizedDescription)"
                    }
                    if !isBenign {
                        self.speechErrorCount += 1
                        if self.speechErrorCount >= 2 {
                            self.errorMessage = "语音识别中断（#\(nsErr.code) \(nsErr.localizedDescription)）：请确认「系统设置 → 键盘 → 听写」已开启，或尝试切换识别语言。"
                        }
                    }

                    if self.shouldKeepTranscribing && self.isRecording {
                        let delayNs: UInt64 = isBenign ? 220_000_000 : 1_000_000_000
                        self.scheduleSpeechRestart(for: self.activeSpeechRole, delayNs: delayNs)
                    }
                }
            }
        }

        self.activeRecognitionTask = task
    }

    private func scheduleSpeechRestart(for role: SpeakerRole, delayNs: UInt64 = 180_000_000) {
        speechRestartTask?.cancel()
        speechRestartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self = self, self.shouldKeepTranscribing && self.isRecording else { return }
                self.startSpeechSession(for: role)
            }
        }
    }

    private func switchActiveSpeakerIfNeeded(to targetRole: SpeakerRole) {
        guard source == .both, isRecording, shouldKeepTranscribing, targetRole != activeSpeechRole else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSpeakerSwitchAt) >= 1.8 else { return }
        lastSpeakerSwitchAt = now
        let oldRole = activeSpeechRole
        activeSpeechRole = targetRole
        speechFeeder.setActiveRole(targetRole)
        let pending = (oldRole == .remote) ? liveRemoteText : liveLocalText
        commitChannel(role: oldRole, text: pending, restart: false)
        scheduleSpeechRestart(for: targetRole, delayNs: 180_000_000)
    }

    private func scheduleSilenceCommit(for role: SpeakerRole) {
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self = self, self.isRecording && self.shouldKeepTranscribing else { return }
                let pending = (role == .remote) ? self.liveRemoteText : self.liveLocalText
                guard !pending.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.commitChannel(role: role, text: pending, restart: true)
            }
        }
        activeSilenceTask?.cancel()
        activeSilenceTask = task
    }

    private func commitChannel(role: SpeakerRole, text: String, restart: Bool) {
        activeSilenceTask?.cancel()
        activeSilenceTask = nil
        if role == .remote {
            liveRemoteText = ""
        } else {
            liveLocalText = ""
        }

        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            appendTranscriptLine(role: role, text: cleaned)
            scanAndTranslateEnglish(in: cleaned, speaker: role.rawValue)
            if role == .remote {
                scheduleAutoReplyRefresh(immediate: false)
            }
        }

        if restart && shouldKeepTranscribing && isRecording {
            speechFeeder.setRequest(nil)
            activeRecognitionRequest?.endAudio()
            activeRecognitionTask?.cancel()
            activeRecognitionRequest = nil
            activeRecognitionTask = nil
            scheduleSpeechRestart(for: activeSpeechRole, delayNs: 180_000_000)
        }
    }

    // MARK: - Microphone Capture (仅 [我])

    private func startMicrophoneCapture(outputURL: URL) throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        let file = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        self.audioFile = file

        let feeder = speechFeeder
        let meterRef = meter
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            try? file.write(from: buffer)
            feeder.append(buffer, for: .local)
            meterRef.push(Self.computeNormalizedRMS(from: buffer))
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
    }

    // MARK: - Dual Capture (单路识别自动切换 [对方]/[我] + 实时混音归档)

    private func startDualCapture(outputURL: URL, includeMic: Bool) async throws {
        let meterRef = meter
        let mixer = try DualAudioMixer(outputURL: outputURL) { mixedBuffer in
            meterRef.push(Self.computeNormalizedRMS(from: mixedBuffer))
        }
        self.dualMixer = mixer

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw NSError(domain: "MeetBrief", code: -1, userInfo: [NSLocalizedDescriptionKey: "未找到可用显示器，请检查「屏幕与系统音频录制」权限。"])
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 2)

        let delegate = StreamErrorDelegate { [weak self] err in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRecording else { return }
                self.errorMessage = "系统音频采集已停止：\(err.localizedDescription)"
            }
        }
        self.streamDelegate = delegate

        let stream = SCStream(filter: filter, configuration: config, delegate: delegate)
        let feeder = speechFeeder
        let output = AudioStreamOutput(outputURL: nil) { [weak self] pcmBuffer in
            feeder.append(pcmBuffer, for: .remote)
            if let dominant = feeder.dominantRoleIfChanged(buffer: pcmBuffer, role: .remote) {
                Task { @MainActor [weak self] in
                    self?.switchActiveSpeakerIfNeeded(to: dominant)
                }
            }
            mixer.ingestSystem(pcmBuffer)
        }

        let queue = DispatchQueue(label: "com.local.MeetBrief.audioCapture")
        try? stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()

        self.streamOutput = output
        self.captureQueue = queue
        self.scStream = stream

        if includeMic {
            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                feeder.append(buffer, for: .local)
                if let dominant = feeder.dominantRoleIfChanged(buffer: buffer, role: .local) {
                    Task { @MainActor [weak self] in
                        self?.switchActiveSpeakerIfNeeded(to: dominant)
                    }
                }
                mixer.ingestMic(buffer)
            }
            engine.prepare()
            try? engine.start()
            self.audioEngine = engine
        }
    }

    // MARK: - System Audio Capture (仅 [对方])

    private func startSystemAudioCapture(outputURL: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let display = content.displays.first else {
            throw NSError(domain: "MeetBrief", code: -1, userInfo: [NSLocalizedDescriptionKey: "未找到可用显示器，请检查「屏幕与系统音频录制」权限。"])
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 2)

        let delegate = StreamErrorDelegate { [weak self] err in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRecording else { return }
                self.errorMessage = "系统音频采集已停止：\(err.localizedDescription)"
            }
        }
        self.streamDelegate = delegate

        let stream = SCStream(filter: filter, configuration: config, delegate: delegate)
        let feeder = speechFeeder
        let meterRef = meter
        let output = AudioStreamOutput(outputURL: outputURL) { pcmBuffer in
            feeder.append(pcmBuffer, for: .remote)
            meterRef.push(Self.computeNormalizedRMS(from: pcmBuffer))
        }

        let queue = DispatchQueue(label: "com.local.MeetBrief.audioCapture")
        try? stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()

        self.streamOutput = output
        self.captureQueue = queue
        self.scStream = stream
    }

    private func pushAudioLevel(_ level: CGFloat) {
        guard isRecording else { return }
        meter.push(level)
    }

    private nonisolated static func computeNormalizedRMS(from buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let channelData = buffer.floatChannelData else { return 0.08 }
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0.08 }
        let samples = channelData[0]
        var sum: Float = 0
        let strideStep = max(1, frameLength / 128)
        var count = 0
        var i = 0
        while i < frameLength {
            let s = samples[i]
            sum += s * s
            count += 1
            i += strideStep
        }
        let rms = sqrt(sum / Float(max(1, count)))
        return CGFloat(min(1.0, max(0.06, rms * 6.5)))
    }

    private func makeRecordingFileURL() -> URL {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        return recordingsDirectoryURL.appendingPathComponent("Meeting_\(fmt.string(from: Date())).wav")
    }
}

private final class DualAudioMixer {
    private let queue = DispatchQueue(label: "com.local.MeetBrief.dualMixer")
    private let targetFormat: AVAudioFormat
    private var audioFile: AVAudioFile?
    private let onMixedBuffer: (AVAudioPCMBuffer) -> Void
    private var micFIFO: [Float] = []
    private var micConverter: AVAudioConverter?
    private var micInputFormat: AVAudioFormat?
    private var sysConverter: AVAudioConverter?
    private var sysInputFormat: AVAudioFormat?

    init(outputURL: URL, onMixedBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) else {
            throw NSError(domain: "MeetBrief", code: -2, userInfo: [NSLocalizedDescriptionKey: "无法初始化混音音频格式"])
        }
        self.targetFormat = fmt
        self.audioFile = try AVAudioFile(forWriting: outputURL, settings: fmt.settings)
        self.onMixedBuffer = onMixedBuffer
    }

    func ingestMic(_ buffer: AVAudioPCMBuffer) {
        queue.async {
            guard let samples = self.convertToMono48k(buffer, converter: &self.micConverter, cachedFormat: &self.micInputFormat) else { return }
            self.micFIFO.append(contentsOf: samples)
            let maxCap = 48_000
            if self.micFIFO.count > maxCap {
                self.micFIFO.removeFirst(self.micFIFO.count - maxCap)
            }
        }
    }

    func ingestSystem(_ buffer: AVAudioPCMBuffer) {
        queue.async {
            guard let sysSamples = self.convertToMono48k(buffer, converter: &self.sysConverter, cachedFormat: &self.sysInputFormat),
                  !sysSamples.isEmpty else { return }

            let count = sysSamples.count
            let takeMic = min(count, self.micFIFO.count)
            var micChunk: [Float] = []
            if takeMic > 0 {
                micChunk = Array(self.micFIFO.prefix(takeMic))
                self.micFIFO.removeFirst(takeMic)
            }

            guard let outBuf = AVAudioPCMBuffer(pcmFormat: self.targetFormat, frameCapacity: AVAudioFrameCount(count)),
                  let outData = outBuf.floatChannelData?[0] else { return }
            outBuf.frameLength = AVAudioFrameCount(count)

            for i in 0..<count {
                let m = i < micChunk.count ? micChunk[i] : 0
                let sum = sysSamples[i] + m
                outData[i] = max(-0.98, min(0.98, sum))
            }

            try? self.audioFile?.write(from: outBuf)
            self.onMixedBuffer(outBuf)
        }
    }

    func close() {
        queue.sync {
            self.audioFile = nil
            self.micFIFO.removeAll()
        }
    }

    private func convertToMono48k(_ buffer: AVAudioPCMBuffer, converter: inout AVAudioConverter?, cachedFormat: inout AVAudioFormat?) -> [Float]? {
        let srcFmt = buffer.format
        if srcFmt.sampleRate == targetFormat.sampleRate && srcFmt.channelCount == 1 && srcFmt.commonFormat == .pcmFormatFloat32 {
            guard let ptr = buffer.floatChannelData?[0] else { return nil }
            return Array(UnsafeBufferPointer(start: ptr, count: Int(buffer.frameLength)))
        }

        if cachedFormat == nil || cachedFormat != srcFmt {
            cachedFormat = srcFmt
            converter = AVAudioConverter(from: srcFmt, to: targetFormat)
        }
        guard let conv = converter else { return nil }

        let ratio = targetFormat.sampleRate / max(1, srcFmt.sampleRate)
        let outFrames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outFrames) else { return nil }

        var provided = false
        var error: NSError?
        conv.convert(to: outBuf, error: &error) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard error == nil, outBuf.frameLength > 0, let ptr = outBuf.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: ptr, count: Int(outBuf.frameLength)))
    }
}

private final class AudioStreamOutput: NSObject, SCStreamOutput {
    private let outputURL: URL?
    private let onBuffer: (AVAudioPCMBuffer) -> Void
    private var audioFile: AVAudioFile?

    init(outputURL: URL?, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) {
        self.outputURL = outputURL
        self.onBuffer = onBuffer
    }

    func closeFile() {
        audioFile = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio,
              CMSampleBufferDataIsReady(sampleBuffer),
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return
        }

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0 else { return }

        var asbd = asbdPtr.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd),
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return
        }
        pcmBuffer.frameLength = frameCount

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcmBuffer.mutableAudioBufferList
        )
        guard status == noErr else { return }

        if let url = outputURL {
            if audioFile == nil {
                audioFile = try? AVAudioFile(forWriting: url, settings: format.settings)
            }
            try? audioFile?.write(from: pcmBuffer)
        }
        onBuffer(pcmBuffer)
    }
}

private final class StreamErrorDelegate: NSObject, SCStreamDelegate {
    private let onError: (Error) -> Void
    init(onError: @escaping (Error) -> Void) { self.onError = onError }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError(error)
    }
}

private final class SpeechAudioFeeder {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var activeRole: SpeakerRole = .remote
    private var converter: AVAudioConverter?
    private var cachedInputFormat: AVAudioFormat?
    private var remoteRMS: Float = 0
    private var localRMS: Float = 0

    func setRequest(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        request = newRequest
        lock.unlock()
    }

    func setActiveRole(_ role: SpeakerRole) {
        lock.lock()
        activeRole = role
        lock.unlock()
    }

    func dominantRoleIfChanged(buffer: AVAudioPCMBuffer, role: SpeakerRole) -> SpeakerRole? {
        let rms = Self.fastRMS(buffer)
        lock.lock()
        defer { lock.unlock() }
        if role == .remote {
            remoteRMS = remoteRMS * 0.6 + rms * 0.4
        } else {
            localRMS = localRMS * 0.6 + rms * 0.4
        }
        if activeRole == .remote && localRMS > 0.028 && localRMS > remoteRMS * 1.65 {
            return .local
        }
        if activeRole == .local && remoteRMS > 0.020 && remoteRMS > localRMS * 1.65 {
            return .remote
        }
        return nil
    }

    func append(_ buffer: AVAudioPCMBuffer, for role: SpeakerRole) {
        lock.lock()
        defer { lock.unlock() }
        guard role == activeRole, let req = request, buffer.frameLength > 0 else { return }
        let targetFormat = req.nativeAudioFormat
        let srcFormat = buffer.format

        if srcFormat == targetFormat {
            req.append(buffer)
            return
        }

        if cachedInputFormat == nil || cachedInputFormat != srcFormat || converter == nil {
            cachedInputFormat = srcFormat
            converter = AVAudioConverter(from: srcFormat, to: targetFormat)
        }
        guard let conv = converter else {
            req.append(buffer)
            return
        }

        let ratio = targetFormat.sampleRate / max(1, srcFormat.sampleRate)
        let outCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 32
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

        var provided = false
        var convError: NSError?
        conv.convert(to: outBuffer, error: &convError) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }

        if convError == nil && outBuffer.frameLength > 0 {
            req.append(outBuffer)
        }
    }

    private static func fastRMS(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        let step = max(1, n / 64)
        var sum: Float = 0
        var count = 0
        var i = 0
        while i < n {
            let v = ch[i]
            sum += v * v
            count += 1
            i += step
        }
        return sqrt(sum / Float(max(1, count)))
    }
}

final class AudioMeterModel: @unchecked Sendable {
    private let lock = NSLock()
    private var targetLevel: CGFloat = 0.05
    private var visualLevel: CGFloat = 0.05

    func push(_ raw: CGFloat) {
        let clamped = max(0.04, min(1.0, raw))
        lock.lock()
        targetLevel = targetLevel * 0.45 + clamped * 0.55
        lock.unlock()
    }

    func currentLevel() -> CGFloat {
        lock.lock()
        let v = targetLevel
        lock.unlock()
        return v
    }

    func nextVisualLevel() -> CGFloat {
        lock.lock()
        visualLevel += (targetLevel - visualLevel) * 0.16
        let v = visualLevel
        lock.unlock()
        return v
    }

    func reset() {
        lock.lock()
        targetLevel = 0.05
        visualLevel = 0.05
        lock.unlock()
    }
}
