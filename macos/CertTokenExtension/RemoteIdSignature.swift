import Foundation
import Security

enum RemoteIdSignature {

    /// Base do endpoint do HSM. Lê do `remoteid.properties` empacotado no
    /// `.appex` via `RemoteConfig`; veja `RemoteConfig.swift` para detalhes
    /// e para o ponto de extensão de override por App Group.
    static var baseURL: String { RemoteConfig.shared.remoteIdBaseURL }

    private static let openSessionPath = "/api/signature/tokensessao"
    private static let signHashPath = "/api/signature/requestHashSessionSignature"

    /// Serial do certificado (primeira parte do `<KeyName>` em
    /// `wallet.xml`, antes do `;`).
    static var serialNumber: String { WalletConfig.shared.serialNumber }
    /// `<DesktopCode>` em `wallet.xml`.
    static var desktopCode: String { WalletConfig.shared.desktopCode }
    /// DN do emissor do certificado (segunda parte do `<KeyName>`,
    /// depois do `;`, com whitespace normalizado).
    static var issue: String { WalletConfig.shared.issue }
    static let pushHardCoded = false
    static let nomeAplicacaoDesktopHardCoded = ""

    // Identificadores da chave RSA usada para assinar o bearer token.
    // A chave é gravada no data-protection keychain pelo CLI installBearerKey
    // (e, no futuro, pelo handler MethodChannel chamado pela UI Flutter).
    static let bearerKeyAccessGroup = "SY9CHW6UF7.br.com.certisign.signtoken.shared"
    /// Label informativo da bearer key usado em logs e mensagens de erro.
    /// O valor vem do `<PrivateKeyReference>` em `wallet.xml` (via
    /// `WalletConfig`). A query real do keychain continua usando
    /// `bearerKeyApplicationTag` — a migração desse identificador para o
    /// XML ficará para um próximo passo.
    static var bearerKeyLabel: String { WalletConfig.shared.privateKeyReference }
    static let bearerKeyApplicationTag = "br.com.certisign.signtoken.bearerKey"
    
    // MARK: - Open Session
    struct SessionResult {
        let sessionToken: String
    }

    static func openSession(
        pin: String,
        otp: String
    ) throws -> SessionResult {
        let body: [String: Any] = [
            "desktopCode": desktopCode,
            "pin": pin,
            "otp": otp,
            "push": pushHardCoded,
            "nomeAplicacaoDesktop": nomeAplicacaoDesktopHardCoded,
            "issue": issue,
            "serialNumber": serialNumber
        ]

        FileLogger.shared.log("RemoteIdSignature: openSession serial=\(serialNumber) issuer=\(issue)")

        let response = try performRequest(path: openSessionPath, body: body)

        guard let status = response["status"] as? Bool else {
            throw RemoteIdError.unexpectedResponse("Missing 'status' field in openSession response")
        }

        if status {
            guard let token = response["token"] as? String, !token.isEmpty else {
                throw RemoteIdError.unexpectedResponse("Missing 'token' in successful openSession response")
            }
            FileLogger.shared.log("RemoteIdSignature: openSession succeeded, token length=\(token.count)")
            return SessionResult(sessionToken: token)
        } else {
            let message = response["message"] as? String ?? "Erro desconhecido ao abrir sessao"
            throw RemoteIdError.serverError(message)
        }
    }

    // MARK: - Sign Hash

    static func signHash(
        sessionToken: String,
        hashData: Data,
        algorithm: String = "SHA256"
    ) throws -> Data {
        let hashBase64 = hashData.base64EncodedString()

        let body: [String: Any] = [
            "desktopCode": desktopCode,
            "sessionToken": sessionToken,
            "issue": issue,
            "serialNumber": serialNumber,
            "algorithm": algorithm,
            "hashArray": [
                ["id": 0, "hash": hashBase64]
            ]
        ]

        FileLogger.shared.log("RemoteIdSignature: signHash hashLen=\(hashData.count) algorithm=\(algorithm) hashHex=\(hashData.map { String(format: "%02x", $0) }.joined())")

        let response = try performRequest(path: signHashPath, body: body)

        guard let status = response["status"] as? Bool else {
            throw RemoteIdError.unexpectedResponse("Missing 'status' field in signHash response")
        }

        guard status else {
            let message = response["message"] as? String ?? "Erro desconhecido na assinatura"
            throw RemoteIdError.serverError(message)
        }

        guard let idArray = response["idArray"] as? [[String: Any]],
              let firstResult = idArray.first else {
            throw RemoteIdError.unexpectedResponse("Missing 'idArray' in signHash response")
        }

        guard let itemStatus = firstResult["status"] as? Bool, itemStatus else {
            let message = firstResult["message"] as? String ?? "Assinatura rejeitada pelo servidor"
            throw RemoteIdError.serverError(message)
        }

        guard let signatureBase64 = firstResult["signatureBase64"] as? String,
              let signatureData = Data(base64Encoded: signatureBase64) else {
            throw RemoteIdError.unexpectedResponse("Missing or invalid 'signatureBase64' in signHash response")
        }

        FileLogger.shared.log("RemoteIdSignature: signHash succeeded, signatureLen=\(signatureData.count)")
        return signatureData
    }

    // MARK: - Bearer Token Signing

    private static var cachedSigningKey: SecKey?

    private static func loadSigningKey() throws -> SecKey {
        if let key = cachedSigningKey { return key }

        let tag = Data(bearerKeyApplicationTag.utf8)
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: tag,
            kSecAttrAccessGroup: bearerKeyAccessGroup,
            kSecUseDataProtectionKeychain: true,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let result = item else {
            let extra = SecCopyErrorMessageString(status, nil) as String? ?? "sem descrição"
            FileLogger.shared.log("RemoteIdSignature: bearer key lookup failed OSStatus=\(status) (\(extra))")
            throw RemoteIdError.unexpectedResponse(
                "Bearer key '\(bearerKeyLabel)' não encontrada no keychain (OSStatus \(status): \(extra))")
        }

        let secKey = result as! SecKey
        cachedSigningKey = secKey
        FileLogger.shared.log("RemoteIdSignature: bearer key carregada do keychain (label=\(bearerKeyLabel))")
        return secKey
    }

    /// Replicates RequestHashSignatureData.conteudoAssinavel() from the Java backend.
    /// Fields are concatenated in alphabetical order by field name.
    private static func conteudoAssinavel(from body: [String: Any]) -> String {
        var sb = ""
        if let v = body["algorithm"] as? String { sb += v }
        if let v = body["desktopCode"] as? String { sb += v }
        if let hashArray = body["hashArray"] as? [[String: Any]] {
            for item in hashArray {
                if let hash = item["hash"] as? String { sb += hash }
                if let id = item["id"] as? Int { sb += String(id) }
                else if let id = item["id"] as? String { sb += id }
            }
        }
        if let v = body["issue"] as? String { sb += v }
        if let v = body["momento"] as? String { sb += v }
        if let v = body["nomeAplicacaoDesktop"] as? String { sb += v }
        if let v = body["otp"] as? String { sb += v }
        if let v = body["pin"] as? String { sb += v }
        if let v = body["push"] as? Bool, v { sb += "push" }
        if let v = body["serialNumber"] as? String { sb += v }
        if let v = body["sessionToken"] as? String { sb += v }
        if let v = body["systemId"] as? String { sb += v }
        return sb
    }

    private static func createBearerToken(for body: [String: Any]) throws -> String {
        let signable = conteudoAssinavel(from: body)
        FileLogger.shared.log("RemoteIdSignature: conteudoAssinavel = \(signable)")

        guard let signableData = signable.data(using: .utf8) else {
            throw RemoteIdError.unexpectedResponse("Failed to encode conteudoAssinavel to UTF-8")
        }

        let key = try loadSigningKey()

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            key,
            .rsaSignatureMessagePKCS1v15SHA256,
            signableData as CFData,
            &error
        ) else {
            let desc = error?.takeRetainedValue().localizedDescription ?? "unknown error"
            throw RemoteIdError.unexpectedResponse("Failed to sign bearer token: \(desc)")
        }

        return (signature as Data).base64EncodedString()
    }

    // MARK: - HTTP Transport

    private static func performRequest(path: String, body: [String: Any]) throws -> [String: Any] {
        guard let url = URL(string: baseURL + path) else {
            throw RemoteIdError.invalidURL(baseURL + path)
        }

        let jsonData = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)

        if let requestString = String(data: jsonData, encoding: .utf8) {
            FileLogger.shared.log("RemoteIdSignature: REQUEST \(path) -> \(requestString)")
        }

        let bearerToken = try createBearerToken(for: body)
        FileLogger.shared.log("RemoteIdSignature: BEARER \(path) -> \(bearerToken)")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = jsonData
        request.timeoutInterval = 30

        let semaphore = DispatchSemaphore(value: 0)
        var responseData: Data?
        var responseError: Error?
        var httpStatusCode: Int = 0

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            responseData = data
            responseError = error
            if let httpResponse = response as? HTTPURLResponse {
                httpStatusCode = httpResponse.statusCode
            }
            semaphore.signal()
        }
        task.resume()

        let waitResult = semaphore.wait(timeout: .now() + 60)
        if waitResult == .timedOut {
            task.cancel()
            throw RemoteIdError.timeout(path)
        }

        if let error = responseError {
            NSLog("RemoteIdSignature: network error on %@: %@", path, error.localizedDescription)
            throw RemoteIdError.networkError(error)
        }

        guard httpStatusCode / 100 == 2 else {
            var serverMessage = "HTTP \(httpStatusCode)"
            if let data = responseData {
                let responseBody = String(data: data, encoding: .utf8) ?? "(binary)"
                FileLogger.shared.log("RemoteIdSignature: ERROR RESPONSE \(path) [HTTP \(httpStatusCode)] -> \(responseBody)")
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let message = json["message"] as? String {
                    serverMessage += ": \(message)"
                }
            }
            NSLog("RemoteIdSignature: HTTP error on %@: %@", path, serverMessage)
            throw RemoteIdError.httpError(statusCode: httpStatusCode, message: serverMessage)
        }

        guard let data = responseData, !data.isEmpty else {
            throw RemoteIdError.unexpectedResponse("Empty response body from \(path)")
        }

        if let responseString = String(data: data, encoding: .utf8) {
            FileLogger.shared.log("RemoteIdSignature: RESPONSE \(path) [HTTP \(httpStatusCode)] -> \(responseString)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteIdError.unexpectedResponse("Failed to parse JSON response from \(path)")
        }

        return json
    }

    // MARK: - Errors

    enum RemoteIdError: LocalizedError {
        case invalidURL(String)
        case timeout(String)
        case networkError(Error)
        case httpError(statusCode: Int, message: String)
        case serverError(String)
        case unexpectedResponse(String)

        var errorDescription: String? {
            switch self {
            case .invalidURL(let url):
                return "URL invalida: \(url)"
            case .timeout(let path):
                return "Timeout na requisicao: \(path)"
            case .networkError(let error):
                return "Erro de rede: \(error.localizedDescription)"
            case .httpError(_, let message):
                return message
            case .serverError(let message):
                return message
            case .unexpectedResponse(let detail):
                return "Resposta inesperada do servidor: \(detail)"
            }
        }
    }
}
