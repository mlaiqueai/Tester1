import Foundation

struct TwilioRecording: Decodable {
    enum State { case ready, pending, unusable }

    let sid: String
    let status: String
    let seconds: Int
    let date: Date?

    private enum CodingKeys: String, CodingKey {
        case sid, status, duration
        case startTime = "start_time"
        case dateCreated = "date_created"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sid = try container.decode(String.self, forKey: .sid)
        status = (try? container.decode(String.self, forKey: .status)) ?? ""
        if let text = try? container.decode(String.self, forKey: .duration), let value = Int(text) {
            seconds = max(0, value)
        } else if let value = try? container.decode(Int.self, forKey: .duration) {
            seconds = max(0, value)
        } else {
            seconds = 0
        }
        let raw = (try? container.decode(String.self, forKey: .startTime))
            ?? (try? container.decode(String.self, forKey: .dateCreated))
        date = raw.flatMap { Self.dateFormatter.date(from: $0) }
    }

    var state: State {
        switch status {
        case "completed": return .ready
        case "in-progress", "paused", "stopped", "processing": return .pending
        default: return .unusable
        }
    }

    /// Twilio uses RFC 2822 dates, e.g. "Fri, 28 Nov 2026 20:05:00 +0000".
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter
    }()
}

/// Talks to Twilio's REST API to list, download and delete call recordings.
struct TwilioClient {
    let accountSID: String
    let username: String
    let password: String

    init?(config: AppConfig) {
        guard config.twilioReady else { return nil }
        accountSID = config.accountSID
        username = config.apiKeySID.isEmpty ? config.accountSID : config.apiKeySID
        password = config.twilioSecret
    }

    private var base: String { "https://api.twilio.com/2010-04-01/Accounts/\(accountSID)" }

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        let credentials = Data("\(username):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        return request
    }

    private struct Page: Decodable { let recordings: [TwilioRecording] }

    func recordings() async throws -> [TwilioRecording] {
        let url = makeURL("\(base)/Recordings.json", ["PageSize": "100"])
        let (data, _) = try await URLSession.shared.data(checking: request(url))
        return try JSONDecoder().decode(Page.self, from: data).recordings
    }

    func download(_ sid: String, to destination: URL) async throws {
        let url = makeURL("\(base)/Recordings/\(sid).mp3")
        let (temporary, response) = try await Self.mediaSession.download(for: request(url))
        let body = (try? Data(contentsOf: temporary)) ?? Data()
        do {
            _ = try HTTPError.check(response, body)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }

    func delete(_ sid: String) async throws {
        let url = makeURL("\(base)/Recordings/\(sid).json")
        do {
            _ = try await URLSession.shared.data(checking: request(url, method: "DELETE"))
        } catch HTTPError.status(let code, _) where code == 404 {
            // Already gone.
        }
    }

    /// Twilio redirects media downloads to a signed storage URL; the Basic auth
    /// header must not follow that redirect or the storage host rejects it.
    private static let mediaSession = URLSession(
        configuration: .default,
        delegate: RedirectAuthStripper(),
        delegateQueue: nil
    )
}

private final class RedirectAuthStripper: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var next = request
        if request.url?.host != task.originalRequest?.url?.host {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }
}
