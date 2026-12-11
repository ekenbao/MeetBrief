import Foundation

enum AIServiceError: LocalizedError {
    case invalidURL
    case httpError(Int, String)
    case invalidResponse
    case decodingFailed(String)
    case custom(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "API 地址格式不正确，请检查设置。"
        case .httpError(let code, let body):
            let preview = String(body.prefix(240))
            return "请求失败 (HTTP \(code))：\(preview)"
        case .invalidResponse:
            return "模型没有返回有效内容。"
        case .decodingFailed(let detail):
            return "解析模型输出失败：\(detail)"
        case .custom(let msg):
            return msg
        }
    }
}

struct AIService {
    static let sampleDocument = """
    Subject: Q4 Checkout Redesign - Scope Alignment & Edge Cases

    Hi team,
    Following up on yesterday's sync, we'd like to lock down the scope for the Q4 checkout redesign before engineering kicks off next Monday.

    Key updates:
    1. We are deferring the multi-currency toggle to Q1 due to backend dependencies.
    2. Please ensure the error states for expired promo codes and intermittent network timeouts are clearly covered in the handoff specs.
    3. Legal flagged that the auto-renewal disclaimer must appear above the fold without requiring users to scroll.

    Could design share the updated prototype by Thursday EOD so we can sign off during Friday's triage?
    """

    static func analyzeDocument(_ text: String, memoryContext: String = "", settings: AISettings) async throws -> DocAnalysisResult {
        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 550_000_000)
            return demoDocAnalysis(for: text)
        }

        let memorySection = memoryContext.isEmpty ? "暂无历史项目记忆。" : memoryContext

        let prompt = """
        你是一名面向中国职场人的资深双语沟通助手，具备跨会议/跨文档的项目记忆整理能力。请阅读以下工作文档（可能是英文、中文或中英混排），结合【历史项目记忆】自动判断主语言、完成提炼互译、识别与历史记录的关联或变动，并自动拆分归类到对应项目，严格只返回合法 JSON（不要 Markdown 代码块）：
        {
          "translationDirection": "英译中 或 中译英",
          "summaryPoints": ["核心结论1（大白话中文，1句话）", "核心结论2", "核心结论3"],
          "actionItems": ["需要关注或执行的行动项1（中文，带时间节点或交付物）"],
          "fullTranslation": "若原文以英文为主，输出准确流畅的完整中文译文；若原文以中文为主，输出自然地道、可直接用于职场邮件/汇报的完整英文译文（保留原有段落与换行）",
          "keyTerms": [
            {
              "term": "英文核心词/短语（若原文为中文，则给出开会讲这段内容最地道的英文表达）",
              "phonetic": "简明音标，如 /ˌsɪŋk/",
              "plainMeaning": "结合当前文档语境的大白话中文解释",
              "example": "一句职场常用英文例句"
            }
          ],
          "meetingContextSnippet": "一段 2-3 句话的中文会议背景摘要，方便直接带去开会",
          "memoryDiffNote": "如果与历史项目记忆有关联、口径变更或旧问题闭环，用1-2句话说明；如果完全是新事项则留空字符串",
          "memoryUpdates": [
            {
              "projectName": "优先复用历史记忆中已有的准确项目名；若为新项目则起一个简短清晰的项目名（如：Q4 结账页改版）",
              "topic": "具体议题名称（若一篇文档穿插多个独立议题/项目，请拆成多条 memoryUpdates）",
              "summary": "1-2句话沉淀本次结论或进展",
              "openItems": ["未决事项或待跟进项"],
              "changeNote": "相对历史记录的变化（无历史则留空）"
            }
          ]
        }

        【历史项目记忆】：
        \(memorySection)

        【本次文档内容】：
        \(text)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        do {
            return try JSONDecoder().decode(DocAnalysisResult.self, from: data)
        } catch {
            throw AIServiceError.decodingFailed(error.localizedDescription)
        }
    }

    static func quickTranslate(_ text: String, directionHint: String, settings: AISettings) async throws -> QuickTranslateResult {
        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 350_000_000)
            return demoQuickTranslate(for: text, directionHint: directionHint)
        }

        let directionRule: String
        switch directionHint {
        case "英译中": directionRule = "必须翻译成自然地道的中文。"
        case "中译英": directionRule = "必须翻译成地道简洁的职场英文。"
        default: directionRule = "自动判断语言：如果输入是英文就译成中文；如果是中文就译成地道职场英文。"
        }

        let prompt = """
        你是一名面向香港/中国职场人的中英双语翻译与词典助手。\(directionRule)
        请严格只返回合法 JSON（不要 Markdown 代码块或多余文字）：
        {
          "direction": "英译中 或 中译英",
          "translatedText": "准确、自然的翻译结果",
          "englishTerm": "对应的英文词/短语/核心表达（英译中时填原文里的核心英文词或整句；中译英时填译出的英文表达，方便朗读与收录词库）",
          "phonetic": "如果是单词或短语，给出音标如 /rɪˈvɜːrt/；如果是长句则留空字符串",
          "usageNote": "1句简短职场用法/语境提示（如果是简单长句可留空）",
          "example": "1句简短职场英文例句（如果是长段翻译可留空）"
        }

        待翻译内容：
        \(text)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        do {
            return try JSONDecoder().decode(QuickTranslateResult.self, from: data)
        } catch {
            throw AIServiceError.decodingFailed(error.localizedDescription)
        }
    }

    static func translateTranscriptChunk(_ text: String, projectContext: String = "", settings: AISettings) async throws -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }

        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 220_000_000)
            return demoTranslateTranscriptChunk(cleaned)
        }

        let contextBlock = projectContext.isEmpty ? "" : "\n【项目术语与背景（请按此准确理解专有名词与缩写）】：\n\(projectContext)\n"

        let prompt = """
        你是一名实时会议同声传译助手。请把以下会议转写内容（可能是纯英文、香港粤语或粤英夹杂）翻译成【100% 纯简体中文】。
        严格要求：
        1. 若原文包含 [MM:SS] 时间戳或 [对方] / [我] 角色前缀，必须原样保留并保持换行一一对应。
        2. 必须把所有英文单词、英文短语、职场缩写（例如 quick sync、align、handoff、EOD、COB、UAT、QA、API、regression、above the fold、fallback、token、scope、sign off、revert、loading state、empty state、edge case、blocker、prototype 等）以及粤语口语词全部意译成自然通顺的简体中文，译文中禁止夹杂英文词汇。
        3. 严格只返回合法 JSON（不要 Markdown 代码块）：
        {
          "translation": "纯简体中文译文"
        }
        \(contextBlock)
        待翻译转写内容：
        \(cleaned)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        struct Wrapper: Codable { var translation: String }
        do {
            return try JSONDecoder().decode(Wrapper.self, from: data).translation.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            throw AIServiceError.decodingFailed(error.localizedDescription)
        }
    }

    static func generateCantoneseEnglishDemoDialogue(recentTopics: [String], settings: AISettings) async throws -> (title: String, lines: [(role: SpeakerRole, text: String)]) {
        let seedTopics = [
            "UMP Member App 首頁改版與模組優先級",
            "診所搜尋列表篩選抽屜與定位權限",
            "收據上傳 OCR 識別超時與手動兜底",
            "TPA 門診理賠表單與醫療單據校驗",
            "設計系統 Dark Mode 顏色變數同步",
            "多語言切換（繁簡英）文案排版溢出",
            "App 登入流程生物識別與短訊驗證碼",
            "預約提醒推送與日曆同步互動細節",
            "首屏載入效能骨架屏與弱網空狀態",
            "電子會員卡離線二維碼與亮度自動調高",
            "支付頁面異常重試與優惠碼失效提示",
            "客服工單反饋彈窗與截圖上傳體驗",
            "iOS 與 Android 雙端介面走查差異收斂",
            "下季度產品路線圖排期與資源依賴對齊",
            "官網改版合規免責聲明與首屏按鈕佈局",
            "第三方地圖升級兼容與門店聚合標記"
        ]
        let freshPool = seedTopics.filter { !recentTopics.contains($0) }
        let pickedTopic = (freshPool.isEmpty ? seedTopics : freshPool).randomElement() ?? seedTopics[0]

        let prompt = """
        你正在生成一段極度地道的香港互聯網/產品設計團隊 Teams 會議對話，將直接交給香港粵語語音引擎（zh-HK）朗讀。
        主題：\(pickedTopic)（隨機種子：\(Int.random(in: 1000...9999))）
        嚴格要求：
        1. 粵語部分必須全部使用【香港繁體粵語正字】與真實香港口語（例如：早晨各位、今朝、啱啱、睇吓、傾吓、唔好、唔會、冇問題、搞掂、呢個、嗰邊、幫手、補返、跟進返、聽朝、佢哋、我哋），絕對禁止出現普通話書面語或簡體字（禁寫：今天、刚刚、一下、把、我们、没有、这、说）。
        2. 自然夾雜香港職場高頻英文詞（如 quick sync、align、handoff、edge case、fallback、sign off、EOD、UAT、regression、blocker、scope、revert 等），每句 1-3 個英文詞即可，方便語音自然過渡。
        3. 生成 4 句交替對話，role 嚴格交替為 "remote"（對方）同 "local"（我），每句 18-36 字。
        4. 嚴格只返回合法 JSON（不要 Markdown 代碼塊）：
        {
          "title": "簡短中文主題名（8字內）",
          "lines": [
            { "role": "remote", "text": "第一句香港繁體粵英夾雜台詞" },
            { "role": "local", "text": "第二句香港繁體粵英夾雜台詞" },
            { "role": "remote", "text": "第三句香港繁體粵英夾雜台詞" },
            { "role": "local", "text": "第四句香港繁體粵英夾雜台詞" }
          ]
        }
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        struct LineDTO: Codable { var role: String; var text: String }
        struct Wrapper: Codable { var title: String; var lines: [LineDTO] }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        let mapped: [(role: SpeakerRole, text: String)] = decoded.lines.compactMap { item in
            let t = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return nil }
            let r: SpeakerRole = (item.role.lowercased() == "local") ? .local : .remote
            return (r, t)
        }
        guard !mapped.isEmpty else { throw AIServiceError.invalidResponse }
        return (decoded.title.isEmpty ? pickedTopic : decoded.title, mapped)
    }

    private static func demoTranslateTranscriptChunk(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let pairs: [(keyword: String, zh: String)] = [
            ("clinic search", "[对方] 大家早，今天这个快速同步主要想对齐一下新版本首页和诊所搜索的界面交付。"),
            ("filter drawer", "[我] 收到，我刚才已经更新了设计稿，筛选抽屉的加载态和空状态都补齐了。"),
            ("skeleton screen", "[对方] 另外后端提醒接口响应有时延迟偏高，所以骨架屏一定要加上去。"),
            ("freeze design", "[我] 没问题，我们周五下班前锁定设计稿，下周一正式启动。"),
            ("receipt upload", "[对方] 大家好，刚才验收测试发现单据上传那边有个回退问题，识别完成后有时会超时。"),
            ("retry banner", "[我] 收到，我会补一个重试提示条和手动输入兜底，确保用户不会卡死。"),
            ("Figma spec", "[对方] 好，麻烦今天下班前更新一下设计标注，测试明早要复测。"),
            ("ping 返 QA", "[我] 收到，我改完立刻在群里通知测试和你确认。"),
            ("above the fold", "[对方] 客户看完上轮原型整体很满意，但想把主按钮调回首屏可见区域。"),
            ("disclaimer", "[我] 明白，另外合规要求免责声明字号不能小于十二磅，我会重新平衡间距。"),
            ("layout option", "[对方] 好的，你出两个排版方案，明天站会给大家做最终拍板。"),
            ("breakpoint", "[我] 没问题，我把手机端和桌面端两个尺寸版本都准备好给大家选。"),
            ("put on hold", "[对方] 这个迭代范围比较紧，多语言切换可能会先搁置到下个版本。"),
            ("touch base", "[我] 收到，那我在当前版本先隐藏切换入口，等下周再碰头确认排期。"),
            ("placeholder text", "[对方] 另外文案那边还在等法务回复，暂时先用占位文案顶着。"),
            ("pending final copy", "[我] 明白，我会在设计稿里标清楚哪几段还在等最终定稿文案。"),
            ("color token", "[对方] 研发刚才问什么时候能交齐深色模式的颜色变量和最新应用图标资源。"),
            ("contrast ratio", "[我] 我差不多导出完了，对比度全部按照无障碍标准核对过。"),
            ("safe zone", "[对方] 太好了，记得顺手检查一下安卓自适应图标的安全边距别切边。"),
            ("三點前", "[我] 放心，今天下午三点前上传到协作平台和设计稿通知大家。"),
            ("claim form", "[对方] 诊所同事反映理赔表单填完后，提交按钮在小屏上有时会被键盘遮住。"),
            ("sticky footer", "[我] 好提议，我把底部固定栏改成跟随滚动的样式，键盘弹起时会自动顶上去。"),
            ("validation error", "[对方] 还有校验错误提示最好直接显示在输入框下方，别用弹窗一闪而过。"),
            ("interactive prototype", "[我] 收到，我今天做好可交互原型带你过一遍。"),
            ("e-card QR code", "[对方] 有些长者用户到了诊所地下室没网络，打不开电子会员卡二维码，这种边界情况怎么处理？"),
            ("local cache", "[我] 我建议加一个本地缓存，就算离线也能正常显示最近一次同步的二维码。"),
            ("screen brightness", "[对方] 好主意，顺便在打开会员卡时自动调高屏幕亮度，方便前台扫码枪一扫即中。"),
            ("兩邊一齊做", "[我] 同意，我写进交付说明里让苹果和安卓两端一起实现。"),
            ("rate limit", "[对方] 最近收到几条反馈说短信验证码延迟，用户连点重发触发了频率限制。"),
            ("countdown timer", "[我] 明白，我补一个六十秒倒计时和清晰提示，同时引导大家开启面容快捷登录。"),
            ("smooth fallback", "[对方] 如果面容识别连续失败三次，记得要平滑切回密码输入，别陷入死循环。"),
            ("error recovery flow", "[我] 收到谢谢，我把完整的异常恢复流程图画好给测试。"),
            ("no-show rate", "[对方] 产品想在预约成功页面加一个添加到日历的按钮，降低病人爽约率。"),
            ("pre-prompt", "[我] 可以，顺便加一个推送权限前置说明，讲清楚是用来提醒复诊的。"),
            ("簡短直接", "[对方] 好主意，这个前置说明文案记得简短直接，不要长篇大论。"),
            ("兩版文案", "[我] 收到，我把繁体和英文两版文案整理好，明早放上去评审。"),
            ("疊埋一齊", "[对方] 中环和旺角的诊所太密集，地图上的标记全叠在一起，用户很难点中。"),
            ("marker clustering", "[我] 我会改用标记聚合，放大后再展开显示，点击还能直接弹出诊所预览卡片。"),
            ("location permission", "[对方] 如果用户拒绝了定位权限呢？记得给一个快捷入口手动选择地区。"),
            ("港九新界", "[我] 没问题，默认回退到港九新界地区筛选，体验不会断层。"),
            ("bottom sheet", "[对方] 刚才做完设计走查，发现安卓底部抽屉的圆角和阴影跟苹果端不一致。"),
            ("truncation", "[我] 我刚才也注意到了，另外大字号模式下文字行高也有轻微截断。"),
            ("visual bug", "[对方] 我已经建了工单把这些视觉缺陷都列出来了，你有空帮忙标一下优先级。"),
            ("P0", "[我] 好的，我吃完午饭立刻分诊排优先级，优先把最高级问题全修掉。"),
            ("attach screenshot", "[对方] 客服团队说用户报障经常讲不清哪页出错，想在反馈弹窗支持直接附加截图。"),
            ("multi-image picker", "[我] 收到，我可以做一个多图选择器，最多上传三张图，顺便加上进度条和删除按钮。"),
            ("4G", "[对方] 记得先压缩再上传，免得用户用移动网络传高清图等到超时。"),
            ("file size limit", "[我] 明白，我会和后端对齐最大文件体积限制以及错误提示条文案。")
        ]
        let mapped = lines.map { line -> String in
            for pair in pairs where line.localizedCaseInsensitiveContains(pair.keyword) {
                return pair.zh
            }
            return "\(line)（配置 API Key 后实时译为纯简体中文）"
        }
        return mapped.joined(separator: "\n")
    }

    private static func demoQuickTranslate(for text: String, directionHint: String) -> QuickTranslateResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        // 命中香港职场内置词时直接给出精准释义
        if let hit = HKWorkplaceDefaults.items.first(where: { $0.term.lowercased() == lower || $0.term.lowercased().contains(lower) }) {
            return QuickTranslateResult(
                direction: "英译中",
                translatedText: hit.plainMeaning,
                englishTerm: hit.term,
                phonetic: hit.phonetic,
                usageNote: "香港职场高频表达（演示模式命中内置词库）",
                example: hit.example
            )
        }

        let chineseCount = trimmed.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let isChinese = directionHint == "中译英" || (directionHint == "自动互译" && chineseCount > max(1, trimmed.count / 4))

        if isChinese {
            return QuickTranslateResult(
                direction: "中译英",
                translatedText: "Could you please take a look and revert by EOD?（演示模式示例译文，配置 MiMo / Gemini API Key 后即可实时翻译任意内容）",
                englishTerm: "Could you please take a look and revert by EOD?",
                phonetic: "",
                usageNote: "演示模式：填上小米 MiMo 或 Gemini Key 即可实时中译英",
                example: "Please revert with your comments by EOD."
            )
        } else {
            return QuickTranslateResult(
                direction: "英译中",
                translatedText: "「\(trimmed)」的职场含义解释（演示模式示例，配置 MiMo / Gemini API Key 后即可实时精准翻译）",
                englishTerm: trimmed,
                phonetic: "",
                usageNote: "演示模式：反复查同一个词 2 次会自动收录到「我的词库」",
                example: "Let's align on this before we sign off."
            )
        }
    }

    static func generateMeetingReplies(context: String, userIntent: String, settings: AISettings) async throws -> MeetingPrepResult {
        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 500_000_000)
            return demoMeetingPrep(context: context, userIntent: userIntent)
        }

        let prompt = """
        你是一名实时英文会议“嘴替”教练。用户英语基础较弱，需要简短、自然、好念出口的职场英文口语（避免生僻词和超长从句）。
        请结合【会议背景】和【用户现在想表达的意思/对方刚问的问题】，严格只返回合法 JSON（不要 Markdown 代码块）：
        {
          "likelyQuestions": [
            "对方可能会接着追问的1句英文问题（附简短中文意思）",
            "对方可能会接着追问的另1句英文问题（附简短中文意思）"
          ],
          "replies": [
            {
              "tone": "稳妥推进",
              "english": "简短地道、好上口的英文口语（1-2句）",
              "chinese": "对应的自然中文意思",
              "tip": "重音或语气小贴士（10-20字中文）"
            },
            {
              "tone": "委婉缓冲",
              "english": "...",
              "chinese": "...",
              "tip": "..."
            },
            {
              "tone": "直接确认",
              "english": "...",
              "chinese": "...",
              "tip": "..."
            }
          ]
        }

        【会议背景】：
        \(context.isEmpty ? "常规跨团队英文工作同步会" : context)

        【用户想表达 / 对方刚说的话】：
        \(userIntent)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        do {
            return try JSONDecoder().decode(MeetingPrepResult.self, from: data)
        } catch {
            throw AIServiceError.decodingFailed(error.localizedDescription)
        }
    }

    static func suggestAutoReplies(transcript: String, meetingContext: String = "", settings: AISettings) async throws -> [MeetingReplyOption] {
        let tail = String(transcript.trimmingCharacters(in: .whitespacesAndNewlines).suffix(650))
        guard !tail.isEmpty else { return [] }

        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 280_000_000)
            return demoAutoReplies(for: tail)
        }

        let prompt = """
        你是一名实时英文会议助手。用户正在开会，没时间操作界面，只需要瞟一眼就能直接开口说。
        对话记录中可能带有角色标记：[对方] 表示远程参会者（Teams/Zoom 系统音频），[我] 表示用户本人（麦克风）。
        请根据【最新会议对话】（重点回应 [对方] 刚说的内容），预测用户 [我] 此刻最可能用到的 3 句简短、地道、好念出口的英文回复（每句 1 句话，不要生僻词），并附简短中文意思。严格只返回合法 JSON（不要 Markdown 代码块）：
        {
          "replies": [
            { "tone": "确认", "english": "简短英文回复1", "chinese": "对应中文意思1", "tip": "" },
            { "tone": "跟进", "english": "简短英文回复2", "chinese": "对应中文意思2", "tip": "" },
            { "tone": "缓冲", "english": "简短英文回复3", "chinese": "对应中文意思3", "tip": "" }
          ]
        }

        \(meetingContext.isEmpty ? "" : "【会议背景】：\(meetingContext)\n")【最新会议对话】：
        \(tail)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        struct Wrapper: Codable { var replies: [MeetingReplyOption] }
        do {
            return try JSONDecoder().decode(Wrapper.self, from: data).replies
        } catch {
            throw AIServiceError.decodingFailed(error.localizedDescription)
        }
    }

    private static func demoAutoReplies(for tail: String) -> [MeetingReplyOption] {
        let lower = tail.lowercased()
        if lower.contains("freeze") || lower.contains("kick off") || lower.contains("cob") || lower.contains("eod") {
            return [
                MeetingReplyOption(
                    tone: "确认冻结",
                    english: "Sounds good—I'll freeze the Figma file by Friday COB so we're ready to kick off Monday.",
                    chinese: "没问题，我周五下班前锁定 Figma 稿，保证下周一准时启动。",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "留出缓冲",
                    english: "I'll lock the main screens by Friday afternoon and double-check any edge cases before Monday.",
                    chinese: "我周五下午先定主页面，周一前再把边界细节核对一遍。",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "无其他意见",
                    english: "Noted with thanks. No other feedback from my side.",
                    chinese: "收到谢谢，我这边没有其他问题了。",
                    tip: ""
                )
            ]
        } else if lower.contains("skeleton") || lower.contains("latency") || lower.contains("api") {
            return [
                MeetingReplyOption(
                    tone: "确认补齐",
                    english: "Got it—I'll add a lightweight skeleton screen for the clinic list to handle the API latency.",
                    chinese: "明白，我给诊所列表补一套轻量骨架屏，盖住接口加载延迟。",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "确认超时态",
                    english: "Should we also show a retry button if the API takes more than five seconds?",
                    chinese: "如果接口超过五秒还没返回，我们要不要也加个重试按钮？",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "同步时间",
                    english: "I already have a skeleton component in the design system, so it'll be quick to add.",
                    chinese: "设计系统里现成有骨架屏组件，加上去很快。",
                    tip: ""
                )
            ]
        } else if lower.contains("empty state") || lower.contains("loading") || lower.contains("filter") {
            return [
                MeetingReplyOption(
                    tone: "确认范围",
                    english: "Sure, I'll add both the loading and empty states for the filter drawer in Figma.",
                    chinese: "好的，我把筛选抽屉的加载态和空状态都补进 Figma。",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "确认文案",
                    english: "Could product share the exact copy for the empty state when no clinics match?",
                    chinese: "产品这边能给一下“搜不到诊所”时具体的空状态文案吗？",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "快速对齐",
                    english: "Noted—I'll update that section and ping you in Teams once it's ready.",
                    chinese: "收到，我补完那一块就在 Teams 敲你确认。",
                    tip: ""
                )
            ]
        } else {
            return [
                MeetingReplyOption(
                    tone: "准备演示",
                    english: "Morning everyone—let me share my screen and walk through the UI handoff.",
                    chinese: "大家早，我共享屏幕带大家过一遍这次的 UI 交付稿。",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "汇报进展",
                    english: "The home screen and clinic search flows are ready; I'm just finalizing a few states.",
                    chinese: "首页和诊所搜索主流程都好了，正在收尾几个状态页。",
                    tip: ""
                ),
                MeetingReplyOption(
                    tone: "听漏缓冲",
                    english: "Sorry, could you say that last part again a bit slower?",
                    chinese: "不好意思，最后那部分可以再慢一点说一遍吗？",
                    tip: ""
                )
            ]
        }
    }

    static func summarizeMeetingTranscript(_ transcript: String, memoryContext: String = "", settings: AISettings) async throws -> MeetingSummaryResult {
        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 500_000_000)
            return demoMeetingSummary(for: transcript)
        }

        let memorySection = memoryContext.isEmpty ? "暂无历史项目记忆。" : memoryContext

        let prompt = """
        你是一名熟悉香港职场「粤英夹杂」沟通习惯的资深会议纪要助手，具备跨会议项目记忆整理能力。以下是 Teams 会议的语音转写原文（以粤语为主并夹杂大量英文职场词，可能存在粤语口语词以及英文词被语音识别错写成谐音字的情况；原文中 [对方] 代表远程参会者，[我] 代表用户本人，请据此准确区分谁承诺了哪些待办事项）。
        请结合【历史项目记忆】自动纠错还原，整理成清晰、专业的书面简体中文会后总结；如果一次会议穿插讨论了多个议题或项目，请在 memoryUpdates 里自动拆成多条分别归类，严格只返回合法 JSON（不要 Markdown 代码块）：
        {
          "headline": "一句话概括本次会议主题（书面中文）",
          "summaryPoints": ["核心讨论结论1（清晰书面中文，关键英文术语可保留括注）", "核心结论2", "核心结论3"],
          "actionItems": ["明确待办/负责人/时间点（书面中文）"],
          "translatedTranscript": "将粤英夹杂转写原文纠错、去口水话并整理通顺后的完整书面中文纪要（分段清晰）",
          "keyTerms": [
            {
              "term": "会议里出现的高频英文职场词/短语",
              "phonetic": "简明音标",
              "plainMeaning": "结合会议语境的大白话解释",
              "example": "简短职场例句"
            }
          ],
          "memoryDiffNote": "如果与历史项目记忆有关联、口径变更或旧问题闭环，用1-2句话说明；若无则留空",
          "memoryUpdates": [
            {
              "projectName": "优先复用历史记忆中已有项目名；若为新项目则起简短清晰的项目名",
              "topic": "具体议题名称（多议题请拆成多条）",
              "summary": "1-2句话沉淀本次结论或进展",
              "openItems": ["待跟进项"],
              "changeNote": "相对历史记录的变化（无历史则留空）"
            }
          ]
        }

        【历史项目记忆】：
        \(memorySection)

        【本次会议转写原文】：
        \(transcript)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        do {
            return try JSONDecoder().decode(MeetingSummaryResult.self, from: data)
        } catch {
            throw AIServiceError.decodingFailed(error.localizedDescription)
        }
    }

    private static func demoMeetingSummary(for transcript: String) -> MeetingSummaryResult {
        MeetingSummaryResult(
            headline: "Teams 会议纪要与行动项整理（演示模式）",
            summaryPoints: [
                "已收到 \(transcript.count) 字符的会议原文转写稿；配置小米 MiMo 或 Gemini Key 后可对真实 Teams 会议一键生成精准中文纪要。",
                "本轮同步重点：确认了迭代范围、上线前异常处理与跨团队交付节点。",
                "对尚未拍板的细节，各方同意会后私下（offline）进一步确认并在明天 EOD 前反馈。"
            ],
            actionItems: [
                "整理本次会议确认的修改点并在周四 EOD 前更新同步。",
                "跟进相关接口方确认最终口径（follow up & align）。"
            ],
            translatedTranscript: "【演示模式译文预览】\n接入小米 MiMo（mimo-v2.6-flash）或 Gemini 后，这里会把你的完整会议英文转写稿自动纠错断句，并翻译成通顺的中文逐段纪要。",
            keyTerms: [
                VocabItem(
                    term: "take this offline",
                    phonetic: "/teɪk ðɪs ˈɒflaɪn/",
                    plainMeaning: "会后私下再聊细节，不占用大家开会时间",
                    example: "Let's take this offline after the Teams call.",
                    sourceTag: "会议纪要"
                )
            ],
            memoryDiffNote: "演示模式：已自动归类到「Teams 会议示例项目」，下次再开同类会议会自动关联对比。",
            memoryUpdates: [
                MemoryExtractionUpdate(
                    projectName: "Teams 会议示例项目",
                    topic: "迭代范围与异常态同步",
                    summary: "确认本轮迭代核心交付节点，未决细节会后私下对齐并在明天 EOD 前反馈。",
                    openItems: ["周四 EOD 前同步更新稿", "跟进接口方确认最终口径"],
                    changeNote: ""
                )
            ]
        )
    }

    private static func callLLM(prompt: String, settings: AISettings) async throws -> String {
        let output: String
        switch settings.provider {
        case .mimo:
            output = try await callMiMo(prompt: prompt, settings: settings)
        case .gemini:
            output = try await callGemini(prompt: prompt, settings: settings)
        case .openAICompatible:
            output = try await callOpenAICompatible(prompt: prompt, settings: settings)
        }
        await MainActor.run {
            AppRuntime.shared.usageStore.record(
                provider: settings.provider,
                promptChars: prompt.count,
                responseChars: output.count
            )
        }
        return output
    }

    // MARK: - High-Accuracy Audio Re-transcription & Transcript Polish (All APIs + Local Whisper)

    static func canAutoRetranscribeAudio(settings: AISettings, hasTranscript: Bool = false) -> Bool {
        if settings.provider == .gemini && settings.isConfigured {
            return true
        }
        if let bin = findLocalWhisperBinary() {
            if bin.hasSuffix("whisper-cli") {
                if findLocalWhisperModel() != nil { return true }
            } else {
                return true
            }
        }
        return hasTranscript
    }

    static func transcribeAudioHighAccuracy(
        fileURL: URL?,
        existingTranscript: String = "",
        languageHint: String = "香港粤语与英语混合",
        projectContext: String = "",
        settings: AISettings
    ) async throws -> String {
        let hasValidFile = fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let cleanedExisting = existingTranscript.trimmingCharacters(in: .whitespacesAndNewlines)

        // Path A: Gemini native multimodal audio understanding (direct audio listening)
        if settings.provider == .gemini && settings.isConfigured, let url = fileURL, hasValidFile {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int64, size <= 18 * 1024 * 1024, size > 8_192 {
                return try await transcribeAudioWithGemini(
                    fileURL: url,
                    languageHint: languageHint,
                    projectContext: projectContext,
                    settings: settings
                )
            }
        }

        // Path B: Local whisper-cli (with ggml model) or Python whisper
        if let url = fileURL, hasValidFile, let localWhisper = findLocalWhisperBinary() {
            let canRunWhisper = !localWhisper.hasSuffix("whisper-cli") || findLocalWhisperModel() != nil
            if canRunWhisper {
                let rawWhisper = try await transcribeAudioWithLocalWhisper(
                    binaryPath: localWhisper,
                    fileURL: url,
                    languageHint: languageHint
                )
                if settings.isConfigured && !rawWhisper.isEmpty {
                    return (try? await polishTranscriptHighAccuracy(
                        transcript: rawWhisper,
                        languageHint: languageHint,
                        projectContext: projectContext,
                        settings: settings
                    )) ?? rawWhisper
                }
                return rawWhisper
            }
        }

        // Path C: Use whichever API the user configured (MiMo / OpenAI-compatible / Gemini / Demo) to high-accuracy polish the transcript
        if !cleanedExisting.isEmpty {
            return try await polishTranscriptHighAccuracy(
                transcript: cleanedExisting,
                languageHint: languageHint,
                projectContext: projectContext,
                settings: settings
            )
        }

        throw AIServiceError.custom("没有可用于高精度重写的录音或转写内容。")
    }

    /// 调用用户当前配置的任意大模型 API（MiMo / Gemini / OpenAI 兼容）对实时转写稿做高精度纠错与重写
    static func polishTranscriptHighAccuracy(
        transcript: String,
        languageHint: String = "香港粤语与英语混合",
        projectContext: String = "",
        settings: AISettings
    ) async throws -> String {
        let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }

        guard settings.isConfigured else {
            try await Task.sleep(nanoseconds: 650_000_000)
            let lines = cleaned.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { line -> String in
                    var s = line
                        .replacingOccurrences(of: "  ", with: " ")
                        .replacingOccurrences(of: " ,", with: "，")
                    if !s.hasSuffix("。") && !s.hasSuffix("？") && !s.hasSuffix("！") && !s.hasSuffix(".") && !s.hasSuffix("?") {
                        s += "。"
                    }
                    return s
                }
            return lines.joined(separator: "\n")
        }

        let contextBlock = projectContext.isEmpty ? "" : "\n【项目专有术语与背景（请据此精确还原英文缩写与专有名词）】：\n\(projectContext)\n"
        let prompt = """
        你是一名精准的多语种会议速记校对专家（擅长\(languageHint)）。以下是实时语音识别产出的会议初稿，可能存在同音错字、英文职场词被误写为中文谐音、标点缺失或口语卡顿。
        请对其进行高精度纠错重写，严格要求：
        1. 原样保留每行的 `[MM:SS]` 时间戳和 `[对方]` / `[我]` 说话人标记，保持逐行对应、不要合并不同说话人的发言。
        2. 准确还原所有英文职场词、缩写与技术名词（例如 quick sync、align、handoff、Figma、UAT、QA、API、EOD、COB、fallback、sign off 等），修正语音识别谐音错字。
        3. 保留原话语种与真实语义，补充清晰标点、去除无意义口头禅，不要篡改事实或凭空编造内容。
        4. 严格只返回合法 JSON（不要 Markdown 代码块）：
        {
          "polishedTranscript": "高精度校对重写后的完整逐行文稿"
        }
        \(contextBlock)
        【实时转写初稿】：
        \(cleaned)
        """

        let raw = try await callLLM(prompt: prompt, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.decodingFailed("无法编码 JSON 文本")
        }
        struct Wrapper: Codable { var polishedTranscript: String }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        let result = decoded.polishedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? cleaned : result
    }

    private static func transcribeAudioWithGemini(
        fileURL: URL,
        languageHint: String,
        projectContext: String,
        settings: AISettings
    ) async throws -> String {
        let audioData = try Data(contentsOf: fileURL)
        let maxInlineBytes = 18 * 1024 * 1024
        guard audioData.count <= maxInlineBytes else {
            throw AIServiceError.custom("音频文件超过 18 MB，请先转为 .m4a 或截取片段后再使用 Gemini 高精度重转写。")
        }

        let ext = fileURL.pathExtension.lowercased()
        let mimeType: String
        switch ext {
        case "m4a", "mp4", "aac": mimeType = "audio/mp4"
        case "mp3": mimeType = "audio/mpeg"
        case "wav": mimeType = "audio/wav"
        default: mimeType = "audio/mp4"
        }

        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)") else {
            throw AIServiceError.invalidURL
        }

        let contextBlock = projectContext.isEmpty ? "" : "\n【项目专有术语与背景（请据此精确还原英文缩写与专有名词）】：\n\(projectContext)\n"
        let prompt = """
        你是一名精准的多语种会议速记员（擅长\(languageHint)）。请逐句高精度转写这段会议录音。
        要求：
        1. 每行使用 `[MM:SS] [说话人] 内容` 格式（例如 `[00:12] [对方] ...` 或 `[00:25] [我] ...`，如无法区分则用 `[发言]`）。
        2. 准确保留所有英文专业词、缩写与数字，不要把英文听写成中文谐音字。
        3. 粤语口语可忠实转写，确保语义连贯、断句清晰。
        4. 只输出纯文本转写稿，不要 Markdown 代码块或额外解释。
        \(contextBlock)
        """

        let payload: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt],
                        [
                            "inline_data": [
                                "mime_type": mimeType,
                                "data": audioData.base64EncodedString()
                            ]
                        ]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.1
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, body)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw AIServiceError.invalidResponse
        }

        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        await MainActor.run {
            AppRuntime.shared.usageStore.record(
                provider: .gemini,
                promptChars: prompt.count + (audioData.count / 120),
                responseChars: cleaned.count
            )
        }
        return cleaned
    }

    private static func findLocalWhisperBinary() -> String? {
        let candidates = [
            "/opt/homebrew/bin/whisper-cli",
            "/usr/local/bin/whisper-cli",
            "/opt/homebrew/bin/whisper",
            "/usr/local/bin/whisper"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func findLocalWhisperModel() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        var searchDirs: [URL] = [
            home.appendingPathComponent("models"),
            home.appendingPathComponent(".cache/whisper"),
            home.appendingPathComponent(".whisper"),
            URL(fileURLWithPath: "/opt/homebrew/share/whisper-cpp"),
            URL(fileURLWithPath: "/opt/homebrew/opt/whisper-cpp/share/whisper-cpp"),
            URL(fileURLWithPath: "/usr/local/share/whisper-cpp")
        ]
        if let support = appSupport {
            searchDirs.insert(support.appendingPathComponent("MeetBrief/Models"), at: 0)
        }

        let preferredOrder = [
            "ggml-large-v3-turbo", "ggml-large-v3", "ggml-medium",
            "ggml-small", "ggml-base", "ggml-tiny"
        ]

        var foundBins: [URL] = []
        for dir in searchDirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for f in files where f.pathExtension.lowercased() == "bin" && f.lastPathComponent.hasPrefix("ggml-") {
                foundBins.append(f)
            }
        }
        guard !foundBins.isEmpty else { return nil }

        // 优先选择多语种模型（不含 .en），按精度从高到低排序
        let multilingual = foundBins.filter { !$0.lastPathComponent.contains(".en.") }
        let pool = multilingual.isEmpty ? foundBins : multilingual
        for prefix in preferredOrder {
            if let match = pool.first(where: { $0.lastPathComponent.hasPrefix(prefix) }) {
                return match.path
            }
        }
        return pool.first?.path
    }

    private static func transcribeAudioWithLocalWhisper(
        binaryPath: String,
        fileURL: URL,
        languageHint: String
    ) async throws -> String {
        let isWhisperCpp = binaryPath.hasSuffix("whisper-cli")
        var modelPath: String? = nil
        if isWhisperCpp {
            guard let found = findLocalWhisperModel() else {
                throw AIServiceError.custom("已检测到 whisper-cli，但未找到 ggml 模型文件。请将 ggml-small.bin 等模型放入 ~/Library/Application Support/MeetBrief/Models/，或在设置中切换为 Gemini。")
            }
            modelPath = found
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let tmpDir = FileManager.default.temporaryDirectory
                var inputURL = fileURL
                var tempWavURL: URL? = nil
                defer {
                    if let tmp = tempWavURL {
                        try? FileManager.default.removeItem(at: tmp)
                    }
                }

                // whisper-cli 仅支持 wav/mp3/flac/ogg；若是 .m4a/.caf 自动用系统 afconvert 转成 16kHz 单声道 wav
                if isWhisperCpp {
                    let ext = fileURL.pathExtension.lowercased()
                    if !["wav", "mp3", "flac", "ogg"].contains(ext) {
                        let converted = tmpDir.appendingPathComponent("meetbrief_whisper_\(UUID().uuidString).wav")
                        let conv = Process()
                        conv.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
                        conv.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", fileURL.path, converted.path]
                        if (try? conv.run()) != nil {
                            conv.waitUntilExit()
                            if conv.terminationStatus == 0 && FileManager.default.fileExists(atPath: converted.path) {
                                inputURL = converted
                                tempWavURL = converted
                            }
                        }
                    }
                }

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: binaryPath)
                if isWhisperCpp, let mPath = modelPath {
                    let langArg = languageHint.contains("英") && !languageHint.contains("粤") ? "en" : "auto"
                    proc.arguments = ["-m", mPath, "-f", inputURL.path, "-l", langArg, "--no-timestamps"]
                } else {
                    proc.arguments = [inputURL.path, "--output_format", "txt", "--output_dir", tmpDir.path]
                }

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if proc.terminationStatus == 0 && !outText.isEmpty {
                        continuation.resume(returning: outText)
                    } else {
                        let detail = errText.isEmpty ? outText : errText
                        continuation.resume(throwing: AIServiceError.custom("本地 Whisper 执行失败：\(String(detail.prefix(200)))"))
                    }
                } catch {
                    continuation.resume(throwing: AIServiceError.custom("无法启动本地 Whisper：\(error.localizedDescription)"))
                }
            }
        }
    }

    private static func callMiMo(prompt: String, settings: AISettings) async throws -> String {
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.isEmpty || base.contains("openai.com") {
            if apiKey.hasPrefix("tp-") || apiKey.hasPrefix("ttp-") {
                base = "https://token-plan-cn.xiaomimimo.com/v1"
            } else {
                base = "https://api.xiaomimimo.com/v1"
            }
        }
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw AIServiceError.invalidURL
        }

        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "mimo-v2.6-flash"
            : settings.model.trimmingCharacters(in: .whitespacesAndNewlines)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 45

        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.3,
            "thinking": ["type": "disabled"],
            "messages": [
                ["role": "system", "content": "You are a helpful workplace English assistant. Always return valid JSON only."],
                ["role": "user", "content": prompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, body)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIServiceError.invalidResponse
        }
        return content
    }

    private static func callGemini(prompt: String, settings: AISettings) async throws -> String {
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gemini-2.5-flash"
            : settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)") else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 45

        let payload: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "temperature": 0.4,
                "responseMimeType": "application/json"
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, body)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw AIServiceError.invalidResponse
        }
        return text
    }

    private static func callOpenAICompatible(prompt: String, settings: AISettings) async throws -> String {
        let base = settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/chat/completions") else {
            throw AIServiceError.invalidURL
        }

        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "gpt-4o-mini"
            : settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 45

        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.4,
            "messages": [
                ["role": "system", "content": "You are a helpful workplace English assistant. Always return valid JSON only."],
                ["role": "user", "content": prompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, body)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIServiceError.invalidResponse
        }
        return content
    }

    private static func extractJSON(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
            return String(trimmed[start...end])
        }
        return trimmed
    }

    // MARK: - Demo Mode (No API Key Required)

    private static func demoDocAnalysis(for text: String) -> DocAnalysisResult {
        let chineseCount = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        if chineseCount > max(8, text.count / 5) {
            return DocAnalysisResult(
                translationDirection: "中译英",
                summaryPoints: [
                    "演示模式检测到中文输入：已为你提炼重点并生成地道职场英文译文。",
                    "在右上角设置填入小米 MiMo 或 Gemini Key 后，可对任意中文文档进行实时英译。",
                    "提取的英文表达可直接点击右侧小喇叭试听，并带入「开会救急」使用。"
                ],
                actionItems: [
                    "确认英文译文里的关键时间节点与交付物是否准确。",
                    "把不熟悉的英文表达加入词库，开会前顺手听两遍发音。"
                ],
                fullTranslation: """
Hi team,
Here is a quick summary of the Chinese document you shared:

1. We have aligned on the core scope and key milestones for this iteration.
2. Please pay close attention to the edge cases and timeline dependencies before the final sign-off.
3. Let me know if you have any questions or need further adjustments before we kick off.
""",
                keyTerms: [
                    VocabItem(
                        term: "align on the scope",
                        phonetic: "/əˈlaɪn ɒn ðə skoʊp/",
                        plainMeaning: "就需求范围达成一致、对齐口径",
                        example: "Let's align on the scope before we start development."
                    ),
                    VocabItem(
                        term: "timeline dependencies",
                        phonetic: "/ˈtaɪmlaɪn dɪˈpendənsiz/",
                        plainMeaning: "排期上的前后置依赖",
                        example: "We need to flag any timeline dependencies early."
                    ),
                    VocabItem(
                        term: "kick off",
                        phonetic: "/kɪk ɒf/",
                        plainMeaning: "正式启动（项目或会议）",
                        example: "Engineering will kick off next Monday."
                    )
                ],
                meetingContextSnippet: "演示模式中文文档同步：已对齐核心范围、前置依赖与启动排期。"
            )
        }

        return DocAnalysisResult(
            translationDirection: "英译中",
            summaryPoints: [
                "下周一研发启动前，需要先把 Q4 结账页改版的最终范围定死。",
                "因为后端依赖，多币种切换功能顺延到 Q1，这次先不做。",
                "法务要求自动续费免责声明必须放在首屏可见区域，不能让用户滑下去才看到。"
            ],
            actionItems: [
                "补齐两类异常状态设计稿：优惠码过期、间歇性网络超时。",
                "把自动续费声明调整到首屏（above the fold）可见位置。",
                "周四下班前（EOD）发出更新后的原型，供周五评审会拍板（sign off）。"
            ],
            fullTranslation: """
主题：Q4 结账页改版 —— 需求范围对齐与异常场景说明

大家好：
承接昨天的同步会，我们希望在下周一研发正式启动前，先把 Q4 结账页改版的最终需求范围确定下来。

核心更新：
1. 受后端依赖影响，多币种切换功能顺延至 Q1 再做。
2. 请确保交付给研发的设计说明里，清楚覆盖“优惠码过期”和“间歇性网络超时”这两种异常状态。
3. 法务指出，自动续费免责声明必须展示在首屏可见区域，不能要求用户向下滚动才能看到。

设计这边能否在周四下班前发出更新后的原型，方便我们在周五的分诊评审会上正式拍板？
""",
            keyTerms: [
                VocabItem(
                    term: "lock down the scope",
                    phonetic: "/lɒk daʊn ðə skoʊp/",
                    plainMeaning: "把需求范围定死，后面别再随便加需求",
                    example: "Let's lock down the scope before engineering starts."
                ),
                VocabItem(
                    term: "above the fold",
                    phonetic: "/əˈbʌv ðə foʊld/",
                    plainMeaning: "首屏可见区域（用户不用向下滚动就能直接看到的位置）",
                    example: "The key CTA needs to stay above the fold on mobile."
                ),
                VocabItem(
                    term: "handoff specs",
                    phonetic: "/ˈhændˌɔːf speks/",
                    plainMeaning: "交付给研发的设计标注与交互说明文档",
                    example: "I've updated the handoff specs in Figma."
                ),
                VocabItem(
                    term: "sign off / triage",
                    phonetic: "/saɪn ɔːf/ · /ˈtriːɑːʒ/",
                    plainMeaning: "sign off = 正式拍板通过；triage = 优先级/问题分诊评审会",
                    example: "We'll get final sign-off during Friday's triage."
                )
            ],
            meetingContextSnippet: "周五评审 Q4 结账页改版原型：多币种延到 Q1，重点确认优惠码过期/超时异常态，以及法务要求的自动续费声明放在首屏。",
            memoryDiffNote: "已自动识别并归档到「Q4 结账页改版」（含范围调整与法务合规两条线索）。",
            memoryUpdates: [
                MemoryExtractionUpdate(
                    projectName: "Q4 结账页改版",
                    topic: "范围与异常态交付",
                    summary: "下周一研发启动前定死范围；多币种顺延至 Q1，需补齐优惠码过期与网络超时异常态。",
                    openItems: ["周四 EOD 前发出更新原型", "周五评审会 sign off"],
                    changeNote: "多币种切换由 Q4 顺延至 Q1"
                ),
                MemoryExtractionUpdate(
                    projectName: "Q4 结账页改版",
                    topic: "法务首屏合规要求",
                    summary: "法务要求自动续费免责声明必须放在首屏（above the fold）可见，不能让用户滚动才看到。",
                    openItems: ["确认移动端首屏紧凑排版方案"],
                    changeNote: ""
                )
            ]
        )
    }

    private static func demoMeetingPrep(context: String, userIntent: String) -> MeetingPrepResult {
        MeetingPrepResult(
            likelyQuestions: [
                "Will the legal disclaimer make the mobile checkout screen too crowded?（法务声明放首屏会让移动端太挤吗？）",
                "Can we still hit Thursday EOD if we add the timeout edge cases?（加上超时异常态，周四下班前还赶得上吗？）"
            ],
            replies: [
                MeetingReplyOption(
                    tone: "稳妥推进",
                    english: "I've already added the error states. For the legal disclaimer, I'm testing a compact layout so it fits above the fold cleanly.",
                    chinese: "异常状态我已经加上了。法务声明这边我正在调一个更紧凑的布局，保证在首屏显示清爽。",
                    tip: "重点放慢念 compact layout 和 above the fold"
                ),
                MeetingReplyOption(
                    tone: "委婉缓冲",
                    english: "The main flow is ready, though the edge cases might take a bit more time. Can I share the core screens Thursday and polish the rest Friday morning?",
                    chinese: "主流程好了，但异常态可能得多花点时间。周四先发核心页面，周五上午补齐细节可以吗？",
                    tip: "先给确定成果，再提缓冲方案，听起来非常专业"
                ),
                MeetingReplyOption(
                    tone: "直接确认",
                    english: "Just to confirm—since multi-currency is moved to Q1, I can remove that toggle from the current prototype, right?",
                    chinese: "确认一下，既然多币种延到 Q1 了，我可以直接把当前原型里的切换按钮删掉对吧？",
                    tip: "用 Just to confirm 开头，特别适合开会插话对齐"
                )
            ]
        )
    }
}
