import AuthenticationServices
import Foundation
import Security
import UIKit

/// Google login via Supabase OAuth (ASWebAuthenticationSession).
/// Local-first: the app never blocks on login. Session tokens are
/// kept in the Keychain; the publishable Supabase key in Info.plist
/// is public by design (row-level security protects the data).
final class AuthService: NSObject, ObservableObject {
    static let shared = AuthService()

    @Published private(set) var signedInEmail: String?
    @Published private(set) var statusText: String = ""

    struct Session: Codable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var userID: String?
        var email: String?
        // Google provider token from the OAuth callback, used only
        // for Drive payslip uploads (drive.file scope). Optional so
        // sessions saved by older builds still decode.
        var providerToken: String?
        var providerRefreshToken: String?
    }

    private(set) var session: Session?
    private var webSession: ASWebAuthenticationSession?

    var supabaseURL: String {
        ((Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String) ?? "")
            .trimmingCharacters(in: .whitespaces)
    }
    var anonKey: String {
        ((Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String) ?? "")
            .trimmingCharacters(in: .whitespaces)
    }
    var isConfigured: Bool { !supabaseURL.isEmpty && !anonKey.isEmpty }
    var isSignedIn: Bool { session != nil }

    private override init() {
        super.init()
        if let data = Keychain.load(account: "supabase.session"),
           let saved = try? JSONDecoder().decode(Session.self, from: data) {
            session = saved
            signedInEmail = saved.email ?? "Google account"
        }
    }

    func signInWithGoogle() {
        guard isConfigured, let base = URL(string: supabaseURL) else {
            statusText = "Login is not configured yet."
            return
        }
        var components = URLComponents(
            url: base.appendingPathComponent("auth/v1/authorize"),
            resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: "arubaito://auth-callback"),
            // drive.file: the app can only see files it created
            // itself (payslip photos). Requires the Drive API +
            // this scope on the Google consent screen; see
            // GoogleDriveService for the console checklist.
            URLQueryItem(name: "scopes",
                         value: "https://www.googleapis.com/auth/drive.file")
        ]
        guard let url = components?.url else { return }
        statusText = "Opening Google sign-in…"
        let web = ASWebAuthenticationSession(
            url: url, callbackURLScheme: "arubaito") { [weak self] callback, error in
            guard let self else { return }
            if let error {
                let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
                DispatchQueue.main.async {
                    self.statusText = cancelled ? "" : "Sign-in failed. Please try again."
                }
                return
            }
            guard let callback, let parsed = Self.parseCallback(callback) else {
                DispatchQueue.main.async { self.statusText = "Sign-in failed. Please try again." }
                return
            }
            Task { await self.completeSignIn(parsed) }
        }
        web.presentationContextProvider = self
        web.prefersEphemeralWebBrowserSession = false
        webSession = web
        web.start()
    }

    private static func parseCallback(_ url: URL) -> Session? {
        guard let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment
        else { return nil }
        var items: [String: String] = [:]
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            items[String(parts[0])] = String(parts[1]).removingPercentEncoding ?? String(parts[1])
        }
        guard let access = items["access_token"], let refresh = items["refresh_token"]
        else { return nil }
        let expiresIn = Double(items["expires_in"] ?? "") ?? 3600
        return Session(accessToken: access, refreshToken: refresh,
                       expiresAt: Date().addingTimeInterval(expiresIn),
                       userID: nil, email: nil,
                       providerToken: items["provider_token"],
                       providerRefreshToken: items["provider_refresh_token"])
    }

    private func completeSignIn(_ newSession: Session) async {
        session = newSession
        await fetchUser()
        persist()
        await MainActor.run {
            signedInEmail = session?.email ?? "Google account"
            statusText = "Signed in."
        }
        await SyncService.shared.onSignIn()
    }

    func signOut() {
        let token = session?.accessToken
        session = nil
        Keychain.delete(account: "supabase.session")
        DispatchQueue.main.async {
            self.signedInEmail = nil
            self.statusText = "Signed out. Data stays on this phone."
        }
        guard let token, let base = URL(string: supabaseURL) else { return }
        var request = URLRequest(url: base.appendingPathComponent("auth/v1/logout"))
        request.httpMethod = "POST"
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        Task { _ = try? await URLSession.shared.data(for: request) }
    }

    func validAccessToken() async -> String? {
        guard let current = session else { return nil }
        if current.expiresAt > Date().addingTimeInterval(60) {
            return current.accessToken
        }
        return await refresh() ? session?.accessToken : nil
    }

    @discardableResult
    private func refresh() async -> Bool {
        guard let current = session, let base = URL(string: supabaseURL) else { return false }
        var components = URLComponents(
            url: base.appendingPathComponent("auth/v1/token"),
            resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token")]
        guard let url = components?.url else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(
            withJSONObject: ["refresh_token": current.refreshToken])
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
            let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
            session = Session(
                accessToken: decoded.access_token,
                refreshToken: decoded.refresh_token ?? current.refreshToken,
                expiresAt: Date().addingTimeInterval(decoded.expires_in ?? 3600),
                userID: decoded.user?.id ?? current.userID,
                email: decoded.user?.email ?? current.email,
                // Supabase refresh does not renew the Google
                // provider token; keep the old one (Drive calls
                // surface a re-login message when it expires).
                providerToken: current.providerToken,
                providerRefreshToken: current.providerRefreshToken)
            persist()
            return true
        } catch {
            return false
        }
    }

    private func fetchUser() async {
        guard let current = session, let base = URL(string: supabaseURL) else { return }
        var request = URLRequest(url: base.appendingPathComponent("auth/v1/user"))
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(current.accessToken)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let user = try JSONDecoder().decode(UserResponse.self, from: data)
            session?.userID = user.id
            session?.email = user.email
        } catch {}
    }

    /// Google access token for Drive uploads, if the current
    /// sign-in granted the drive.file scope. Nil for sessions
    /// created before that scope was requested — the user signs
    /// out and back in once to grant it.
    var googleAccessToken: String? {
        guard let token = session?.providerToken, !token.isEmpty
        else { return nil }
        return token
    }

    func currentUserID() async -> String? {
        if let id = session?.userID { return id }
        await fetchUser()
        persist()
        return session?.userID
    }

    private func persist() {
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        Keychain.save(data, account: "supabase.session")
    }

    private struct TokenResponse: Decodable {
        var access_token: String
        var refresh_token: String?
        var expires_in: Double?
        var user: UserResponse?
    }
    private struct UserResponse: Decodable {
        var id: String
        var email: String?
    }
}

extension AuthService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

/// Minimal Keychain wrapper for the session blob.
enum Keychain {
    private static let service = "com.showrov.arubaito"

    static func save(_ data: Data, account: String) {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
        else { return nil }
        return result as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
