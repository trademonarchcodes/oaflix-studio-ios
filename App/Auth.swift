import Foundation
import Security

struct Account: Codable { let id: String; let email: String? }
struct Session: Codable {
    let access_token: String
    let refresh_token: String
    let expires_at: Double?
    let expires_in: Double?
    let user: Account
    var expiry: Double { expires_at ?? 0 }
}
enum BackendError: LocalizedError {
    case response(Int), authFailure(String), rejectedRefresh, invalidSessionResponse, session, sessionStorage, media, invalidURL
    var errorDescription: String? {
        switch self {
        case .response(let code): return "OAFLIX connection failed (\(code)). Please retry."
        case .authFailure(let message): return message
        case .session, .rejectedRefresh: return "Your session expired. Please sign in again."
        case .invalidSessionResponse: return "OAFLIX received an invalid session response. Please retry."
        case .sessionStorage: return "Your session could not be saved securely. Please restart OAFLIX and try again."
        case .media: return "This video is not available right now."
        case .invalidURL: return "Invalid media link."
        }
    }
}
enum Vault {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.devlyon.oaflix.studio.ios", kSecAttrAccount as String: "companion-session"]
    static func load() -> Session? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }
    static func save(_ value: Session) throws {
        let data = try JSONEncoder().encode(value)
        let update = [kSecValueData as String: data] as CFDictionary
        let status = SecItemUpdate(query as CFDictionary, update)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw BackendError.sessionStorage }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw BackendError.sessionStorage }
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}
enum SessionPolicy {
    static var permitsMemoryOnlySession: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }
}

actor Backend {
    let base = "https://ucmjkynbsuwvaqtfzrcq.supabase.co"
    let key = "sb_publishable_M-YFR6WlHVbmPQiq6GY3Yg_-6ec8GOP"
    private let transport: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let saveSession: @Sendable (Session) throws -> Void
    private let clearSession: @Sendable () -> Void
    private let permitsMemoryOnlySession: Bool
    private var session: Session?
    init(
        transport: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) },
        initialSession: Session? = Vault.load(),
        saveSession: @escaping @Sendable (Session) throws -> Void = { try Vault.save($0) },
        clearSession: @escaping @Sendable () -> Void = { Vault.clear() },
        permitsMemoryOnlySession: Bool = SessionPolicy.permitsMemoryOnlySession
    ) {
        self.transport = transport
        self.session = initialSession
        self.saveSession = saveSession
        self.clearSession = clearSession
        self.permitsMemoryOnlySession = permitsMemoryOnlySession
    }
    private func accept(_ value: Session) throws {
        do { try saveSession(value) }
        catch {
            // Unsigned hosted simulators can lack Keychain entitlements. Retain
            // the authenticated session only in RAM, never in UserDefaults or files.
            guard permitsMemoryOnlySession else { throw BackendError.sessionStorage }
            clearSession()
        }
        session = value
    }
    private var refreshTask: Task<Session, Error>?
    private var generation = 0
    private struct AuthErrorPayload: Decodable {
        let code: String?
        private enum CodingKeys: String, CodingKey { case error_code, code }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            // Supabase can include a numeric legacy "code" alongside the string error_code.
            code = (try? values.decode(String.self, forKey: .error_code)) ??
                   (try? values.decode(String.self, forKey: .code))
        }
    }
    private func request<T: Decodable>(_ path: String, method: String = "GET", token: String? = nil,
        body: [String: Any]? = nil, prefer: String? = nil) async throws -> T {
        let data = try await raw(path, method: method, token: token, body: body, prefer: prefer)
        return try JSONDecoder().decode(T.self, from: data)
    }
    private func raw(_ path: String, method: String = "GET", token: String? = nil,
        body: [String: Any]? = nil, prefer: String? = nil) async throws -> Data {
        guard let url = URL(string: base + path) else { throw BackendError.invalidURL }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let prefer { request.setValue(prefer, forHTTPHeaderField: "Prefer") }
        let (data, response) = try await transport(request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, 200..<300 ~= status else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if path.hasPrefix("/auth/v1/token") {
                let error = try? JSONDecoder().decode(AuthErrorPayload.self, from: data)
                if path.contains("grant_type=refresh_token"), let code = error?.code,
                   (400..<500).contains(status),
                   ["refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired", "user_not_found", "user_banned"].contains(code) {
                    throw BackendError.rejectedRefresh
                }
                switch error?.code {
                case "invalid_credentials": throw BackendError.authFailure("Incorrect email or password. Please try again.")
                case "email_not_confirmed": throw BackendError.authFailure("Verify your email address before signing in.")
                case "over_request_rate_limit", "over_email_send_rate_limit": throw BackendError.authFailure("Too many attempts. Wait a moment and try again.")
                case "captcha_failed": throw BackendError.authFailure("The security check could not be completed. Please try again.")
                default:
                    if status == 429 { throw BackendError.authFailure("Too many attempts. Wait a moment and try again.") }
                    if status == 400 && method == "POST" && path.contains("grant_type=password") {
                        throw BackendError.authFailure("Could not sign in. Check your email, password and email verification.")
                    }
                }
            }
            throw BackendError.response(status)
        }
        return data
    }
    private func normalized(_ session: Session) throws -> Session {
        guard !session.access_token.isEmpty, !session.refresh_token.isEmpty, !session.user.id.isEmpty else {
            throw BackendError.invalidSessionResponse
        }
        return Session(access_token: session.access_token, refresh_token: session.refresh_token,
                expires_at: session.expires_at ?? Date().timeIntervalSince1970 + (session.expires_in ?? 3600),
                expires_in: session.expires_in, user: session.user)
    }
    func signIn(email: String, password: String) async throws -> Account {
        generation += 1
        refreshTask?.cancel(); refreshTask = nil
        let current = generation
        let result: Session
        do {
            result = try await request("/auth/v1/token?grant_type=password", method: "POST", body: ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password])
        } catch is DecodingError { throw BackendError.invalidSessionResponse }
        guard current == generation else { throw CancellationError() }
        let value = try normalized(result)
        try accept(value)
        return value.user
    }
    func restore() async throws -> Account? {
        guard session != nil else { return nil }
        return try await valid().user
    }
    func signOut() {
        generation += 1; refreshTask?.cancel(); refreshTask = nil; session = nil; clearSession()
    }
    private func valid() async throws -> Session {
        guard let session else { throw BackendError.session }
        if session.expiry > Date().timeIntervalSince1970 + 60 { return session }
        if let refreshTask { return try await refreshTask.value }
        let current = generation
        let task = Task { () throws -> Session in
            do {
                let value: Session = try await self.request("/auth/v1/token?grant_type=refresh_token", method: "POST", body: ["refresh_token": session.refresh_token])
                guard current == self.generation else { throw CancellationError() }
                let refreshed = try self.normalized(value)
                try self.accept(refreshed)
                return refreshed
            } catch BackendError.rejectedRefresh {
                if current == self.generation {
                    self.session = nil
                    self.clearSession()
                }
                throw BackendError.rejectedRefresh
            }
        }
        refreshTask = task
        defer { if generation == current { refreshTask = nil } }
        return try await task.value
    }

    func membership(analystOnly: Bool = false) async throws -> Identity {
        let auth = try await valid()
        let user: Account = try await request("/auth/v1/user", token: auth.access_token)
        guard user.id == auth.user.id, UUID(uuidString: user.id) != nil else { throw CompanionError.membership }
        let rows: [Membership] = try await request("/rest/v1/studio_memberships?select=role,status&user_id=eq.\(user.id)&limit=1", token: auth.access_token)
        guard let row = rows.first, row.status == "active", let role = StudioRole(rawValue: row.role),
              !analystOnly || role == .creator || role == .superAdmin,
              session?.user.id == user.id else { throw CompanionError.membership }
        return Identity(account: user, role: role)
    }
    func authorize(_ identity: Identity, allowed: Set<StudioRole>) async throws -> Session {
        let current = try await membership()
        guard current.account.id == identity.account.id, current.role == identity.role, allowed.contains(current.role) else {
            throw CompanionError.membership
        }
        let verified = try await valid()
        guard verified.user.id == identity.account.id else { throw CompanionError.membership }
        return verified
    }
    func media(_ path: String, identity: Identity) async throws -> URL {
        let auth = try await authorize(identity, allowed: Set(StudioRole.allCases))
        guard !path.isEmpty, !path.contains("://"), !path.split(separator: "/").contains("..") else { throw BackendError.media }
        let encoded = try Self.encodePath(path)
        struct Signed: Decodable { let signedURL: String }
        let signed: Signed = try await request("/storage/v1/object/sign/oaflix-media/\(encoded)", method: "POST", token: auth.access_token, body: ["expiresIn": 900])
        guard let url = URL(string: base + (signed.signedURL.hasPrefix("/storage/v1/") ? signed.signedURL : "/storage/v1" + signed.signedURL)),
              url.scheme == "https", url.host == URL(string: base)?.host else { throw BackendError.media }
        return url
    }
    static func encodePath(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw BackendError.invalidURL }
        let encoded = parts.compactMap { String($0).addingPercentEncoding(withAllowedCharacters: allowed) }
        guard encoded.count == parts.count else { throw BackendError.invalidURL }
        return encoded.joined(separator: "/")
    }
    func authorizedRequest<T: Decodable>(_ path: String, identity: Identity, allowed: Set<StudioRole>, method: String = "GET", body: [String: Any]? = nil, prefer: String? = nil) async throws -> T {
        let auth = try await authorize(identity, allowed: allowed)
        return try await request(path, method: method, token: auth.access_token, body: body, prefer: prefer)
    }
    func authorizedWrite(_ path: String, identity: Identity, allowed: Set<StudioRole>, method: String = "POST", body: [String: Any]? = nil) async throws {
        let auth = try await authorize(identity, allowed: allowed)
        _ = try await raw(path, method: method, token: auth.access_token, body: body, prefer: "return=minimal")
    }
}
enum StudioRole: String, Codable, CaseIterable, Hashable { case creator, moderator, superAdmin = "super_admin"
    var label: String { self == .superAdmin ? "Super Admin" : rawValue.capitalized }
}
struct Membership: Decodable { let role: String; let status: String }
struct Identity { let account: Account; let role: StudioRole }
enum CompanionError: LocalizedError {
    case membership, invalid(String), transfer(String)
    var errorDescription: String? {
        switch self {
        case .membership: return "An active authorized OAFLIX Studio membership is required."
        case .invalid(let message), .transfer(let message): return message
        }
    }
}
