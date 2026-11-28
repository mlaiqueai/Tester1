import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

enum GoogleAuthError: LocalizedError {
    case badClientID
    case cancelled
    case couldNotStart
    case badCallback
    case denied(String)
    case noRefreshToken
    case notSignedIn
    case expired

    var errorDescription: String? {
        switch self {
        case .badClientID:
            return "That doesn't look like an iOS OAuth client ID. It should end in .apps.googleusercontent.com."
        case .cancelled:
            return "Sign-in was cancelled."
        case .couldNotStart:
            return "Couldn't open the Google sign-in page. Please try again."
        case .badCallback:
            return "Google sent back an unexpected response. Please try again."
        case .denied(let reason):
            return "Google didn't allow access (\(reason))."
        case .noRefreshToken:
            return "Google didn't return a lasting sign-in. Remove CallScribe at myaccount.google.com/permissions and sign in again."
        case .notSignedIn:
            return "Sign in to Google Drive in Settings."
        case .expired:
            return "Your Google sign-in expired. Sign in again in Settings."
        }
    }
}

/// Google OAuth (authorization code + PKCE) for an iOS OAuth client, with no SDK.
/// Only asks for `drive.file`, so the app can see and change only the files it creates.
@MainActor
final class GoogleAuth: NSObject {
    static let shared = GoogleAuth()
    static let scope = "https://www.googleapis.com/auth/drive.file"

    private var cachedToken: String?
    private var expiry = Date.distantPast
    private var webSession: ASWebAuthenticationSession?

    var isSignedIn: Bool { Keychain.get(SecretKey.googleRefreshToken) != nil }

    func signIn(clientID rawClientID: String) async throws {
        let clientID = rawClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = Self.redirectScheme(for: clientID) else { throw GoogleAuthError.badClientID }
        let redirectURI = "\(scheme):/oauth2redirect"
        let verifier = Self.randomString()
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = Self.randomString()

        let authURL = makeURL("https://accounts.google.com/o/oauth2/v2/auth", [
            "client_id": clientID,
            "redirect_uri": redirectURI,
            "response_type": "code",
            "scope": Self.scope,
            "code_challenge": challenge,
            "code_challenge_method": "S256",
            "access_type": "offline",
            "prompt": "consent",
            "state": state,
        ])

        let callback = try await runWebSession(url: authURL, callbackScheme: scheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw GoogleAuthError.denied(error) }
        guard value("state") == state, let code = value("code") else { throw GoogleAuthError.badCallback }

        let token = try await tokenRequest([
            "code": code,
            "client_id": clientID,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": verifier,
        ])
        guard let refresh = token.refreshToken else { throw GoogleAuthError.noRefreshToken }
        Keychain.set(refresh, for: SecretKey.googleRefreshToken)
        remember(token)
    }

    func accessToken(clientID rawClientID: String) async throws -> String {
        if let cachedToken, expiry > Date().addingTimeInterval(60) { return cachedToken }
        guard let refresh = Keychain.get(SecretKey.googleRefreshToken) else { throw GoogleAuthError.notSignedIn }
        let clientID = rawClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let token = try await tokenRequest([
                "client_id": clientID,
                "refresh_token": refresh,
                "grant_type": "refresh_token",
            ])
            remember(token)
            return token.accessToken
        } catch HTTPError.status(let code, _) where code == 400 || code == 401 {
            Keychain.set(nil, for: SecretKey.googleRefreshToken)
            throw GoogleAuthError.expired
        }
    }

    func signOut() {
        if let token = Keychain.get(SecretKey.googleRefreshToken) {
            var request = URLRequest(url: makeURL("https://oauth2.googleapis.com/revoke", ["token": token]))
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            URLSession.shared.dataTask(with: request).resume()
        }
        Keychain.set(nil, for: SecretKey.googleRefreshToken)
        cachedToken = nil
        expiry = .distantPast
        UserDefaults.standard.removeObject(forKey: PrefKey.driveFolderID)
        UserDefaults.standard.removeObject(forKey: PrefKey.googleEmail)
    }

    // MARK: - Helpers

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: Double?
        let refreshToken: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    private func remember(_ token: TokenResponse) {
        cachedToken = token.accessToken
        expiry = Date().addingTimeInterval(token.expiresIn ?? 3000)
    }

    private func tokenRequest(_ params: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormEncoding.encode(params)
        let (data, _) = try await URLSession.shared.data(checking: request)
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func runWebSession(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let gate = ResumeGate()
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                guard gate.claim() else { return }
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                    continuation.resume(throwing: GoogleAuthError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? (GoogleAuthError.cancelled as Error))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.webSession = session
            if !session.start(), gate.claim() {
                continuation.resume(throwing: GoogleAuthError.couldNotStart)
            }
        }
    }

    /// "123-abc.apps.googleusercontent.com" → "com.googleusercontent.apps.123-abc"
    static func redirectScheme(for clientID: String) -> String? {
        let suffix = ".apps.googleusercontent.com"
        guard clientID.hasSuffix(suffix) else { return nil }
        let prefix = clientID.dropLast(suffix.count)
        guard !prefix.isEmpty, !prefix.contains("/") else { return nil }
        return "com.googleusercontent.apps.\(prefix)"
    }

    private static func randomString(bytes: Int = 32) -> String {
        base64URL(Data((0..<bytes).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension GoogleAuth: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) { return window }
            if let scene = scenes.first { return UIWindow(windowScene: scene) }
            return ASPresentationAnchor()
        }
    }
}
