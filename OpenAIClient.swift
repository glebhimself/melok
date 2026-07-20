import Foundation

struct OpenAIClient {
    private let endpoint = URL(string: "https://api.openai.com/v1/responses")!

    func send(messages: [ConversationMessage], imageData: Data?) async throws -> String {
        let apiKey = KeychainStore.readAPIKey()
        guard !apiKey.isEmpty else { throw OpenAIClientError.missingAPIKey }

        let model = UserDefaults.standard.string(forKey: "melok.openai.model")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestBody = try makeRequestBody(model: model?.isEmpty == false ? model! : "gpt-5.5", messages: messages, imageData: imageData)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = requestBody

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else { throw OpenAIClientError.invalidResponse }

        if !(200..<300).contains(httpResponse.statusCode) {
            throw OpenAIClientError.api(message: parseErrorMessage(from: data) ?? "OpenAI request failed with status \(httpResponse.statusCode).")
        }

        guard let output = parseOutputText(from: data), !output.isEmpty else {
            throw OpenAIClientError.emptyResponse
        }
        return output
    }

    private func makeRequestBody(model: String, messages: [ConversationMessage], imageData: Data?) throws -> Data {
        let instruction = "Answer briefly in plain text only. Use no more than two short paragraphs. Do not use tables, markdown syntax, images, code fences, lists unless absolutely necessary, or any non-plain-text formatting."

        var input: [[String: Any]] = []

        for message in messages.dropLast() {
            input.append([
                "role": message.role == .user ? "user" : "assistant",
                "content": message.text
            ])
        }

        if let current = messages.last {
            if let imageData {
                input.append([
                    "role": "user",
                    "content": [
                        ["type": "input_text", "text": current.text],
                        ["type": "input_image", "image_url": "data:image/png;base64,\(imageData.base64EncodedString())"]
                    ]
                ])
            } else {
                input.append(["role": "user", "content": current.text])
            }
        }

        let body: [String: Any] = [
            "model": model,
            "instructions": instruction,
            "input": input,
            "max_output_tokens": 500
        ]

        return try JSONSerialization.data(withJSONObject: body)
    }

    private func parseOutputText(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if let dictionary = object as? [String: Any], let outputText = dictionary["output_text"] as? String {
            return outputText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let strings = collectOutputText(from: object)
        return strings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func collectOutputText(from value: Any) -> [String] {
        if let dictionary = value as? [String: Any] {
            if dictionary["type"] as? String == "output_text", let text = dictionary["text"] as? String {
                return [text]
            }
            return dictionary.values.flatMap { collectOutputText(from: $0) }
        }

        if let array = value as? [Any] {
            return array.flatMap { collectOutputText(from: $0) }
        }

        return []
    }

    private func parseErrorMessage(from data: Data) -> String? {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any]
        else { return nil }
        return error["message"] as? String
    }
}

enum OpenAIClientError: LocalizedError {
    case missingAPIKey
    case invalidResponse
    case emptyResponse
    case api(message: String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Open Settings with Command-comma and save your OpenAI API key first."
        case .invalidResponse:
            "The OpenAI response was not valid."
        case .emptyResponse:
            "OpenAI returned an empty response."
        case .api(let message):
            message
        }
    }
}
