import AuthenticationServices
import Foundation
import UIKit

/// Google login scaffolding via Supabase OAuth.
///
/// NOT configured yet: SUPABASE_URL / SUPABASE_ANON_KEY in Info.plist
/// are empty, so `isConfigured` is false and the UI shows
/// "setup needed". The app is local-first and never blocks on login.
/// No sync is faked: nothing is uploaded until a real Supabase
/// project + Google provider + tables exist (see HANDOVER notes).
final class AuthService: NSObject, ObservableObject {
    static let shared = AuthService()

    @Published private(set) var signedInEmail: String?

    private var session: ASWebAuthenticationSession?

    private var supabaseURL: String {
        (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_URL") as? String) ?? ""
    }
    private var anonKey: String {
        (Bundle.main.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String) ?? ""
    }
    var isConfigured: Bool {
        !supabaseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !anonKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Opens Supabase's Google OAuth page. On success Supabase
    /// redirects to arubaito://auth-callback with tokens in the
    /// fragment; we only record that sign-in happened (sync layer
    /// is future work once tables exist).
    func signInWithGoogle() {
        guard isConfigured,
              let base = URL(string: supabaseURL) else { return }
        var components = URLComponents(url: base.appendingPathComponent("auth/v1/authorize"),
                                       resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: "arubaito://auth-callback")
        ]
        guard let url = components?.url else { return }
        let session = ASWebAuthenticationSession(
            url: url, callbackURLScheme: "arubaito") { [weak self] callback, _ in
            guard let callback else { return }
            // Tokens arrive in the URL fragment; storing/refreshing
            // them properly belongs to the future sync layer.
            _ = callback
            DispatchQueue.main.async { self?.signedInEmail = "Google account" }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        session.start()
    }

    func signOut() { signedInEmail = nil }
}

extension AuthService: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
