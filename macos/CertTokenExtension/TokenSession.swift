import AppKit
import CryptoTokenKit

class TokenSession: TKTokenSession, TKTokenSessionDelegate {

    // MARK: - Cached HSM session
    //
    // The HSM server-side session has a limited lifetime; reusing an expired
    // token causes the next sign call to fail with an opaque error. To avoid
    // that we cache the token alongside its expiry and only return it while
    // still valid. On miss/expiry we trigger a new password+OTP prompt.
    //
    // NOTE: The TTL is a client-side approximation; the server may invalidate
    // sooner. Future iterations can shrink/extend this based on observed
    // failure modes (and proactively invalidate on sign errors).

    private struct CachedSession {
        let token: String
        let expiresAt: Date
    }

    private static let cachedSessionTTL: TimeInterval = 5 * 60  // 5 minutes
    private static var cachedSession: CachedSession?

    /// Returns the cached session token only if it is still within its TTL.
    /// Otherwise clears the cache and returns `nil`.
    private static func currentValidSessionToken() -> String? {
        guard let cached = cachedSession else { return nil }
        if Date() < cached.expiresAt {
            return cached.token
        }
        FileLogger.shared.log("CertTokenExtension: cached session expired at \(cached.expiresAt), re-authenticating")
        cachedSession = nil
        return nil
    }

    /// Stores a freshly minted session token along with an expiry computed
    /// from `cachedSessionTTL`.
    private static func cacheSessionToken(_ token: String) {
        let expiresAt = Date().addingTimeInterval(cachedSessionTTL)
        cachedSession = CachedSession(token: token, expiresAt: expiresAt)
        FileLogger.shared.log("CertTokenExtension: cached session token, expires at \(expiresAt) (TTL=\(Int(cachedSessionTTL))s)")
    }

    /// Drops the cached session unconditionally. Intended to be called from
    /// signing error handlers that detect a server-side session invalidation.
    private static func invalidateCachedSession() {
        if cachedSession != nil {
            FileLogger.shared.log("CertTokenExtension: invalidating cached session token")
        }
        cachedSession = nil
    }

    // MARK: - Cross-process password prompt via PasswordPromptAgent helper
    //
    // The extension launches `Runner.app/Contents/Helpers/PasswordPromptAgent.app`
    // via `NSWorkspace.openApplication` whenever it needs to open a HSM session,
    // and waits on `passwordSemaphore` for the helper to deliver credentials.
    //
    // The helper posts `passwordProvided` with a JSON payload (`{password, otp}`)
    // on success, or `passwordCancelled` when the user dismisses the dialog. We
    // rely on `DistributedNotificationCenter` for that one-way callback only.

    private static let passwordProvidedNotification = Notification.Name("br.com.certisign.signtoken.passwordProvided")
    private static let passwordCancelledNotification = Notification.Name("br.com.certisign.signtoken.passwordCancelled")

    private static let passwordSemaphore = DispatchSemaphore(value: 0)
    private static var receivedPassword: String?
    private static var receivedOtp: String?
    private static var passwordWasCancelled = false
    private static var observersReady = false

    private static func setupObservers() {
        guard !observersReady else { return }
        observersReady = true

        DistributedNotificationCenter.default().addObserver(
            forName: passwordProvidedNotification,
            object: nil, queue: nil
        ) { notification in
            if let jsonString = notification.object as? String,
               let data = jsonString.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                receivedPassword = dict["password"]
                receivedOtp = dict["otp"]
            } else {
                receivedPassword = notification.object as? String
                receivedOtp = nil
            }
            passwordWasCancelled = false
            passwordSemaphore.signal()
        }

        DistributedNotificationCenter.default().addObserver(
            forName: passwordCancelledNotification,
            object: nil, queue: nil
        ) { _ in
            receivedPassword = nil
            passwordWasCancelled = true
            passwordSemaphore.signal()
        }
    }

    private static func requestCredentials(errorMessage: String?) -> (password: String, otp: String)? {
        setupObservers()
        receivedPassword = nil
        receivedOtp = nil
        passwordWasCancelled = false

        launchHelper(errorMessage: errorMessage)

        NSLog("CertTokenExtension: waiting for password from PasswordPromptAgent…")
        FileLogger.shared.log("CertTokenExtension: waiting for password from PasswordPromptAgent")
        let result = passwordSemaphore.wait(timeout: .now() + 120)
        if result == .timedOut {
            NSLog("CertTokenExtension: password request timed out")
            return nil
        }
        guard let password = receivedPassword else { return nil }
        return (password: password, otp: receivedOtp ?? "")
    }

    /// Lança o helper SwiftUI embarcado em Runner.app/Contents/Helpers/PasswordPromptAgent.app
    /// passando o erro da tentativa anterior como argumento (--error).
    private static func launchHelper(errorMessage: String?) {
        let appex = Bundle.main.bundleURL  // .../Runner.app/Contents/PlugIns/CertTokenExtension.appex
        let helperURL = appex
            .deletingLastPathComponent()    // .../PlugIns
            .deletingLastPathComponent()    // .../Contents
            .appendingPathComponent("Helpers/PasswordPromptAgent.app")

        FileLogger.shared.log("CertTokenExtension: launching helper at \(helperURL.path)")

        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if let errorMessage {
            cfg.arguments = ["--error", errorMessage]
        }

        NSWorkspace.shared.openApplication(at: helperURL, configuration: cfg) { _, err in
            if let err {
                NSLog("PasswordPromptAgent launch failed: %@", err.localizedDescription)
                FileLogger.shared.log("PasswordPromptAgent launch failed: \(err.localizedDescription)")
            }
        }
    }

    // MARK: - Error mapping
    //
    // Maps low-level transport / server errors into short, user-friendly
    // Portuguese strings shown in the password helper. We keep the original
    // message as a fallback whenever no known pattern matches so that
    // unmapped backend messages still reach the user.

    private static func friendlyAuthErrorMessage(_ error: Error) -> String {
        let original = error.localizedDescription

        if let remoteError = error as? RemoteIdSignature.RemoteIdError {
            switch remoteError {
            case .timeout:
                return "Tempo esgotado ao contatar o servidor. Tente novamente."
            case .networkError:
                return "Erro de rede. Verifique sua conexão e tente novamente."
            case .invalidURL:
                return "Configuração inválida do servidor. Contate o suporte."
            case .httpError(let statusCode, _):
                switch statusCode {
                case 401, 403:
                    return "Credenciais inválidas. Verifique senha e código OTP."
                case 500..<600:
                    return "Servidor indisponível no momento. Tente novamente em instantes."
                default:
                    return original
                }
            case .serverError(let message), .unexpectedResponse(let message):
                return classifyServerMessage(message) ?? original
            }
        }

        return original
    }

    /// Best-effort pattern match on Portuguese/English error messages from the
    /// HSM backend. Returns a friendlier rephrasing when one is recognized,
    /// or `nil` so the caller can fall back to the original message.
    private static func classifyServerMessage(_ message: String) -> String? {
        let normalized = message.lowercased()
            .folding(options: .diacriticInsensitive, locale: .init(identifier: "pt_BR"))

        if normalized.contains("senha") || normalized.contains("pin") || normalized.contains("password") {
            return "Senha incorreta. Tente novamente."
        }
        if normalized.contains("otp") || normalized.contains("codigo") || normalized.contains("token de seguranca") {
            return "Código OTP inválido. Tente novamente."
        }
        if normalized.contains("bloque") || normalized.contains("blocked") {
            return "Usuário bloqueado. Contate o suporte da Certisign."
        }
        if normalized.contains("expirad") || normalized.contains("expired") ||
           normalized.contains("sessao") || normalized.contains("session") {
            return "Sessão expirada. Refaça o login."
        }
        return nil
    }

    /// Heuristic to decide whether a `signHash` error should trigger a
    /// transparent cache invalidation + re-authentication.
    private static func isSessionInvalidError(_ error: Error) -> Bool {
        if let remoteError = error as? RemoteIdSignature.RemoteIdError {
            switch remoteError {
            case .httpError(let statusCode, _) where statusCode == 401 || statusCode == 403:
                return true
            case .serverError(let message), .unexpectedResponse(let message):
                let normalized = message.lowercased()
                    .folding(options: .diacriticInsensitive, locale: .init(identifier: "pt_BR"))
                return normalized.contains("sessao") ||
                       normalized.contains("session") ||
                       normalized.contains("token") ||
                       normalized.contains("expirad") ||
                       normalized.contains("expired") ||
                       normalized.contains("autoriz") ||
                       normalized.contains("unauthorized")
            default:
                return false
            }
        }
        return false
    }

    // MARK: - Remote HSM session

    private static let maxPasswordAttempts = 3

    private static func openRemoteSession() throws -> String {
        if let token = currentValidSessionToken() {
            FileLogger.shared.log("CertTokenExtension: reusing cached session token")
            return token
        }

        var errorMessage: String? = nil

        for attempt in 1...maxPasswordAttempts {
            guard let credentials = requestCredentials(errorMessage: errorMessage) else {
                if passwordWasCancelled {
                    throw NSError(domain: "CertTokenExtension", code: -5, userInfo: [
                        NSLocalizedDescriptionKey: "Password entry cancelled by user"
                    ])
                }
                throw NSError(domain: "CertTokenExtension", code: -6, userInfo: [
                    NSLocalizedDescriptionKey: "Password request timed out"
                ])
            }

            NSLog("CertTokenExtension: received credentials (otp length: %d)", credentials.otp.count)
            FileLogger.shared.log("CertTokenExtension: received credentials, calling RemoteIdSignature.openSession")

            do {
                let result = try RemoteIdSignature.openSession(
                    pin: credentials.password,
                    otp: credentials.otp
                )
                cacheSessionToken(result.sessionToken)
                NSLog("CertTokenExtension: remote session opened successfully")
                FileLogger.shared.log("CertTokenExtension: remote session opened successfully")
                return result.sessionToken
            } catch {
                let friendly = Self.friendlyAuthErrorMessage(error)
                NSLog("CertTokenExtension: openSession attempt %d/%d failed: %@",
                      attempt, maxPasswordAttempts, error.localizedDescription)
                FileLogger.shared.log("CertTokenExtension: openSession attempt \(attempt)/\(maxPasswordAttempts) failed: \(error.localizedDescription) (friendly=\(friendly))")

                if attempt < maxPasswordAttempts {
                    errorMessage = "Tentativa \(attempt) de \(maxPasswordAttempts): \(friendly)"
                }
            }
        }

        let finalMessage = "Número máximo de tentativas excedido."
        FileLogger.shared.log("CertTokenExtension: \(finalMessage)")
        throw NSError(domain: "CertTokenExtension", code: -2, userInfo: [
            NSLocalizedDescriptionKey: finalMessage
        ])
    }

    override init(token: TKToken) {
        super.init(token: token)
        NSLog(">[NSLog]init do TokenSession")
        print(">[print]init do TokenSession")
        FileLogger.shared.log(">[FileLogger.sharedv4] init do TokenSession")
        delegate = self
    }

    func tokenSession(
    _ session: TKTokenSession,
    supports operation: TKTokenOperation,
    keyObjectID: Any,
    algorithm: TKTokenKeyAlgorithm
    ) -> Bool {
        switch operation {
        case .signData:
            let ok = algorithm.supportsAlgorithm(.rsaSignatureRaw)
            NSLog("CertTokenExtension: supports signData key=%@ -> %@",
                String(describing: keyObjectID), ok ? "YES" : "NO")
            return ok
        case .decryptData:
            let ok = algorithm.supportsAlgorithm(.rsaEncryptionRaw)
            NSLog("CertTokenExtension: supports decryptData key=%@ -> %@",
                String(describing: keyObjectID), ok ? "YES" : "NO")
            return ok
        default:
            NSLog("CertTokenExtension: supports op=%d -> NO (unhandled)",
                operation.rawValue)
            return false
        }
    }

    // DigestInfo ASN.1 prefixes (RFC 8017 Section 9.2 Notes)
    private static let sha256DigestInfoPrefix: [UInt8] = [
        0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86,
        0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05,
        0x00, 0x04, 0x20
    ]
    private static let sha384DigestInfoPrefix: [UInt8] = [
        0x30, 0x41, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86,
        0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02, 0x05,
        0x00, 0x04, 0x30
    ]
    private static let sha512DigestInfoPrefix: [UInt8] = [
        0x30, 0x51, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86,
        0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03, 0x05,
        0x00, 0x04, 0x40
    ]

    /// Strips PKCS#1 v1.5 padding (0x00 0x01 [0xFF..] 0x00 [payload])
    /// and returns the inner payload (typically a DigestInfo).
    private static func stripPKCS1v15Padding(from data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 11,
              bytes[0] == 0x00,
              bytes[1] == 0x01 else { return nil }

        var i = 2
        while i < bytes.count && bytes[i] == 0xFF { i += 1 }
        guard i < bytes.count, bytes[i] == 0x00 else { return nil }
        i += 1
        guard i < bytes.count else { return nil }
        return Data(bytes[i...])
    }

    /// Strips DigestInfo ASN.1 wrapper, returning just the raw hash
    /// and its algorithm name.
    private static func extractHash(from digestInfo: Data) -> (hash: Data, algorithm: String)? {
        let bytes = [UInt8](digestInfo)
        if bytes.starts(with: sha256DigestInfoPrefix) && bytes.count == 19 + 32 {
            return (Data(bytes.suffix(32)), "SHA256")
        }
        if bytes.starts(with: sha384DigestInfoPrefix) && bytes.count == 19 + 48 {
            return (Data(bytes.suffix(48)), "SHA384")
        }
        if bytes.starts(with: sha512DigestInfoPrefix) && bytes.count == 19 + 64 {
            return (Data(bytes.suffix(64)), "SHA512")
        }
        return nil
    }

    func tokenSession(
        _ session: TKTokenSession,
        sign dataToSign: Data,
        keyObjectID: Any,
        algorithm: TKTokenKeyAlgorithm
    ) throws -> Data {
        NSLog("CertTokenExtension: sign requested for key %@ (%d bytes)",
              String(describing: keyObjectID), dataToSign.count)
        FileLogger.shared.log("CertTokenExtension: sign requested (\(dataToSign.count) bytes), hex=\(dataToSign.map { String(format: "%02x", $0) }.joined())")

        let (hashData, hashAlgorithm) = Self.unwrapHash(from: dataToSign)

        do {
            return try Self.signWithCachedOrFreshSession(hashData: hashData, hashAlgorithm: hashAlgorithm)
        } catch {
            FileLogger.shared.log("CertTokenExtension: sign failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Returns the hash + algorithm pair to send to the HSM, stripping any
    /// DigestInfo/PKCS#1 v1.5 wrapper that the caller may have applied.
    private static func unwrapHash(from dataToSign: Data) -> (hash: Data, algorithm: String) {
        if let extracted = extractHash(from: dataToSign) {
            FileLogger.shared.log("CertTokenExtension: stripped DigestInfo, raw hash=\(extracted.hash.count) bytes, algorithm=\(extracted.algorithm)")
            return (extracted.hash, extracted.algorithm)
        }
        if let innerPayload = stripPKCS1v15Padding(from: dataToSign),
           let extracted = extractHash(from: innerPayload) {
            FileLogger.shared.log("CertTokenExtension: stripped PKCS#1 v1.5 padding + DigestInfo, raw hash=\(extracted.hash.count) bytes, algorithm=\(extracted.algorithm)")
            return (extracted.hash, extracted.algorithm)
        }
        FileLogger.shared.log("CertTokenExtension: no DigestInfo/PKCS#1 wrapper detected, dataToSign=\(dataToSign.count) bytes, passing as-is")
        return (dataToSign, "SHA256")
    }

    /// Signs `hashData` against the HSM, transparently re-authenticating once
    /// if the first attempt fails with what looks like an expired/invalid
    /// server-side session. Any other failure mode is propagated immediately.
    private static func signWithCachedOrFreshSession(hashData: Data, hashAlgorithm: String) throws -> Data {
        let sessionToken = try openRemoteSession()

        do {
            FileLogger.shared.log("CertTokenExtension: calling RemoteIdSignature.signHash")
            let signature = try RemoteIdSignature.signHash(
                sessionToken: sessionToken,
                hashData: hashData,
                algorithm: hashAlgorithm
            )
            FileLogger.shared.log("CertTokenExtension: remote sign succeeded (\(signature.count) bytes)")
            NSLog("CertTokenExtension: remote sign succeeded (%d bytes)", signature.count)
            return signature
        } catch {
            guard isSessionInvalidError(error) else {
                throw error
            }
            FileLogger.shared.log("CertTokenExtension: signHash reported session-invalid (\(error.localizedDescription)); invalidating cache and retrying once")
            invalidateCachedSession()

            let freshToken = try openRemoteSession()
            FileLogger.shared.log("CertTokenExtension: retrying signHash with fresh session")
            let signature = try RemoteIdSignature.signHash(
                sessionToken: freshToken,
                hashData: hashData,
                algorithm: hashAlgorithm
            )
            FileLogger.shared.log("CertTokenExtension: remote sign succeeded after re-auth (\(signature.count) bytes)")
            NSLog("CertTokenExtension: remote sign succeeded after re-auth (%d bytes)", signature.count)
            return signature
        }
    }

    func tokenSession(
        _ session: TKTokenSession,
        decrypt ciphertext: Data,
        keyObjectID: Any,
        algorithm: TKTokenKeyAlgorithm
    ) throws -> Data {
        NSLog("CertTokenExtension: decrypt requested for key %@ (%d bytes)",
              String(describing: keyObjectID), ciphertext.count)

        throw NSError(domain: "CertTokenExtension", code: -4, userInfo: [
            NSLocalizedDescriptionKey: "Remote decrypt not yet implemented"
        ])
    }
}
