import AVFoundation
import CryptoKit
import Foundation

// MARK: - Microsoft Edge Neural TTS (Sec-MS-GEC v2 + Clock Skew Calibration)

enum EdgeTTSError: LocalizedError {
    case invalidURL
    case emptyAudio
    case serverRejected(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无法构建 Edge TTS 连接地址"
        case .emptyAudio: return "Edge TTS 未返回音频数据"
        case .serverRejected(let code): return "服务端返回 HTTP \(code)"
        }
    }
}

final class EdgeTTSClient {
    private static let trustedClientToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    private static let chromiumVersion = "143.0.3650.75"
    private static let secMSGECVersion = "2-143.0.3650.75"
    private static let copyrightBytes = Array("Copyright (C) Microsoft Corporation. All rights reserved.".utf8)
    private static let windowUs: Int64 = 300_000_000
    private static let unixToFiletimeUs: Int64 = 11_644_473_600 * 1_000_000

    private static var clockSkewSeconds: TimeInterval = 0

    static func synthesize(text: String, voice: String, rate: String) async throws -> Data {
        do {
            return try await performSynthesize(text: text, voice: voice, rate: rate)
        } catch {
            // 首次失败时尝试通过 Bing 响应头校准时钟偏差，并重试一次
            await calibrateClockSkew()
            return try await performSynthesize(text: text, voice: voice, rate: rate)
        }
    }

    private static func performSynthesize(text: String, voice: String, rate: String) async throws -> Data {
        let connId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let secMSGEC = generateSecMSGECv2()
        let muid = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()

        let urlString = "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1"
            + "?TrustedClientToken=\(trustedClientToken)"
            + "&ConnectionId=\(connId)"
            + "&Sec-MS-GEC=\(secMSGEC)"
            + "&Sec-MS-GEC-Version=\(secMSGECVersion)"

        guard let url = URL(string: urlString) else {
            throw EdgeTTSError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        request.setValue(
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/\(chromiumVersion)",
            forHTTPHeaderField: "User-Agent"
        )
        let langHeader = voice.hasPrefix("zh-HK") ? "zh-HK,zh;q=0.9,en;q=0.8" : "en-US,en;q=0.9"
        request.setValue(langHeader, forHTTPHeaderField: "Accept-Language")
        request.setValue("muid=\(muid);", forHTTPHeaderField: "Cookie")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let task = session.webSocketTask(with: request)
        task.resume()

        let timestamp = jsDateString()
        let configMessage =
            "X-Timestamp:\(timestamp)\r\n"
            + "Content-Type:application/json; charset=utf-8\r\n"
            + "Path:speech.config\r\n\r\n"
            + "{\"context\":{\"synthesis\":{\"audio\":{\"metadataoptions\":{\"sentenceBoundaryEnabled\":\"false\",\"wordBoundaryEnabled\":\"false\"},\"outputFormat\":\"audio-24khz-48kbitrate-mono-mp3\"}}}}\r\n"

        try await task.send(.string(configMessage))

        let requestId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let escapedText = xmlEscape(text)
        let voiceParts = voice.split(separator: "-")
        let xmlLang = voiceParts.count >= 2 ? "\(voiceParts[0])-\(voiceParts[1])" : "en-US"
        let ssmlBody =
            "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='\(xmlLang)'>"
            + "<voice name='\(voice)'>"
            + "<prosody pitch='+0Hz' rate='\(rate)' volume='+0%'>\(escapedText)</prosody>"
            + "</voice></speak>"

        let ssmlMessage =
            "X-RequestId:\(requestId)\r\n"
            + "Content-Type:application/ssml+xml\r\n"
            + "X-Timestamp:\(timestamp)\r\n"
            + "Path:ssml\r\n\r\n"
            + ssmlBody

        try await task.send(.string(ssmlMessage))

        var audioData = Data()
        while true {
            let message = try await task.receive()
            switch message {
            case .string(let str):
                if str.contains("Path:turn.end") {
                    task.cancel(with: .normalClosure, reason: nil)
                    if audioData.isEmpty {
                        throw EdgeTTSError.emptyAudio
                    }
                    return audioData
                }
            case .data(let data):
                if data.count > 2 {
                    let headerLen = Int(data[0]) << 8 | Int(data[1])
                    let headerEnd = 2 + headerLen
                    if headerEnd < data.count {
                        let headerData = data.subdata(in: 2..<headerEnd)
                        if let headerStr = String(data: headerData, encoding: .utf8),
                           headerStr.contains("Path:audio") {
                            audioData.append(data.subdata(in: headerEnd..<data.count))
                        }
                    }
                }
            @unknown default:
                break
            }
        }
    }

    private static func calibrateClockSkew() async {
        guard let url = URL(string: "https://speech.platform.bing.com/") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 5
        guard let (_, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              let dateHeader = http.value(forHTTPHeaderField: "Date") else {
            return
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let serverDate = parser.date(from: dateHeader) {
            clockSkewSeconds = serverDate.timeIntervalSinceNow
        }
    }

    // MARK: - Sec-MS-GEC v2 Token Generation

    private static func generateSecMSGECv2() -> String {
        let adjustedNow = Date().timeIntervalSince1970 + clockSkewSeconds
        let unixUs = Int64(adjustedNow * 1_000_000.0)
        let chromiumUs = unixUs + unixToFiletimeUs
        let ticks = (chromiumUs / windowUs) * windowUs * 10
        let suffix = Array("\(ticks)\(trustedClientToken)".utf8)
        let payload = copyrightBytes + suffix
        let (cs64Hex, shaHex) = patentHash(payload)
        return "\(cs64Hex)-\(shaHex)"
    }

    private static func rol16(_ v: UInt32) -> UInt32 {
        return (v << 16) | (v >> 16)
    }

    private static func wordsLE4Even(_ bytes: [UInt8]) -> [UInt32] {
        var padded = bytes
        let rem = padded.count % 4
        if rem != 0 {
            padded.append(contentsOf: repeatElement(UInt8(0), count: 4 - rem))
        }
        guard !padded.isEmpty else { return [] }
        var words: [UInt32] = []
        words.reserveCapacity((padded.count / 4) + 1)
        var i = 0
        while i < padded.count {
            let w = UInt32(padded[i])
                | (UInt32(padded[i + 1]) << 8)
                | (UInt32(padded[i + 2]) << 16)
                | (UInt32(padded[i + 3]) << 24)
            words.append(w)
            i += 4
        }
        if words.count % 2 != 0 {
            words.append(0)
        }
        return words
    }

    private static func cs64WordSwap(_ words: [UInt32], _ keyWords: [UInt32]) -> (UInt32, UInt32) {
        let a = keyWords[0] | 1
        let b = keyWords[1] | 1
        var acc: UInt32 = 0
        var last: UInt32 = 0

        var i = 0
        while i + 1 < words.count {
            let x = words[i]
            let y = words[i + 1]

            var t = (rol16(x) &* 0xEF0569FB) &+ (x &* a)
            t = rol16(t)
            var q = t &* 0x76F50F34
            q = (rol16(q) &* 0xC3EFEA97) &+ q
            acc = acc &+ q

            t = (rol16(y) &* 0xC31713DB) &+ (y &* b)
            t = rol16(t)
            q = t &* 0x1881CE3C
            last = (rol16(q) &* 0x35BD1EC9) &+ q
            acc = acc &+ last

            i += 2
        }
        return (last, acc)
    }

    private static func cs64Reversible(_ words: [UInt32], _ keyWords: [UInt32]) -> (UInt32, UInt32) {
        let a = keyWords[0] | 1
        let b = keyWords[1] | 1
        var state: UInt32 = 0
        var acc: UInt32 = 0
        let constants: [UInt32] = [0xCF98B111, 0x87085B9F, 0x12CEB96D, 0x257E1D83]

        var i = 0
        while i + 1 < words.count {
            let x = words[i]
            let y = words[i + 1]

            state = (state &+ x) &* a
            for c in constants {
                state = rol16(state) &* c
            }
            var t = (y &+ state) &* b
            t = rol16(t) &* 0xA27416F5
            t = rol16(t) &* 0xD38396FF
            t = rol16(t)
            acc = acc &+ state
            state = rol16(t &* 0x7C932B89) &* 0xBFA49F69
            acc = acc &+ state

            i += 2
        }
        return (state, acc)
    }

    private static func patentHash(_ data: [UInt8]) -> (String, String) {
        let digest = Array(SHA256.hash(data: Data(data)))
        let dataWords = wordsLE4Even(data)
        let digestWords = wordsLE4Even(digest)

        let (x0, y0) = cs64WordSwap(dataWords, digestWords)
        let (x1, y1) = cs64Reversible(dataWords, digestWords)

        let u0 = x0 ^ x1
        let u1 = y0 ^ y1
        let cs64Bytes: [UInt8] = [
            UInt8(u0 & 0xFF), UInt8((u0 >> 8) & 0xFF), UInt8((u0 >> 16) & 0xFF), UInt8((u0 >> 24) & 0xFF),
            UInt8(u1 & 0xFF), UInt8((u1 >> 8) & 0xFF), UInt8((u1 >> 16) & 0xFF), UInt8((u1 >> 24) & 0xFF)
        ]

        let cs64Hex = cs64Bytes.map { String(format: "%02X", $0) }.joined()
        let shaHex = digest.map { String(format: "%02X", $0) }.joined()
        return (cs64Hex, shaHex)
    }

    private static func jsDateString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return formatter.string(from: Date().addingTimeInterval(clockSkewSeconds))
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

// MARK: - SpeechHelper (Edge Neural TTS + Cache + System High-Quality Fallback)

@MainActor
final class SpeechHelper: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    @Published var currentlySpeakingText: String?
    @Published var loadingText: String?
    @Published var lastStatusNote: String?
    @Published var lastEdgeErrorDetail: String?

    private var audioPlayer: AVAudioPlayer?
    private let fallbackSynthesizer = AVSpeechSynthesizer()
    private var currentTask: Task<Void, Never>?
    private var audioCache: [String: Data] = [:]
    private var hasNotifiedFallback = false

    override init() {
        super.init()
        fallbackSynthesizer.delegate = self
    }

    func speak(
        _ text: String,
        engine: TTSEngine = .edge,
        voice: String = "en-US-JennyNeural",
        rate: String = "-5%"
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if currentlySpeakingText == trimmed || loadingText == trimmed {
            stop()
            return
        }

        stop()

        if engine == .system {
            speakFallbackSystem(trimmed, rateString: rate)
            return
        }

        let cacheKey = "\(voice)|\(rate)|\(trimmed)"
        if let cached = audioCache[cacheKey] {
            playMP3(cached, text: trimmed)
            return
        }

        loadingText = trimmed

        currentTask = Task {
            do {
                let data = try await EdgeTTSClient.synthesize(text: trimmed, voice: voice, rate: rate)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.loadingText = nil
                    self.lastEdgeErrorDetail = nil
                    self.hasNotifiedFallback = false
                    self.audioCache[cacheKey] = data
                    self.playMP3(data, text: trimmed)
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.loadingText = nil
                    self.lastEdgeErrorDetail = error.localizedDescription
                    if !self.hasNotifiedFallback {
                        self.hasNotifiedFallback = true
                        self.lastStatusNote = "Edge 语音连接受限，已自动切回 macOS 本地语音"
                    }
                    self.speakFallbackSystem(trimmed, rateString: rate)
                }
            }
        }
    }

    func stop() {
        currentTask?.cancel()
        currentTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        if fallbackSynthesizer.isSpeaking {
            fallbackSynthesizer.stopSpeaking(at: .immediate)
        }
        currentlySpeakingText = nil
        loadingText = nil
    }

    private func playMP3(_ data: Data, text: String) {
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.prepareToPlay()
            self.audioPlayer = player
            self.currentlySpeakingText = text
            player.play()
        } catch {
            speakFallbackSystem(text, rateString: "-5%")
        }
    }

    private func speakFallbackSystem(_ text: String, rateString: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = bestSystemEnglishVoice()
        switch rateString {
        case "-15%": utterance.rate = 0.42
        case "-5%": utterance.rate = 0.47
        case "+0%": utterance.rate = 0.50
        case "+10%": utterance.rate = 0.54
        default: utterance.rate = 0.47
        }
        currentlySpeakingText = text
        fallbackSynthesizer.speak(utterance)
    }

    func bestSystemVoiceDescription() -> String {
        guard let v = bestSystemEnglishVoice() else { return "系统默认" }
        let tier: String
        switch v.quality {
        case .premium: tier = "Premium 顶级"
        case .enhanced: tier = "Enhanced 增强"
        default: tier = "标准"
        }
        return "\(v.name)（\(tier)）"
    }

    private func bestSystemEnglishVoice() -> AVSpeechSynthesisVoice? {
        let enVoices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en-US") }
        if let premium = enVoices.first(where: { $0.quality == .premium }) { return premium }
        if let enhanced = enVoices.first(where: { $0.quality == .enhanced }) { return enhanced }
        return AVSpeechSynthesisVoice(language: "en-US")
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.currentlySpeakingText = nil
            self.audioPlayer = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.currentlySpeakingText = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.currentlySpeakingText = nil
        }
    }
}
