import Foundation

public struct DeepSeekClient: Sendable {
    public enum ClientError: LocalizedError {
        case missingAPIKey
        case httpError(Int, String)
        case invalidJSON(String)

        public var errorDescription: String? {
            switch self {
            case .missingAPIKey:
                return "Нет ключа DeepSeek — нажмите на иконку ключа в панели"
            case .httpError(let code, let body):
                return "DeepSeek \(code): \(body)"
            case .invalidJSON(let detail):
                return "Некорректный JSON от DeepSeek: \(detail)"
            }
        }
    }

    private let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static func systemPrompt(lang: String = "русский") -> String {
        """
        You translate fragments of a math or science web page (MathAcademy lessons) from English into \(lang).
        Input: a JSON object mapping ids to HTML-like fragments. Output: ONLY a JSON object with exactly the same keys, each value the translated fragment.
        Rules:
        - <x i="N"></x> marks a formula, image or widget. Copy every such tag exactly once, unchanged, and place it where it belongs grammatically in the translation.
        - A formula tag may already include its trailing punctuation (comma, period); never add the same punctuation right after the tag again.
        - <gN>...</gN> marks formatting (bold, italic, link). Keep every such pair exactly once and translate the text inside it.
        - Never translate or alter math, variable names, numbers or code. Do not add explanations.
        - Use standard school/university math terminology in \(lang) (e.g. vertex → вершина, upward-opening parabola → парабола с ветвями вверх, determinant → определитель, eigenvalue → собственное значение, gradient → градиент, theorem → теорема, lemma → лемма).
        - Short UI labels (buttons, headers like EXPLANATION, Example:) stay short; keep their letter case style.
        - Fragments come from one page; keep terminology consistent between them.
        """
    }

    public func translateBatch(
        payload: [String: String],
        apiKey: String,
        model: String = "deepseek-chat",
        lang: String = "русский"
    ) async throws -> [String: String] {
        guard !apiKey.isEmpty else { throw ClientError.missingAPIKey }

        let userJSONData = try JSONSerialization.data(withJSONObject: payload, options: [])
        let userContent = String(data: userJSONData, encoding: .utf8) ?? "{}"

        let bodyObj: [String: Any] = [
            "model": model,
            "temperature": 1.0,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": Self.systemPrompt(lang: lang)],
                ["role": "user", "content": userContent]
            ]
        ]

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 80
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: bodyObj, options: [])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.httpError(0, "Нет HTTP-ответа")
        }
        guard (200..<300).contains(http.statusCode) else {
            let preview = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw ClientError.httpError(http.statusCode, preview)
        }

        guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = top["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ClientError.invalidJSON("нет choices[0].message.content")
        }
        if let finishReason = first["finish_reason"] as? String, finishReason == "length" {
            throw ClientError.invalidJSON("ответ модели обрезан (finish_reason=length)")
        }

        let parsed = try Self.parseJSONObject(content)
        let expectedKeys = Set(payload.keys)
        guard Set(parsed.keys) == expectedKeys else {
            throw ClientError.invalidJSON("неполный перевод: получено \(parsed.count) из \(expectedKeys.count)")
        }
        for key in expectedKeys {
            guard let val = parsed[key], !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ClientError.invalidJSON("пустой перевод для элемента \(key)")
            }
        }
        return parsed
    }

    public static func parseJSONObject(_ raw: String) throws -> [String: String] {
        // 1. Try raw valid JSON FIRST so valid escape sequences like \nNext are never altered!
        if let dict = decodeStringMap(raw) {
            return dict
        }
        if let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end {
            if let dict = decodeStringMap(String(raw[start...end])) {
                return dict
            }
        }

        // 2. Fallback: escape stray unescaped LaTeX backslashes before 2+ ASCII letters (e.g. \mathbb, \frac)
        let escaped: String
        if let regex = try? NSRegularExpression(pattern: #"(?<!\\)\\(?=[A-Za-z]{2,})"#) {
            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            escaped = regex.stringByReplacingMatches(in: raw, range: range, withTemplate: #"\\\\"#)
        } else {
            escaped = raw
        }

        if let dict = decodeStringMap(escaped) {
            return dict
        }
        if let start = escaped.firstIndex(of: "{"), let end = escaped.lastIndex(of: "}"), start < end {
            let slice = String(escaped[start...end])
            if let dict = decodeStringMap(slice) {
                return dict
            }
        }
        throw ClientError.invalidJSON("ответ модели не является JSON-объектом")
    }

    private static func decodeStringMap(_ text: String) -> [String: String]? {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var out: [String: String] = [:]
        for (k, v) in obj {
            if let s = v as? String { out[k] = s }
        }
        return out
    }
}
