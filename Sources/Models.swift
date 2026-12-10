import AppKit
import Foundation
import Security
import UniformTypeIdentifiers
@preconcurrency import UserNotifications

// MARK: - Keychain Storage Helper

enum KeychainHelper {
    private static let service = "com.local.MeetBrief.apiKey"
    private static let account = "default"

    static func loadAPIKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func saveAPIKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if trimmed.isEmpty {
            SecItemDelete(query as CFDictionary)
            return true
        }
        guard let data = trimmed.data(using: .utf8) else { return false }
        let updateAttrs: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }
}

enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case mimo = "小米 MiMo"
    case gemini = "Gemini"
    case openAICompatible = "OpenAI 兼容接口"

    var id: String { rawValue }
}

enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case nocturne = "书房"
    case instrument = "仪器"
    case glass = "玻璃"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "书房", "暗夜书房": self = .nocturne
        case "仪器", "精密仪器": self = .instrument
        case "玻璃", "幽邃玻璃": self = .glass
        default: self = .nocturne
        }
    }
}

enum TTSEngine: String, CaseIterable, Identifiable, Codable {
    case edge = "微软 Edge 神经网络（免费联网）"
    case system = "macOS 本地语音（离线零延迟）"

    var id: String { rawValue }
}

struct EdgeVoiceOption: Identifiable, Hashable {
    let id: String
    let label: String

    static let presets: [EdgeVoiceOption] = [
        EdgeVoiceOption(id: "en-US-JennyNeural", label: "美式女声 · Jenny（稳定推荐）"),
        EdgeVoiceOption(id: "en-US-AndrewNeural", label: "美式男声 · Andrew（自然职场）"),
        EdgeVoiceOption(id: "en-US-AriaNeural", label: "美式女声 · Aria（清晰知性）"),
        EdgeVoiceOption(id: "en-US-GuyNeural", label: "美式男声 · Guy（沉稳播报）"),
        EdgeVoiceOption(id: "en-GB-SoniaNeural", label: "英式女声 · Sonia"),
        EdgeVoiceOption(id: "en-GB-RyanNeural", label: "英式男声 · Ryan")
    ]
}

struct AISettings: Codable, Equatable {
    var provider: AIProvider = .gemini
    var apiKey: String = ""
    var model: String = "gemini-2.5-flash"
    var baseURL: String = "https://api.openai.com/v1"
    var ttsEngine: TTSEngine = .edge
    var ttsVoice: String = "en-US-JennyNeural"
    var ttsRate: String = "-5%"
    var theme: AppTheme = .nocturne
    var isDarkMode: Bool = true

    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static let storageKey = "MeetBrief.AISettings.v1"

    enum CodingKeys: String, CodingKey {
        case provider, apiKey, model, baseURL, ttsEngine, ttsVoice, ttsRate, theme, isDarkMode
    }

    init(
        provider: AIProvider = .gemini,
        apiKey: String = "",
        model: String = "gemini-2.5-flash",
        baseURL: String = "https://api.openai.com/v1",
        ttsEngine: TTSEngine = .edge,
        ttsVoice: String = "en-US-JennyNeural",
        ttsRate: String = "-5%",
        theme: AppTheme = .nocturne,
        isDarkMode: Bool = true
    ) {
        self.provider = provider
        self.apiKey = apiKey
        self.model = model
        self.baseURL = baseURL
        self.ttsEngine = ttsEngine
        self.ttsVoice = ttsVoice
        self.ttsRate = ttsRate
        self.theme = theme
        self.isDarkMode = isDarkMode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.provider = (try? c.decode(AIProvider.self, forKey: .provider)) ?? .gemini
        self.apiKey = (try? c.decode(String.self, forKey: .apiKey)) ?? ""
        self.model = (try? c.decode(String.self, forKey: .model)) ?? "gemini-2.5-flash"
        self.baseURL = (try? c.decode(String.self, forKey: .baseURL)) ?? "https://api.openai.com/v1"
        self.ttsEngine = (try? c.decode(TTSEngine.self, forKey: .ttsEngine)) ?? .edge
        self.ttsVoice = (try? c.decode(String.self, forKey: .ttsVoice)) ?? "en-US-JennyNeural"
        self.ttsRate = (try? c.decode(String.self, forKey: .ttsRate)) ?? "-5%"
        self.theme = (try? c.decode(AppTheme.self, forKey: .theme)) ?? .nocturne
        self.isDarkMode = (try? c.decode(Bool.self, forKey: .isDarkMode)) ?? true
    }

    static func load() -> AISettings {
        var settings: AISettings
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(AISettings.self, from: data) {
            settings = decoded
        } else {
            settings = AISettings()
        }
        if let kcKey = KeychainHelper.loadAPIKey(), !kcKey.isEmpty {
            settings.apiKey = kcKey
        } else if !settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if KeychainHelper.saveAPIKey(settings.apiKey) {
                var scrubbed = settings
                scrubbed.apiKey = ""
                if let data = try? JSONEncoder().encode(scrubbed) {
                    UserDefaults.standard.set(data, forKey: Self.storageKey)
                }
            }
        }
        return settings
    }

    func save() {
        let savedToKeychain = KeychainHelper.saveAPIKey(apiKey)
        var toStore = self
        if savedToKeychain {
            toStore.apiKey = ""
        }
        if let data = try? JSONEncoder().encode(toStore) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct VocabItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var term: String
    var phonetic: String
    var plainMeaning: String
    var example: String
    var sourceTag: String
    var lookupCount: Int
    var isFrequent: Bool
    var isMastered: Bool
    var createdAt: Date = Date()

    enum CodingKeys: String, CodingKey {
        case id, term, phonetic, plainMeaning, example, sourceTag, lookupCount, isFrequent, isMastered, createdAt
    }

    init(
        id: UUID = UUID(),
        term: String,
        phonetic: String = "",
        plainMeaning: String,
        example: String = "",
        sourceTag: String = "文档收藏",
        lookupCount: Int = 1,
        isFrequent: Bool = false,
        isMastered: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.term = term
        self.phonetic = phonetic
        self.plainMeaning = plainMeaning
        self.example = example
        self.sourceTag = sourceTag
        self.lookupCount = lookupCount
        self.isFrequent = isFrequent
        self.isMastered = isMastered
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.term = (try? c.decode(String.self, forKey: .term)) ?? ""
        self.phonetic = (try? c.decode(String.self, forKey: .phonetic)) ?? ""
        self.plainMeaning = (try? c.decode(String.self, forKey: .plainMeaning)) ?? ""
        self.example = (try? c.decode(String.self, forKey: .example)) ?? ""
        self.sourceTag = (try? c.decode(String.self, forKey: .sourceTag)) ?? "文档收藏"
        self.lookupCount = (try? c.decode(Int.self, forKey: .lookupCount)) ?? 1
        self.isFrequent = (try? c.decode(Bool.self, forKey: .isFrequent)) ?? false
        self.isMastered = (try? c.decode(Bool.self, forKey: .isMastered)) ?? false
        self.createdAt = (try? c.decode(Date.self, forKey: .createdAt)) ?? Date()
    }
}

struct QuickTranslateResult: Codable, Equatable {
    var direction: String
    var translatedText: String
    var englishTerm: String
    var phonetic: String
    var usageNote: String
    var example: String

    enum CodingKeys: String, CodingKey {
        case direction, translatedText, englishTerm, phonetic, usageNote, example
    }

    init(
        direction: String,
        translatedText: String,
        englishTerm: String = "",
        phonetic: String = "",
        usageNote: String = "",
        example: String = ""
    ) {
        self.direction = direction
        self.translatedText = translatedText
        self.englishTerm = englishTerm
        self.phonetic = phonetic
        self.usageNote = usageNote
        self.example = example
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.direction = (try? c.decode(String.self, forKey: .direction)) ?? "英译中"
        self.translatedText = (try? c.decode(String.self, forKey: .translatedText)) ?? ""
        self.englishTerm = (try? c.decode(String.self, forKey: .englishTerm)) ?? ""
        self.phonetic = (try? c.decode(String.self, forKey: .phonetic)) ?? ""
        self.usageNote = (try? c.decode(String.self, forKey: .usageNote)) ?? ""
        self.example = (try? c.decode(String.self, forKey: .example)) ?? ""
    }
}

struct DocAnalysisResult: Codable, Equatable {
    var translationDirection: String
    var summaryPoints: [String]
    var actionItems: [String]
    var fullTranslation: String
    var keyTerms: [VocabItem]
    var meetingContextSnippet: String
    var memoryDiffNote: String
    var memoryUpdates: [MemoryExtractionUpdate]

    enum CodingKeys: String, CodingKey {
        case translationDirection, summaryPoints, actionItems, fullTranslation, keyTerms, meetingContextSnippet, memoryDiffNote, memoryUpdates
    }

    init(
        translationDirection: String = "英译中",
        summaryPoints: [String],
        actionItems: [String],
        fullTranslation: String,
        keyTerms: [VocabItem],
        meetingContextSnippet: String,
        memoryDiffNote: String = "",
        memoryUpdates: [MemoryExtractionUpdate] = []
    ) {
        self.translationDirection = translationDirection
        self.summaryPoints = summaryPoints
        self.actionItems = actionItems
        self.fullTranslation = fullTranslation
        self.keyTerms = keyTerms
        self.meetingContextSnippet = meetingContextSnippet
        self.memoryDiffNote = memoryDiffNote
        self.memoryUpdates = memoryUpdates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.translationDirection = (try? c.decode(String.self, forKey: .translationDirection)) ?? "英译中"
        self.summaryPoints = (try? c.decode([String].self, forKey: .summaryPoints)) ?? []
        self.actionItems = (try? c.decode([String].self, forKey: .actionItems)) ?? []
        self.fullTranslation = (try? c.decode(String.self, forKey: .fullTranslation)) ?? ""
        self.keyTerms = (try? c.decode([VocabItem].self, forKey: .keyTerms)) ?? []
        self.meetingContextSnippet = (try? c.decode(String.self, forKey: .meetingContextSnippet)) ?? ""
        self.memoryDiffNote = (try? c.decode(String.self, forKey: .memoryDiffNote)) ?? ""
        self.memoryUpdates = (try? c.decode([MemoryExtractionUpdate].self, forKey: .memoryUpdates)) ?? []
    }
}

struct MeetingReplyOption: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var tone: String
    var english: String
    var chinese: String
    var tip: String

    enum CodingKeys: String, CodingKey {
        case id, tone, english, chinese, tip
    }

    init(id: UUID = UUID(), tone: String, english: String, chinese: String, tip: String) {
        self.id = id
        self.tone = tone
        self.english = english
        self.chinese = chinese
        self.tip = tip
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.tone = (try? c.decode(String.self, forKey: .tone)) ?? "稳妥"
        self.english = (try? c.decode(String.self, forKey: .english)) ?? ""
        self.chinese = (try? c.decode(String.self, forKey: .chinese)) ?? ""
        self.tip = (try? c.decode(String.self, forKey: .tip)) ?? ""
    }
}

struct MeetingPrepResult: Codable, Equatable {
    var likelyQuestions: [String]
    var replies: [MeetingReplyOption]
}

enum SpeakerRole: String, Codable, Equatable {
    case remote = "对方"
    case local = "我"
}

struct LiveEnglishHit: Identifiable, Equatable {
    let id = UUID()
    let english: String
    let chinese: String
    let phonetic: String
    let note: String
    let sourceSentence: String
    let speaker: String
    let fromLocalVocab: Bool
    let timeLabel: String
}

struct MeetingSummaryResult: Codable, Equatable {
    var headline: String
    var summaryPoints: [String]
    var actionItems: [String]
    var translatedTranscript: String
    var keyTerms: [VocabItem]
    var memoryDiffNote: String
    var memoryUpdates: [MemoryExtractionUpdate]

    enum CodingKeys: String, CodingKey {
        case headline, summaryPoints, actionItems, translatedTranscript, keyTerms, memoryDiffNote, memoryUpdates
    }

    init(
        headline: String,
        summaryPoints: [String],
        actionItems: [String],
        translatedTranscript: String,
        keyTerms: [VocabItem],
        memoryDiffNote: String = "",
        memoryUpdates: [MemoryExtractionUpdate] = []
    ) {
        self.headline = headline
        self.summaryPoints = summaryPoints
        self.actionItems = actionItems
        self.translatedTranscript = translatedTranscript
        self.keyTerms = keyTerms
        self.memoryDiffNote = memoryDiffNote
        self.memoryUpdates = memoryUpdates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.headline = (try? c.decode(String.self, forKey: .headline)) ?? "会议纪要"
        self.summaryPoints = (try? c.decode([String].self, forKey: .summaryPoints)) ?? []
        self.actionItems = (try? c.decode([String].self, forKey: .actionItems)) ?? []
        self.translatedTranscript = (try? c.decode(String.self, forKey: .translatedTranscript)) ?? ""
        self.keyTerms = (try? c.decode([VocabItem].self, forKey: .keyTerms)) ?? []
        self.memoryDiffNote = (try? c.decode(String.self, forKey: .memoryDiffNote)) ?? ""
        self.memoryUpdates = (try? c.decode([MemoryExtractionUpdate].self, forKey: .memoryUpdates)) ?? []
    }
}

struct QuickPhrase: Identifiable {
    let id = UUID()
    let category: String
    let intent: String
    let english: String
}

enum BuiltinQuickPhrases {
    static let all: [QuickPhrase] = [
        QuickPhrase(
            category: "听漏复述",
            intent: "没听清，礼貌请对方慢点再说一遍",
            english: "Sorry, I missed that last part—could you say that again a bit slower?"
        ),
        QuickPhrase(
            category: "争取时间",
            intent: "先接住问题，会后确认再回复",
            english: "Good point. Let me double-check the details and follow up right after the meeting."
        ),
        QuickPhrase(
            category: "确认对齐",
            intent: "复述确认，防止理解偏差",
            english: "Just to make sure we're on the same page, we're prioritizing this for the next sprint, right?"
        ),
        QuickPhrase(
            category: "礼貌插话",
            intent: "切下一个议题前插一句问题",
            english: "Quick question before we move on—how does this affect the current timeline?"
        ),
        QuickPhrase(
            category: "同步进度",
            intent: "汇报进展顺利，还在收尾边界情况",
            english: "Quick update on my side: the main flow is done, and I'm just wrapping up a few edge cases."
        ),
        QuickPhrase(
            category: "委婉沟通延期",
            intent: "说明需要多一点时间，同时给出明确交付点",
            english: "To make sure the quality is solid, I'll need an extra day. I can share the updated version by tomorrow afternoon."
        )
    ]
}

// MARK: - 香港职场高频默认词/句

enum HKWorkplaceDefaults {
    static let items: [VocabItem] = [
        VocabItem(
            term: "revert",
            phonetic: "/rɪˈvɜːrt/",
            plainMeaning: "回复（香港职场极高频！不是“回滚”，邮件里指“请回复”）",
            example: "Please revert with your confirmation by 5pm today.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "Noted with thanks.",
            phonetic: "/ˈnoʊtɪd wɪð θæŋks/",
            plainMeaning: "收到，谢谢（香港职场回邮件/WhatsApp 万能礼貌回复）",
            example: "Noted with thanks. I'll follow up on the updated design shortly.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "Kindly advise.",
            phonetic: "/ˈkaɪndli ədˈvaɪz/",
            plainMeaning: "烦请告知 / 请给个意见（香港邮件礼貌催进度必备）",
            example: "Could we proceed with Option B? Kindly advise.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "PFA (Please find attached)",
            phonetic: "/ˌpiː ef ˈeɪ/",
            plainMeaning: "请查收附件（香港公司发带附件邮件的固定开头）",
            example: "PFA the latest Figma link and UI spec for your review.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "FYR / FYI",
            phonetic: "/ˌef waɪ ˈɑːr/",
            plainMeaning: "FYR = 供你参考 (For Your Reference)；FYI = 同步你知悉 (For Your Info)",
            example: "Sharing the meeting recap below FYR.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "follow up",
            phonetic: "/ˈfɒloʊ ʌp/",
            plainMeaning: "跟进、追进度（香港办公最高频动词短语之一）",
            example: "I'll follow up with the backend team after this call.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "EOD / COB",
            phonetic: "/ˌiː oʊ ˈdiː/ · /ˌsiː oʊ ˈbiː/",
            plainMeaning: "今天下班前（End of Day / Close of Business）",
            example: "I'll share the revised prototype by Thursday EOD.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "loop in",
            phonetic: "/luːp ɪn/",
            plainMeaning: "把某人拉进邮件抄送或群聊同步",
            example: "Let me loop in the PM so we can finalize the copy.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "walk through",
            phonetic: "/wɔːk θruː/",
            plainMeaning: "带着大家过一遍（方案、设计稿、原型、流程）",
            example: "Let me quickly walk you through the updated user flow.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "sign off",
            phonetic: "/saɪn ɔːf/",
            plainMeaning: "正式拍板、审批通过",
            example: "We're waiting for final sign-off from compliance before release.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "pending / on hold",
            phonetic: "/ˈpendɪŋ/ · /ɒn hoʊld/",
            plainMeaning: "pending = 待定/等别人确认；on hold = 暂时搁置",
            example: "This feature is currently on hold pending legal review.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "touch base",
            phonetic: "/tʌtʃ beɪs/",
            plainMeaning: "碰个头、快速沟通同步一下",
            example: "Let's touch base tomorrow morning for 10 minutes.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "Please let me know if you have any comments.",
            phonetic: "",
            plainMeaning: "如有任何意见请随时告诉我（香港职场发方案/邮件的标准结尾句）",
            example: "I've updated the layout—please let me know if you have any comments.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "Let's take this offline.",
            phonetic: "",
            plainMeaning: "这个细节我们私下/会后再聊（开会防跑题神句）",
            example: "Since this is quite technical, let's take this offline after the stand-up.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        ),
        VocabItem(
            term: "on the same page",
            phonetic: "/ɒn ðə seɪm peɪdʒ/",
            plainMeaning: "达成共识、理解一致",
            example: "Just to make sure we're on the same page before we hand off.",
            sourceTag: "香港职场",
            lookupCount: 1,
            isFrequent: true
        )
    ]
}

@MainActor
final class VocabStore: ObservableObject {
    @Published var items: [VocabItem] = []
    @Published var lookupCounts: [String: Int] = [:]

    private let vocabFileURL: URL
    private let lookupFileURL: URL
    private let seededKey = "MeetBrief.HKDefaultsSeeded.v1"

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MeetBrief", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.vocabFileURL = dir.appendingPathComponent("vocab.json")
        self.lookupFileURL = dir.appendingPathComponent("lookup_counts.json")
        load()
        seedHKDefaultsIfNeeded()
    }

    func load() {
        if let data = try? Data(contentsOf: vocabFileURL),
           let decoded = try? JSONDecoder().decode([VocabItem].self, from: data) {
            items = decoded
        }
        if let data = try? Data(contentsOf: lookupFileURL),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            lookupCounts = decoded
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: vocabFileURL, options: .atomic)
        }
        if let data = try? JSONEncoder().encode(lookupCounts) {
            try? data.write(to: lookupFileURL, options: .atomic)
        }
    }

    private func seedHKDefaultsIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }
        restoreHKDefaults()
        UserDefaults.standard.set(true, forKey: seededKey)
    }

    func restoreHKDefaults() {
        for item in HKWorkplaceDefaults.items.reversed() {
            if !contains(term: item.term) {
                items.append(item)
            }
        }
        save()
    }

    func add(_ item: VocabItem) {
        let normalized = item.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        if let idx = items.firstIndex(where: { $0.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized }) {
            items[idx].lookupCount = max(items[idx].lookupCount, item.lookupCount)
            if item.isFrequent { items[idx].isFrequent = true }
            save()
        } else {
            var newItem = item
            newItem.createdAt = Date()
            items.insert(newItem, at: 0)
            save()
        }
    }

    func toggleFrequent(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].isFrequent.toggle()
            save()
        }
    }

    func toggleMastered(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].isMastered.toggle()
            save()
        }
    }

    func markMastered(id: UUID) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].isMastered = true
            save()
        }
    }

    /// 记录一次查词；当查询次数 >= 2 时自动收录进词库并标为常查高频
    /// 返回 (当前总次数, 是否刚刚触发自动收录)
    func recordLookup(term: String, phonetic: String, meaning: String, example: String) -> (count: Int, autoAdded: Bool) {
        let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = cleaned.lowercased()
        guard !normalized.isEmpty, cleaned.count <= 80 else { return (1, false) }

        let newCount = (lookupCounts[normalized] ?? 0) + 1
        lookupCounts[normalized] = newCount

        var autoAdded = false
        if let idx = items.firstIndex(where: { $0.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized }) {
            items[idx].lookupCount = max(items[idx].lookupCount, newCount)
            if newCount >= 2 {
                items[idx].isFrequent = true
            }
        } else if newCount >= 2 {
            let newItem = VocabItem(
                term: cleaned,
                phonetic: phonetic,
                plainMeaning: meaning,
                example: example,
                sourceTag: "常查高频",
                lookupCount: newCount,
                isFrequent: true
            )
            items.insert(newItem, at: 0)
            autoAdded = true
        }
        save()
        return (newCount, autoAdded)
    }

    func lookupCount(for term: String) -> Int {
        let normalized = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lookupCounts[normalized] ?? 0
    }

    func contains(term: String) -> Bool {
        let normalized = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.contains(where: { $0.term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized })
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }
}

// MARK: - Project Memory Models & Store (跨会议/文档自动归类记忆库)

struct MemoryExtractionUpdate: Codable, Equatable {
    var projectName: String
    var topic: String
    var summary: String
    var openItems: [String]
    var changeNote: String

    enum CodingKeys: String, CodingKey {
        case projectName, topic, summary, openItems, changeNote
    }

    init(projectName: String, topic: String, summary: String, openItems: [String] = [], changeNote: String = "") {
        self.projectName = projectName
        self.topic = topic
        self.summary = summary
        self.openItems = openItems
        self.changeNote = changeNote
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.projectName = (try? c.decode(String.self, forKey: .projectName)) ?? "默认工作区"
        self.topic = (try? c.decode(String.self, forKey: .topic)) ?? "工作同步"
        self.summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        self.openItems = (try? c.decode([String].self, forKey: .openItems)) ?? []
        self.changeNote = (try? c.decode(String.self, forKey: .changeNote)) ?? ""
    }
}

struct GlossaryTerm: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var term: String
    var meaning: String

    enum CodingKeys: String, CodingKey {
        case id, term, meaning
    }

    init(id: UUID = UUID(), term: String, meaning: String = "") {
        self.id = id
        self.term = term
        self.meaning = meaning
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.term = (try? c.decode(String.self, forKey: .term)) ?? ""
        self.meaning = (try? c.decode(String.self, forKey: .meaning)) ?? ""
    }
}

struct MeetingBookmark: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var timestamp: TimeInterval
    var label: String
    var snippet: String

    var formattedTime: String {
        let total = max(0, Int(timestamp))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    enum CodingKeys: String, CodingKey {
        case id, timestamp, label, snippet
    }

    init(id: UUID = UUID(), timestamp: TimeInterval, label: String = "重点", snippet: String = "") {
        self.id = id
        self.timestamp = timestamp
        self.label = label
        self.snippet = snippet
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.timestamp = (try? c.decode(TimeInterval.self, forKey: .timestamp)) ?? 0
        self.label = (try? c.decode(String.self, forKey: .label)) ?? "重点"
        self.snippet = (try? c.decode(String.self, forKey: .snippet)) ?? ""
    }
}

struct MemoryEntry: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var dateLabel: String
    var sourceType: String
    var topic: String
    var summary: String
    var openItems: [String]
    var changeNote: String
    var recordingPath: String = ""
    var fullMinutes: String = ""
    var bookmarks: [MeetingBookmark] = []

    enum CodingKeys: String, CodingKey {
        case id, dateLabel, sourceType, topic, summary, openItems, changeNote, recordingPath, fullMinutes, bookmarks
    }

    init(
        id: UUID = UUID(),
        dateLabel: String,
        sourceType: String,
        topic: String,
        summary: String,
        openItems: [String],
        changeNote: String,
        recordingPath: String = "",
        fullMinutes: String = "",
        bookmarks: [MeetingBookmark] = []
    ) {
        self.id = id
        self.dateLabel = dateLabel
        self.sourceType = sourceType
        self.topic = topic
        self.summary = summary
        self.openItems = openItems
        self.changeNote = changeNote
        self.recordingPath = recordingPath
        self.fullMinutes = fullMinutes
        self.bookmarks = bookmarks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.dateLabel = (try? c.decode(String.self, forKey: .dateLabel)) ?? ""
        self.sourceType = (try? c.decode(String.self, forKey: .sourceType)) ?? "记录"
        self.topic = (try? c.decode(String.self, forKey: .topic)) ?? "议题更新"
        self.summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
        self.openItems = (try? c.decode([String].self, forKey: .openItems)) ?? []
        self.changeNote = (try? c.decode(String.self, forKey: .changeNote)) ?? ""
        self.recordingPath = (try? c.decode(String.self, forKey: .recordingPath)) ?? ""
        self.fullMinutes = (try? c.decode(String.self, forKey: .fullMinutes)) ?? ""
        self.bookmarks = (try? c.decode([MeetingBookmark].self, forKey: .bookmarks)) ?? []
    }
}

struct ProjectMemory: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var updatedAt: Date = Date()
    var entries: [MemoryEntry] = []
    var glossary: [GlossaryTerm] = []

    enum CodingKeys: String, CodingKey {
        case id, name, updatedAt, entries, glossary
    }

    init(id: UUID = UUID(), name: String, updatedAt: Date = Date(), entries: [MemoryEntry] = [], glossary: [GlossaryTerm] = []) {
        self.id = id
        self.name = name
        self.updatedAt = updatedAt
        self.entries = entries
        self.glossary = glossary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.name = (try? c.decode(String.self, forKey: .name)) ?? "未命名项目"
        self.updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? Date()
        self.entries = (try? c.decode([MemoryEntry].self, forKey: .entries)) ?? []
        self.glossary = (try? c.decode([GlossaryTerm].self, forKey: .glossary)) ?? []
    }
}

@MainActor
final class MemoryStore: ObservableObject {
    @Published var projects: [ProjectMemory] = []

    private let fileURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MeetBrief", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("project_memories.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ProjectMemory].self, from: data) else {
            return
        }
        projects = decoded.sorted { $0.updatedAt > $1.updatedAt }
    }

    func save() {
        projects.sort { $0.updatedAt > $1.updatedAt }
        if let data = try? JSONEncoder().encode(projects) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// 生成极简历史上下文摘要（低 Token），发给 AI 做自动归类和变动对比
    func compactContextPrompt() -> String {
        guard !projects.isEmpty else { return "暂无历史项目记忆。" }
        var lines: [String] = ["现有项目空间及最近记录（若内容相关请优先复用现有项目名，若涉及多个独立议题请分别输出多条 memoryUpdates）："]
        for project in projects.prefix(8) {
            lines.append("【项目：\(project.name)】")
            for entry in project.entries.prefix(4) {
                let openStr = entry.openItems.isEmpty ? "" : " | 未决：\(entry.openItems.joined(separator: "；"))"
                lines.append("  - [\(entry.dateLabel)] \(entry.topic)：\(entry.summary)\(openStr)")
            }
        }
        let joined = lines.joined(separator: "\n")
        return String(joined.prefix(2400))
    }

    /// 生成指定项目的术语表与未完成待办上下文（用于注入实时翻译、回复建议与纪要生成）
    func projectContextPrompt(projectID: UUID?, followUpItems: [FollowUpItem] = []) -> String {
        guard let pid = projectID, let project = projects.first(where: { $0.id == pid }) else { return "" }
        var parts: [String] = ["当前关联项目：\(project.name)"]
        if !project.glossary.isEmpty {
            let terms = project.glossary.prefix(30).map { t in
                t.meaning.isEmpty ? t.term : "\(t.term)（\(t.meaning)）"
            }.joined(separator: "；")
            parts.append("项目专有术语表（遇到谐音或简写请优先按此还原）：\(terms)")
        }
        let openTasks = followUpItems
            .filter { !$0.isCompleted && $0.projectName.lowercased() == project.name.lowercased() }
            .prefix(6)
            .map { $0.title }
        if !openTasks.isEmpty {
            parts.append("该项目未完成待办：\(openTasks.joined(separator: "；"))")
        }
        let recentEntries = project.entries.prefix(2).map { "[\($0.dateLabel)] \($0.topic)：\($0.summary)" }
        if !recentEntries.isEmpty {
            parts.append("最近进展：\(recentEntries.joined(separator: " | "))")
        }
        return String(parts.joined(separator: "\n").prefix(1400))
    }

    func addGlossaryTerm(projectID: UUID, term: String, meaning: String) {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        if let existing = projects[idx].glossary.firstIndex(where: { $0.term.lowercased() == t.lowercased() }) {
            projects[idx].glossary[existing].meaning = m
        } else {
            projects[idx].glossary.insert(GlossaryTerm(term: t, meaning: m), at: 0)
        }
        projects[idx].updatedAt = Date()
        save()
    }

    func removeGlossaryTerm(projectID: UUID, termID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[idx].glossary.removeAll { $0.id == termID }
        projects[idx].updatedAt = Date()
        save()
    }

    func updateRecordingPath(from oldPath: String, to newPath: String) {
        guard !oldPath.isEmpty, oldPath != newPath else { return }
        var changed = false
        for pIdx in projects.indices {
            for eIdx in projects[pIdx].entries.indices {
                if projects[pIdx].entries[eIdx].recordingPath == oldPath {
                    projects[pIdx].entries[eIdx].recordingPath = newPath
                    changed = true
                }
            }
        }
        if changed { save() }
    }

    func updateEntryMinutes(projectID: UUID, entryID: UUID, fullMinutes: String) {
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }),
              let eIdx = projects[pIdx].entries.firstIndex(where: { $0.id == entryID }) else { return }
        projects[pIdx].entries[eIdx].fullMinutes = fullMinutes
        projects[pIdx].updatedAt = Date()
        save()
    }

    /// 自动按 AI 提取结果归类到已有项目或新建项目；返回归档到的项目名列表
    @discardableResult
    func applyExtractedUpdates(
        _ updates: [MemoryExtractionUpdate],
        sourceType: String,
        recordingPath: String = "",
        fullMinutes: String = "",
        bookmarks: [MeetingBookmark] = []
    ) -> [String] {
        guard !updates.isEmpty else { return [] }
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        let nowLabel = fmt.string(from: Date())
        var touchedNames: [String] = []
        var attachedMedia = false

        for u in updates {
            let rawName = u.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = rawName.isEmpty ? "默认工作区" : rawName
            let summary = u.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty else { continue }

            let attachHere = !attachedMedia
            attachedMedia = true

            let entry = MemoryEntry(
                dateLabel: nowLabel,
                sourceType: sourceType,
                topic: u.topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "议题更新" : u.topic,
                summary: summary,
                openItems: u.openItems,
                changeNote: u.changeNote.trimmingCharacters(in: .whitespacesAndNewlines),
                recordingPath: attachHere ? recordingPath : "",
                fullMinutes: attachHere ? fullMinutes : "",
                bookmarks: attachHere ? bookmarks : []
            )

            let normalized = name.lowercased()
            if let idx = projects.firstIndex(where: { $0.name.lowercased() == normalized }) {
                projects[idx].entries.insert(entry, at: 0)
                projects[idx].updatedAt = Date()
                if !touchedNames.contains(projects[idx].name) { touchedNames.append(projects[idx].name) }
            } else {
                let newProject = ProjectMemory(name: name, updatedAt: Date(), entries: [entry])
                projects.insert(newProject, at: 0)
                if !touchedNames.contains(name) { touchedNames.append(name) }
            }
        }
        save()
        return touchedNames
    }

    @discardableResult
    func createProject(name: String) -> ProjectMemory {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleaned.isEmpty ? "未命名项目" : cleaned
        if let existing = projects.first(where: { $0.name.lowercased() == finalName.lowercased() }) {
            return existing
        }
        let p = ProjectMemory(name: finalName, updatedAt: Date(), entries: [])
        projects.insert(p, at: 0)
        save()
        return p
    }

    func renameProject(id: UUID, newName: String) {
        let cleaned = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let idx = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[idx].name = cleaned
        projects[idx].updatedAt = Date()
        save()
    }

    func deleteProject(id: UUID) {
        projects.removeAll { $0.id == id }
        save()
    }

    func updateEntry(projectID: UUID, entryID: UUID, topic: String, summary: String, changeNote: String, openItems: [String]) {
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }),
              let eIdx = projects[pIdx].entries.firstIndex(where: { $0.id == entryID }) else { return }
        projects[pIdx].entries[eIdx].topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        projects[pIdx].entries[eIdx].summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        projects[pIdx].entries[eIdx].changeNote = changeNote.trimmingCharacters(in: .whitespacesAndNewlines)
        projects[pIdx].entries[eIdx].openItems = openItems
        projects[pIdx].updatedAt = Date()
        save()
    }

    func moveEntry(entryID: UUID, from fromPID: UUID, to toPID: UUID) {
        guard fromPID != toPID,
              let fromIdx = projects.firstIndex(where: { $0.id == fromPID }),
              let eIdx = projects[fromIdx].entries.firstIndex(where: { $0.id == entryID }),
              let toIdx = projects.firstIndex(where: { $0.id == toPID }) else { return }
        let entry = projects[fromIdx].entries.remove(at: eIdx)
        projects[toIdx].entries.insert(entry, at: 0)
        projects[toIdx].updatedAt = Date()
        save()
    }

    func deleteEntry(entryID: UUID, from projectID: UUID) {
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[pIdx].entries.removeAll { $0.id == entryID }
        save()
    }
}

// MARK: - Follow-Up Items & Local Notification Reminders (待跟进与提醒)

struct FollowUpItem: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String
    var projectName: String = ""
    var sourceLabel: String = "手动"
    var dueDate: Date? = nil
    var remindEnabled: Bool = false
    var isCompleted: Bool = false
    var createdAt: Date = Date()
}

@MainActor
final class FollowUpStore: ObservableObject {
    @Published var items: [FollowUpItem] = []

    private let fileURL: URL
    private let bootstrappedKey = "MeetBrief.FollowUpBootstrapped.v1"

    var pendingCount: Int {
        items.filter { !$0.isCompleted }.count
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MeetBrief", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("followups.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([FollowUpItem].self, from: data) else {
            return
        }
        items = decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func bootstrapFromMemoryIfNeeded(_ projects: [ProjectMemory]) {
        guard !UserDefaults.standard.bool(forKey: bootstrappedKey) else { return }
        UserDefaults.standard.set(true, forKey: bootstrappedKey)
        for project in projects {
            for entry in project.entries {
                syncFromActionItems(entry.openItems, projectName: project.name, sourceLabel: entry.sourceType)
            }
        }
    }

    func syncFromActionItems(_ actionItems: [String], projectName: String, sourceLabel: String) {
        var changed = false
        for raw in actionItems {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let norm = cleaned.lowercased()
            let exists = items.contains { !$0.isCompleted && $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == norm }
            if !exists {
                items.insert(FollowUpItem(title: cleaned, projectName: projectName, sourceLabel: sourceLabel), at: 0)
                changed = true
            }
        }
        if changed { save() }
    }

    func add(title: String, projectName: String = "", sourceLabel: String = "手动", dueDate: Date? = nil, remindEnabled: Bool = false) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let item = FollowUpItem(title: cleaned, projectName: projectName, sourceLabel: sourceLabel, dueDate: dueDate, remindEnabled: remindEnabled)
        items.insert(item, at: 0)
        save()
        if remindEnabled, let d = dueDate {
            scheduleNotification(for: item, at: d)
        }
    }

    func toggleComplete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isCompleted.toggle()
        let updated = items[idx]
        save()
        if updated.isCompleted {
            cancelNotification(id: id)
        } else if updated.remindEnabled, let d = updated.dueDate, d > Date() {
            scheduleNotification(for: updated, at: d)
        }
    }

    func updateReminder(id: UUID, dueDate: Date?, remindEnabled: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].dueDate = dueDate
        items[idx].remindEnabled = remindEnabled
        let updated = items[idx]
        save()
        cancelNotification(id: id)
        if remindEnabled, let d = dueDate {
            scheduleNotification(for: updated, at: d)
        }
    }

    func delete(id: UUID) {
        cancelNotification(id: id)
        items.removeAll { $0.id == id }
        save()
    }

    private func scheduleNotification(for item: FollowUpItem, at date: Date) {
        let center = UNUserNotificationCenter.current()
        let itemID = item.id.uuidString
        let title = item.projectName.isEmpty ? "MeetBrief 待跟进提醒" : "待跟进 · \(item.projectName)"
        let body = item.title
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let req = UNNotificationRequest(identifier: "MeetBrief.FollowUp.\(itemID)", content: content, trigger: trigger)
            center.add(req, withCompletionHandler: nil)
        }
    }

    private func cancelNotification(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["MeetBrief.FollowUp.\(id.uuidString)"])
    }
}

// MARK: - API Usage & Estimated Token Store

struct ProviderUsageRecord: Codable, Equatable, Identifiable {
    var id: String { providerRaw }
    var providerRaw: String
    var callCount: Int = 0
    var estimatedInputTokens: Int = 0
    var estimatedOutputTokens: Int = 0
    var lastUsedAt: Date? = nil

    var totalTokens: Int { estimatedInputTokens + estimatedOutputTokens }
}

@MainActor
final class APIUsageStore: ObservableObject {
    @Published var records: [String: ProviderUsageRecord] = [:]

    private let fileURL: URL

    var totalCalls: Int {
        records.values.reduce(0) { $0 + $1.callCount }
    }

    var totalEstimatedTokens: Int {
        records.values.reduce(0) { $0 + $1.totalTokens }
    }

    var sortedRecords: [ProviderUsageRecord] {
        records.values.sorted { $0.callCount > $1.callCount }
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MeetBrief", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("api_usage.json")
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: ProviderUsageRecord].self, from: data) else { return }
        records = decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func record(provider: AIProvider, promptChars: Int, responseChars: Int) {
        let key = provider.rawValue
        var rec = records[key] ?? ProviderUsageRecord(providerRaw: key)
        rec.callCount += 1
        rec.estimatedInputTokens += max(1, Int(Double(promptChars) / 2.2))
        rec.estimatedOutputTokens += max(1, Int(Double(responseChars) / 2.2))
        rec.lastUsedAt = Date()
        records[key] = rec
        save()
    }

    func reset() {
        records = [:]
        save()
    }
}

// MARK: - Markdown Exporter (会议纪要一键导出)

enum MeetingMarkdownExporter {
    static func format(
        summary: MeetingSummaryResult,
        projectName: String? = nil,
        bookmarks: [MeetingBookmark] = [],
        transcript: String = ""
    ) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        var md: [String] = []
        md.append("# \(summary.headline)")
        md.append("")
        var meta: [String] = ["- **时间**：\(fmt.string(from: Date()))"]
        if let proj = projectName, !proj.isEmpty {
            meta.append("- **项目**：\(proj)")
        }
        md.append(contentsOf: meta)
        md.append("")

        if !summary.summaryPoints.isEmpty {
            md.append("## 核心结论")
            for p in summary.summaryPoints {
                md.append("- \(p)")
            }
            md.append("")
        }

        if !summary.memoryDiffNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            md.append("## 口径变化")
            md.append("> \(summary.memoryDiffNote)")
            md.append("")
        }

        if !summary.actionItems.isEmpty {
            md.append("## 待办行动项")
            md.append("| # | 事项 | 状态 |")
            md.append("| :-: | :--- | :-: |")
            for (idx, item) in summary.actionItems.enumerated() {
                let escaped = item.replacingOccurrences(of: "|", with: "\\|")
                md.append("| \(idx + 1) | \(escaped) | [ ] |")
            }
            md.append("")
        }

        if !bookmarks.isEmpty {
            md.append("## 重点书签")
            for bm in bookmarks {
                let note = bm.snippet.isEmpty ? bm.label : "\(bm.label) — \(bm.snippet)"
                md.append("- **[\(bm.formattedTime)]** \(note)")
            }
            md.append("")
        }

        let body = summary.translatedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            : summary.translatedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            md.append("## 会议译文 / 实录")
            md.append(body)
            md.append("")
        }

        return md.joined(separator: "\n")
    }

    static func format(entry: MemoryEntry, projectName: String) -> String {
        var md: [String] = []
        md.append("# \(entry.topic)")
        md.append("")
        md.append("- **项目**：\(projectName)")
        md.append("- **时间**：\(entry.dateLabel)")
        md.append("- **来源**：\(entry.sourceType)")
        md.append("")
        md.append("## 核心结论")
        md.append(entry.summary)
        md.append("")

        if !entry.changeNote.isEmpty {
            md.append("## 口径变化")
            md.append("> \(entry.changeNote)")
            md.append("")
        }

        if !entry.openItems.isEmpty {
            md.append("## 待办行动项")
            md.append("| # | 事项 | 状态 |")
            md.append("| :-: | :--- | :-: |")
            for (idx, item) in entry.openItems.enumerated() {
                let escaped = item.replacingOccurrences(of: "|", with: "\\|")
                md.append("| \(idx + 1) | \(escaped) | [ ] |")
            }
            md.append("")
        }

        if !entry.bookmarks.isEmpty {
            md.append("## 重点书签")
            for bm in entry.bookmarks {
                let note = bm.snippet.isEmpty ? bm.label : "\(bm.label) — \(bm.snippet)"
                md.append("- **[\(bm.formattedTime)]** \(note)")
            }
            md.append("")
        }

        if !entry.fullMinutes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            md.append("## 完整实录")
            md.append(entry.fullMinutes)
            md.append("")
        }

        return md.joined(separator: "\n")
    }

    @MainActor
    @discardableResult
    static func saveMarkdownFile(content: String, suggestedName: String) -> Bool {
        let panel = NSSavePanel()
        let safe = suggestedName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(safe.isEmpty ? "MeetBrief-纪要" : safe).md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Local JSON Data Backup & Restore

struct AppBackupPayload: Codable {
    var version: String = "1.2.0"
    var exportedAt: Date = Date()
    var projects: [ProjectMemory]
    var vocabItems: [VocabItem]
    var lookupCounts: [String: Int]
    var followUps: [FollowUpItem]
}

@MainActor
enum AppBackupManager {
    @discardableResult
    static func exportBackup(
        memoryStore: MemoryStore,
        vocabStore: VocabStore,
        followUpStore: FollowUpStore
    ) -> String? {
        let payload = AppBackupPayload(
            projects: memoryStore.projects,
            vocabItems: vocabStore.items,
            lookupCounts: vocabStore.lookupCounts,
            followUps: followUpStore.items
        )
        let panel = NSSavePanel()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmm"
        panel.nameFieldStringValue = "MeetBrief-Backup-\(fmt.string(from: Date())).json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            try data.write(to: url, options: .atomic)
            return "已导出备份：\(url.lastPathComponent)"
        } catch {
            return "导出失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    static func importBackup(
        memoryStore: MemoryStore,
        vocabStore: VocabStore,
        followUpStore: FollowUpStore
    ) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let data = try Data(contentsOf: url)
            let payload = try JSONDecoder().decode(AppBackupPayload.self, from: data)
            memoryStore.projects = payload.projects
            memoryStore.save()
            vocabStore.items = payload.vocabItems
            vocabStore.lookupCounts = payload.lookupCounts
            vocabStore.save()
            followUpStore.items = payload.followUps
            followUpStore.save()
            return "已恢复 \(payload.projects.count) 个项目、\(payload.vocabItems.count) 条词库、\(payload.followUps.count) 条待办"
        } catch {
            return "导入失败：\(error.localizedDescription)"
        }
    }
}

