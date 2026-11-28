import Foundation

/// The few Google Drive v3 calls CallScribe needs.
struct DriveClient {
    let accessToken: String

    static let folderMimeType = "application/vnd.google-apps.folder"
    static let docMimeType = "application/vnd.google-apps.document"

    private struct FileRef: Decodable {
        let id: String
        let trashed: Bool?
    }

    private struct FileList: Decodable {
        let files: [FileRef]
    }

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Finds (or creates) the app's folder. `cachedID` skips the search when it's still valid.
    func folderID(named name: String, cachedID: String?) async throws -> String {
        if let cachedID, !cachedID.isEmpty {
            let url = makeURL("https://www.googleapis.com/drive/v3/files/\(cachedID)", ["fields": "id,trashed"])
            let result = try? await URLSession.shared.data(checking: request(url))
            if let data = result?.0,
               let file = try? JSONDecoder().decode(FileRef.self, from: data),
               file.trashed != true {
                return cachedID
            }
        }

        let escaped = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        let searchURL = makeURL("https://www.googleapis.com/drive/v3/files", [
            "q": "name = '\(escaped)' and mimeType = '\(Self.folderMimeType)' and trashed = false",
            "fields": "files(id)",
            "spaces": "drive",
        ])
        let (found, _) = try await URLSession.shared.data(checking: request(searchURL))
        if let existing = try JSONDecoder().decode(FileList.self, from: found).files.first {
            return existing.id
        }

        var create = request(makeURL("https://www.googleapis.com/drive/v3/files", ["fields": "id"]), method: "POST")
        create.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        create.httpBody = try JSONSerialization.data(withJSONObject: ["name": name, "mimeType": Self.folderMimeType])
        let (created, _) = try await URLSession.shared.data(checking: create)
        return try JSONDecoder().decode(FileRef.self, from: created).id
    }

    /// Resumable upload. Pass `convertTo` (e.g. Google Docs) to have Drive convert the file.
    /// Returns the new file's ID.
    func upload(_ data: Data, name: String, contentType: String, convertTo targetType: String?, folderID: String) async throws -> String {
        let startURL = makeURL("https://www.googleapis.com/upload/drive/v3/files", ["uploadType": "resumable", "fields": "id"])
        var start = request(startURL, method: "POST")
        start.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        start.setValue(contentType, forHTTPHeaderField: "X-Upload-Content-Type")
        start.setValue(String(data.count), forHTTPHeaderField: "X-Upload-Content-Length")
        var metadata: [String: Any] = ["name": name, "parents": [folderID]]
        if let targetType { metadata["mimeType"] = targetType }
        start.httpBody = try JSONSerialization.data(withJSONObject: metadata)
        let (_, response) = try await URLSession.shared.data(checking: start)
        guard let location = response.value(forHTTPHeaderField: "Location"),
              let sessionURL = URL(string: location) else { throw HTTPError.invalidResponse }

        var put = request(sessionURL, method: "PUT")
        put.timeoutInterval = 600
        put.setValue(contentType, forHTTPHeaderField: "Content-Type")
        let (body, _) = try await URLSession.shared.upload(checking: put, from: data)
        return try JSONDecoder().decode(FileRef.self, from: body).id
    }

    func userEmail() async throws -> String? {
        struct About: Decodable {
            struct User: Decodable { let emailAddress: String? }
            let user: User?
        }
        let url = makeURL("https://www.googleapis.com/drive/v3/about", ["fields": "user(emailAddress)"])
        let (data, _) = try await URLSession.shared.data(checking: request(url))
        return try JSONDecoder().decode(About.self, from: data).user?.emailAddress
    }
}
