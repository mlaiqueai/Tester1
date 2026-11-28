import Foundation

enum GeminiError: LocalizedError {
    case processingFailed
    case processingTimedOut
    case noTranscript(String?)

    var errorDescription: String? {
        switch self {
        case .processingFailed:
            return "Gemini couldn't process the audio file."
        case .processingTimedOut:
            return "Gemini took too long to process the audio file."
        case .noTranscript(let reason):
            return "Gemini didn't return a transcript\(reason.map { " (\($0))" } ?? "")."
        }
    }
}

/// Sends the recording to Gemini, which returns a summary, action items and a
/// speaker-labelled transcript.
struct GeminiTranscriber {
    let apiKey: String
    let model: String

    private let base = "https://generativelanguage.googleapis.com"

    private struct GeminiFile: Decodable {
        let name: String
        let uri: String
        let mimeType: String?
        let state: String?
    }

    private struct UploadResponse: Decodable {
        let file: GeminiFile
    }

    func transcribe(audioURL: URL, context: String) async throws -> String {
        let audio = try Data(contentsOf: audioURL)
        let uploaded = try await upload(audio, mimeType: "audio/mpeg")
        do {
            let file = try await waitUntilActive(uploaded)
            let text = try await generate(fileURI: file.uri, mimeType: file.mimeType ?? "audio/mpeg", context: context)
            await deleteFile(uploaded.name)
            return text
        } catch {
            await deleteFile(uploaded.name)
            throw error
        }
    }

    static func prompt(context: String) -> String {
        var text = """
        This audio is a recorded phone call. Both sides are mixed together, and it may start \
        with a few seconds of silence while the call was being connected.

        Answer in plain text (no Markdown except the ## headings and - bullets shown) using exactly this layout:

        ## Summary
        A short paragraph: who was on the call, what was discussed, and anything decided.

        ## Action items
        - One line per follow-up, promise or deadline mentioned. Write "- None" if there were none.

        ## Transcript
        [00:00] Speaker 1: What they said.
        [00:07] Speaker 2: What they said.

        Rules for the transcript:
        - Transcribe everything that was said, word for word. Don't summarize, shorten or skip anything.
        - Start a new line whenever the speaker changes, beginning with the time from the start of \
        the recording ([minutes:seconds], or [hours:minutes:seconds] after the first hour).
        - Once a person's name is clear from the conversation, use it instead of "Speaker 1" or \
        "Speaker 2" and keep it consistent.
        - Write [inaudible] for words you can't make out. Leave out the silence while the call connects.
        - Write the transcript in the language that was spoken.
        """
        if !context.isEmpty {
            text += "\n\nThe person who recorded this noted that the call is with: \(context)."
        }
        return text
    }

    // MARK: - Private

    private func upload(_ data: Data, mimeType: String) async throws -> GeminiFile {
        var start = URLRequest(url: URL(string: "\(base)/upload/v1beta/files")!)
        start.httpMethod = "POST"
        start.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        start.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        start.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        start.setValue(String(data.count), forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        start.setValue(mimeType, forHTTPHeaderField: "X-Goog-Upload-Header-Content-Type")
        start.setValue("application/json", forHTTPHeaderField: "Content-Type")
        start.httpBody = try JSONSerialization.data(withJSONObject: ["file": ["display_name": "CallScribe recording"]])
        let (_, response) = try await URLSession.shared.data(checking: start)
        guard let uploadURL = response.value(forHTTPHeaderField: "X-Goog-Upload-URL").flatMap({ URL(string: $0) }) else {
            throw HTTPError.invalidResponse
        }

        var send = URLRequest(url: uploadURL)
        send.httpMethod = "POST"
        send.timeoutInterval = 600
        send.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        send.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        let (body, _) = try await URLSession.shared.upload(checking: send, from: data)
        return try JSONDecoder().decode(UploadResponse.self, from: body).file
    }

    private func waitUntilActive(_ file: GeminiFile) async throws -> GeminiFile {
        var current = file
        for _ in 0..<90 {
            if current.state == nil || current.state == "ACTIVE" { return current }
            if current.state == "FAILED" { throw GeminiError.processingFailed }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            var request = URLRequest(url: URL(string: "\(base)/v1beta/\(current.name)")!)
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            let (data, _) = try await URLSession.shared.data(checking: request)
            current = try JSONDecoder().decode(GeminiFile.self, from: data)
        }
        throw GeminiError.processingTimedOut
    }

    private func generate(fileURI: String, mimeType: String, context: String) async throws -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelName = trimmed.hasPrefix("models/") ? String(trimmed.dropFirst("models/".count)) : trimmed
        guard let url = URL(string: "\(base)/v1beta/models/\(modelName):generateContent") else {
            throw GeminiError.noTranscript("invalid model name")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": Self.prompt(context: context)],
                    ["fileData": ["mimeType": mimeType, "fileUri": fileURI]],
                ],
            ]],
            "generationConfig": ["temperature": 0.2],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(checking: request)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw HTTPError.invalidResponse
        }
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        guard let first = candidates.first else {
            let reason = (json["promptFeedback"] as? [String: Any])?["blockReason"] as? String
            throw GeminiError.noTranscript(reason)
        }
        let parts = (first["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        var text = parts
            .filter { ($0["thought"] as? Bool) != true }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finishReason = first["finishReason"] as? String
        guard !text.isEmpty else { throw GeminiError.noTranscript(finishReason) }
        if finishReason == "MAX_TOKENS" {
            text += "\n\n[The transcript was cut off because the call was too long for one pass.]"
        }
        return text
    }

    private func deleteFile(_ name: String) async {
        var request = URLRequest(url: URL(string: "\(base)/v1beta/\(name)")!)
        request.httpMethod = "DELETE"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        _ = try? await URLSession.shared.data(for: request)
    }
}
