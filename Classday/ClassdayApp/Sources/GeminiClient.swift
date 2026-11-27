import Foundation
import ClassdayCore

// MARK: - Gemini 调用唯一入口（App 层只留这一个客户端）
//
// 三个识别器（记分规则 / 校历 / 邮件停课）及课程名翻译的网络调用都走这里：
// 同一个模型策略、同一份 URL 构造、同一份请求结构与错误处理。
// 密钥由 GradeAIKeyStore 统一提供（构建内置 / 钥匙串），日志与测试里不出现；
// 没有可用密钥时直接抛错、不发请求。

enum GeminiClient {
    enum Failure: LocalizedError {
        case emptyApiKey
        case badResponse(Int)
        case noText

        var errorDescription: String? {
            switch self {
            case .emptyApiKey:
                return "AI 服务尚未就绪，请联系开发者或稍后重试。"
            case .badResponse(let code):
                return "识别服务暂时不可用（\(code)），请稍后再试。"
            case .noText:
                return "识别服务没有返回内容，请稍后再试。"
            }
        }
    }

    /// 唯一的 Gemini 网络调用点。`parts` 是 generateContent 的 contents[0].parts。
    static func call(parts: [[String: Any]], apiKey: String) async throws -> String {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { throw Failure.emptyApiKey }
        let body: [String: Any] = [
            "contents": [["parts": parts]],
            "generationConfig": ["responseMimeType": "application/json", "temperature": 0.1]
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: body)
        let models = ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite"]
        var lastError: Error = Failure.noText

        for (index, model) in models.enumerated() {
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(trimmedKey)") else {
                continue
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = payloadData
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                if http.statusCode == 404 && index < models.count - 1 {
                    lastError = Failure.badResponse(http.statusCode)
                    continue
                }
                throw Failure.badResponse(http.statusCode)
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let text = parts.first?["text"] as? String else {
                throw Failure.noText
            }
            return text
        }
        throw lastError
    }

    /// 纯文字识别：prompt 即全部输入。
    static func recognizeText(prompt: String, apiKey: String) async throws -> String {
        try await call(parts: [["text": prompt]], apiKey: apiKey)
    }

    /// 图片识别：prompt + 一张 JPEG。
    static func recognizeImage(jpegData: Data, prompt: String, apiKey: String) async throws -> String {
        try await call(parts: [
            ["text": prompt],
            ["inlineData": ["mimeType": "image/jpeg", "data": jpegData.base64EncodedString()]]
        ], apiKey: apiKey)
    }

    /// 多模态识别：支持仅文字、仅图片、或图文结合（用于聊天框识别）。
    static func recognizeMultimodal(text: String?, jpegData: Data?, prompt: String, apiKey: String) async throws -> String {
        let userPart = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fullPrompt = userPart.isEmpty ? prompt : "\(prompt)\n\n用户补充说明：\n\(userPart)"
        var parts: [[String: Any]] = [["text": fullPrompt]]
        if let jpegData {
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": jpegData.base64EncodedString()]])
        }
        return try await call(parts: parts, apiKey: apiKey)
    }
}

enum CourseNameTranslator {
    private struct TranslationPayload: Decodable {
        var zh: String
        var en: String
    }

    enum Failure: LocalizedError {
        case invalidOutput

        var errorDescription: String? {
            "翻译返回格式异常，请稍后再试。"
        }
    }

    static func containsChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
    }

    static func translate(name: String, apiKey: String) async throws -> (zh: String, en: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.invalidOutput }
        let prompt = """
        你是高校课程名称中英互译专家。把下面的课程名称同时翻译/规范化为准确自然的简体中文课程名与标准英文课程名，只输出一个 JSON 对象，不要输出任何其他文字。
        格式：{"zh": "中文课程名", "en": "English Course Name"}
        原课程名：\(trimmed)
        """
        let raw = try await GeminiClient.recognizeText(prompt: prompt, apiKey: apiKey)
        var json = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}") {
            json = String(json[start...end])
        }
        guard let data = json.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(TranslationPayload.self, from: data) else {
            throw Failure.invalidOutput
        }
        let zh = parsed.zh.trimmingCharacters(in: .whitespacesAndNewlines)
        let en = parsed.en.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !zh.isEmpty, !en.isEmpty else { throw Failure.invalidOutput }
        return (zh, en)
    }
}
