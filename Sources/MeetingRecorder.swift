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
    @Published var audioLevels: [CGFloat] = Array(repeating: 0.05, count: 64)
    @Published var lastRecordingURL: URL?
    @Published var lastRecordingSizeLabel: String?
    @Published var hasSavedCurrentSession: Bool = false
    @Published var errorMessage: String?

    var hasUnsavedSession: Bool {
        if isRecording { return true }
        if hasSavedCurrentSession { return false }
        let hasAudio = lastRecordingURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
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
    private var captureQueue: DispatchQueue?
    private var audioFile: AVAudioFile?
    private var dualMixer: DualAudioMixer?

    // Dual independent speech recognition channels (硬件级区分 [对方] vs [我])
    private var remoteRecognizer: SFSpeechRecognizer?
    private var remoteRecognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var remoteRecognitionTask: SFSpeechRecognitionTask?
    private var remoteSilenceTask: Task<Void, Never>?

    private var localRecognizer: SFSpeechRecognizer?
    private var localRecognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var localRecognitionTask: SFSpeechRecognitionTask?
    private var localSilenceTask: Task<Void, Never>?

    private var shouldKeepTranscribing = false
    private var activeContextualStrings: [String] = []

    // Live English detection & dedup state (per session)
    private var seenEnglishPhrases: Set<String> = []
    private var lastAutoReplyLength: Int = 0
    private var cachedMeetingContext: String = ""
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
        if !seg.isEmpty && !seg.hasPrefix("正在从网络") && !seg.hasPrefix("网络音源：") {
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
        demoSourceTitle = ""
        hasSavedCurrentSession = false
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
        demoSourceTitle = ""
        lastRecordingSizeLabel = nil
        hasSavedCurrentSession = false
        cachedSettings = settings
        cachedVocabSnapshot = vocabItems
        cachedMeetingContext = meetingContext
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
        activeContextualStrings = Array(merged)
        let locale = Locale(identifier: language.localeIdentifier)
        remoteRecognizer = SFSpeechRecognizer(locale: locale)
        localRecognizer = SFSpeechRecognizer(locale: locale)

        if speechAllowed {
            shouldKeepTranscribing = true
            switch source {
            case .both:
                startSpeechSession(for: .remote)
                if micGranted { startSpeechSession(for: .local) }
            case .systemAudio:
                startSpeechSession(for: .remote)
            case .microphone:
                startSpeechSession(for: .local)
            }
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
            if source == .systemAudio || source == .both {
                errorMessage = "系统音频录制未授权：点右侧「权限设置」开启 MeetBrief，重启应用后再试（也可先点「模拟测试」）。"
            } else {
                errorMessage = "启动录音失败：\(error.localizedDescription)"
            }
        }
    }

    func stopRecording() {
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
        audioLevels = Array(repeating: 0.05, count: 64)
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
        remoteSilenceTask?.cancel()
        remoteSilenceTask = nil
        localSilenceTask?.cancel()
        localSilenceTask = nil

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

        remoteRecognitionRequest?.endAudio()
        remoteRecognitionTask?.cancel()
        remoteRecognitionRequest = nil
        remoteRecognitionTask = nil

        localRecognitionRequest?.endAudio()
        localRecognitionTask?.cancel()
        localRecognitionRequest = nil
        localRecognitionTask = nil

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        audioFile = nil

        let mixerRef = dualMixer
        dualMixer = nil

        if let stream = scStream {
            let outputRef = streamOutput
            let qRef = captureQueue
            Task {
                try? await stream.stopCapture()
                qRef?.sync {
                    outputRef?.closeFile()
                }
                mixerRef?.close()
                await MainActor.run {
                    self.refreshSavedFileSize()
                }
            }
            scStream = nil
            streamOutput = nil
            captureQueue = nil
        } else {
            mixerRef?.close()
            refreshSavedFileSize()
        }
    }

    func clearTranscript() {
        transcriptText = ""
        fullTranslationText = ""
        hasSavedCurrentSession = false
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
        liveFullTranslateTask?.cancel()
        liveTranslationText = ""
        isTranslatingFull = true
        Task { [weak self] in
            do {
                let translated = try await AIService.translateTranscriptChunk(sourceText, settings: settings)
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
        let line = "[\(role.rawValue)] \(cleaned)"
        transcriptText = transcriptText.isEmpty ? line : (transcriptText + "\n" + line)
        translateCommittedLine(line)
    }

    private func translateCommittedLine(_ line: String) {
        guard liveFullTranslateEnabled else { return }
        let currentSettings = cachedSettings
        isTranslatingFull = true
        Task { [weak self] in
            do {
                let translated = try await AIService.translateTranscriptChunk(line, settings: currentSettings)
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
            let currentSettings = await MainActor.run { () -> AISettings in
                self.lastLiveTranslatedCount = trimmed.count
                self.isTranslatingFull = true
                return self.cachedSettings
            }
            let tagged = "[\(role.rawValue)] \(trimmed)"
            do {
                let translated = try await AIService.translateTranscriptChunk(tagged, settings: currentSettings)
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
        let recognizer = (role == .remote) ? remoteRecognizer : localRecognizer
        guard let recognizer = recognizer, recognizer.isAvailable else { return }

        if role == .remote {
            remoteSilenceTask?.cancel()
            remoteRecognitionTask?.cancel()
            remoteRecognitionRequest?.endAudio()
        } else {
            localSilenceTask?.cancel()
            localRecognitionTask?.cancel()
            localRecognitionRequest?.endAudio()
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.contextualStrings = activeContextualStrings
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }

        if role == .remote {
            self.remoteRecognitionRequest = request
        } else {
            self.localRecognitionRequest = request
        }

        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self = self else { return }
                // 忽略已被新会话替换的旧回调
                if role == .remote, self.remoteRecognitionRequest !== request { return }
                if role == .local, self.localRecognitionRequest !== request { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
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
                        self.scheduleSilenceCommit(for: role)
                    }
                } else if error != nil {
                    let pending = (role == .remote) ? self.liveRemoteText : self.liveLocalText
                    self.commitChannel(role: role, text: pending, restart: false)
                    if self.shouldKeepTranscribing && self.isRecording {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        if self.shouldKeepTranscribing && self.isRecording {
                            self.startSpeechSession(for: role)
                        }
                    }
                }
            }
        }

        if role == .remote {
            self.remoteRecognitionTask = task
        } else {
            self.localRecognitionTask = task
        }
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
        if role == .remote {
            remoteSilenceTask?.cancel()
            remoteSilenceTask = task
        } else {
            localSilenceTask?.cancel()
            localSilenceTask = task
        }
    }

    private func commitChannel(role: SpeakerRole, text: String, restart: Bool) {
        if role == .remote {
            remoteSilenceTask?.cancel()
            remoteSilenceTask = nil
            liveRemoteText = ""
        } else {
            localSilenceTask?.cancel()
            localSilenceTask = nil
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
            startSpeechSession(for: role)
        }
    }

    // MARK: - Microphone Capture (仅 [我])

    private func startMicrophoneCapture(outputURL: URL) throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        let file = try AVAudioFile(forWriting: outputURL, settings: format.settings)
        self.audioFile = file

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            try? file.write(from: buffer)
            self?.localRecognitionRequest?.append(buffer)
            let level = Self.computeNormalizedRMS(from: buffer)
            Task { @MainActor [weak self] in
                self?.pushAudioLevel(level)
            }
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
    }

    // MARK: - Dual Capture (独立双路识别 [对方]/[我] + 实时混音归档)

    private func startDualCapture(outputURL: URL, includeMic: Bool) async throws {
        let mixer = try DualAudioMixer(outputURL: outputURL) { [weak self] mixedBuffer in
            let level = Self.computeNormalizedRMS(from: mixedBuffer)
            Task { @MainActor [weak self] in
                self?.pushAudioLevel(level)
            }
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

        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let output = AudioStreamOutput(outputURL: nil) { [weak self] pcmBuffer in
            // 仅送入 [对方] 识别通道，同时混入归档录音
            self?.remoteRecognitionRequest?.append(pcmBuffer)
            mixer.ingestSystem(pcmBuffer)
        }

        let queue = DispatchQueue(label: "com.local.MeetBrief.audioCapture")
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
                // 仅送入 [我] 识别通道，同时混入归档录音
                self?.localRecognitionRequest?.append(buffer)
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

        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        let output = AudioStreamOutput(outputURL: outputURL) { [weak self] pcmBuffer in
            self?.remoteRecognitionRequest?.append(pcmBuffer)
            let level = Self.computeNormalizedRMS(from: pcmBuffer)
            Task { @MainActor [weak self] in
                self?.pushAudioLevel(level)
            }
        }

        let queue = DispatchQueue(label: "com.local.MeetBrief.audioCapture")
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: queue)
        try await stream.startCapture()

        self.streamOutput = output
        self.captureQueue = queue
        self.scStream = stream
    }

    private func pushAudioLevel(_ level: CGFloat) {
        guard isRecording else { return }
        var next = audioLevels
        if !next.isEmpty { next.removeFirst() }
        next.append(level)
        audioLevels = next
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
