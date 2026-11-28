import Foundation

enum HTTPError: LocalizedError {
    case status(Int, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case let .status(code, message):
            return message.isEmpty ? "The server returned error \(code)." : "\(message) (error \(code))"
        case .invalidResponse:
            return "The server sent an unexpected response."
        }
    }

    /// Returns the HTTP response if it's a 2xx, otherwise throws with the server's message.
    static func check(_ response: URLResponse, _ data: Data) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else { throw HTTPError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPError.status(http.statusCode, message(from: data))
        }
        return http
    }

    /// Pulls a readable message out of Google / Twilio / OAuth error bodies.
    static func message(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = object["message"] as? String { return message }
            if let description = object["error_description"] as? String { return description }
            if let error = object["error"] as? String { return error }
        }
        return String(decoding: data.prefix(300), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension URLSession {
    func data(checking request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await self.data(for: request)
        return (data, try HTTPError.check(response, data))
    }

    func upload(checking request: URLRequest, from body: Data) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await self.upload(for: request, from: body)
        return (data, try HTTPError.check(response, data))
    }
}

enum FormEncoding {
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    static func string(_ params: [String: String]) -> String {
        params
            .sorted { $0.key < $1.key }
            .map { "\(escape($0.key))=\(escape($0.value))" }
            .joined(separator: "&")
    }

    static func encode(_ params: [String: String]) -> Data {
        Data(string(params).utf8)
    }
}

/// Builds a URL with a strictly percent-encoded query string.
func makeURL(_ base: String, _ query: [String: String] = [:]) -> URL {
    URL(string: query.isEmpty ? base : "\(base)?\(FormEncoding.string(query))")!
}

/// Makes sure a checked continuation is resumed exactly once.
final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
