import Foundation

/// Uploads payslip photos to the user's own Google Drive
/// ("Arubaito Payslips" folder) using the Google provider token
/// from the existing Supabase Google sign-in.
///
/// Scope is drive.file only: the app can see/create just the
/// files it made itself, never the rest of the user's Drive.
///
/// Console prerequisites (one-time, outside the app):
/// 1. Google Cloud project arubaito-518808: enable the
///    Google Drive API.
/// 2. OAuth consent screen: add the scope
///    https://www.googleapis.com/auth/drive.file
///    (app is in Testing; the existing test users cover this).
/// 3. Supabase dashboard -> Authentication -> Providers ->
///    Google: no change needed; the app requests the extra
///    scope via the authorize URL `scopes` parameter.
/// Until 1-2 are done, Drive returns 403 and the save screen
/// shows the error instead of silently falling back.
enum GoogleDriveService {

    enum DriveError: LocalizedError {
        case notSignedIn
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .notSignedIn:
                return L.t("Google Drive is not connected yet. Sign out and sign in again (Menu → Account) to allow Drive, then save again.",
                           "Google Drive এখনো connect হয়নি। Menu → Account থেকে sign out করে আবার sign in করো, তারপর আবার save করো।")
            case .http(let code, let detail):
                return L.t("Google Drive upload failed (HTTP \(code)). \(detail)",
                           "Google Drive upload হয়নি (HTTP \(code))। \(detail)")
            }
        }
    }

    struct UploadedFile {
        var id: String
        var name: String
    }

    private static let folderName = "Arubaito Payslips"
    private static let apiBase = "https://www.googleapis.com/drive/v3/files"
    private static let uploadBase = "https://www.googleapis.com/upload/drive/v3/files"

    /// Uploads one JPEG, creating the app folder on first use.
    static func uploadPayslipPhoto(_ jpeg: Data, fileName: String) async throws -> UploadedFile {
        guard let token = AuthService.shared.googleAccessToken else {
            throw DriveError.notSignedIn
        }
        let folderID = try await folderID(token: token)
        let boundary = "arubaito-\(UUID().uuidString)"
        var body = Data()
        let metadata: [String: Any] = [
            "name": fileName,
            "parents": [folderID],
            "mimeType": "image/jpeg"
        ]
        let metadataJSON = try JSONSerialization.data(withJSONObject: metadata)
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(metadataJSON)
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var components = URLComponents(string: uploadBase)
        components?.queryItems = [URLQueryItem(name: "uploadType", value: "multipart"),
                                  URLQueryItem(name: "fields", value: "id,name")]
        guard let url = components?.url else { throw DriveError.http(0, "") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/related; boundary=\(boundary)",
                         forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw DriveError.http(code, Self.detail(from: data, code: code))
        }
        struct Reply: Decodable { var id: String; var name: String? }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return UploadedFile(id: reply.id, name: reply.name ?? fileName)
    }

    /// Downloads a previously uploaded payslip photo (used after a
    /// restore on a new phone, when only metadata synced).
    static func downloadPhoto(fileID: String) async throws -> Data {
        guard let token = AuthService.shared.googleAccessToken else {
            throw DriveError.notSignedIn
        }
        var components = URLComponents(string: "\(apiBase)/\(fileID)")
        components?.queryItems = [URLQueryItem(name: "alt", value: "media")]
        guard let url = components?.url else { throw DriveError.http(0, "") }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw DriveError.http(code, Self.detail(from: data, code: code))
        }
        return data
    }

    /// Finds the app folder (drive.file only lists app-made files)
    /// or creates it.
    private static func folderID(token: String) async throws -> String {
        var components = URLComponents(string: apiBase)
        let query = "name = '\(folderName)' and mimeType = 'application/vnd.google-apps.folder' and trashed = false"
        components?.queryItems = [URLQueryItem(name: "q", value: query),
                                  URLQueryItem(name: "fields", value: "files(id,name)")]
        if let url = components?.url {
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) {
                struct ListReply: Decodable {
                    struct File: Decodable { var id: String }
                    var files: [File]
                }
                if let reply = try? JSONDecoder().decode(ListReply.self, from: data),
                   let first = reply.files.first {
                    return first.id
                }
            } else {
                throw DriveError.http(code, Self.detail(from: data, code: code))
            }
        }
        var request = URLRequest(url: URL(string: apiBase)!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": folderName,
            "mimeType": "application/vnd.google-apps.folder"
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            throw DriveError.http(code, Self.detail(from: data, code: code))
        }
        struct Reply: Decodable { var id: String }
        return try JSONDecoder().decode(Reply.self, from: data).id
    }

    /// Short human hint from a Drive error body.
    private static func detail(from data: Data, code: Int) -> String {
        if code == 401 {
            return L.t("Google sign-in expired — sign out and sign in again.",
                       "Google sign-in expire হয়েছে — sign out করে আবার sign in করো।")
        }
        if code == 403 {
            return L.t("Drive API / drive.file scope may not be enabled yet in Google Cloud.",
                       "Google Cloud-এ Drive API / drive.file scope এখনো enable করা হয়নি হয়তো।")
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return String(text.prefix(160))
    }
}
