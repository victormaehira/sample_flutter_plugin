import Foundation
import Security

/// Assina payloads JSON usando a chave RSA `signtoken-bearer-key` que vive no
/// keychain compartilhado (access group `SY9CHW6UF7.br.com.certisign.signtoken.shared`).
///
/// Porta enxuta da logica de assinatura de
/// `macos/CertTokenExtension/RemoteIdSignature.swift` para uso pelo host app.
/// O `.appex` continua tendo sua propria copia para nao introduzir um modulo
/// compartilhado entre target e extension neste passo. Ambos lados implementam
/// o mesmo `conteudoAssinavel` em ordem alfabetica e o mesmo
/// `SecKeyCreateSignature` com `.rsaSignatureMessagePKCS1v15SHA256`.
enum BearerKeySigner {

    static let bearerKeyAccessGroup = "SY9CHW6UF7.br.com.certisign.signtoken.shared"
    static let bearerKeyApplicationTag = "br.com.certisign.signtoken.bearerKey"

    enum SignerError: LocalizedError {
        case keyNotFound(OSStatus, String)
        case invalidKeyClass
        case signatureFailed(String)
        case bodyEncodingFailed

        var errorDescription: String? {
            switch self {
            case .keyNotFound(let status, let detail):
                return "Bearer key '\(bearerKeyApplicationTag)' nao encontrada no keychain (OSStatus \(status): \(detail))"
            case .invalidKeyClass:
                return "Item retornado pelo keychain nao e uma SecKey"
            case .signatureFailed(let detail):
                return "Falha ao assinar bearer: \(detail)"
            case .bodyEncodingFailed:
                return "Falha ao codificar conteudoAssinavel em UTF-8"
            }
        }
    }

    /// Cache em memoria para evitar uma roundtrip de keychain por chamada.
    /// Reproduz o cache equivalente em `RemoteIdSignature.cachedSigningKey`.
    private static var cachedSigningKey: SecKey?

    /// Assina o `body` informado e devolve a assinatura em base64, pronta para
    /// ir no header `Authorization: Bearer <retorno>`.
    static func signBody(_ body: [String: Any]) throws -> String {
        let signable = conteudoAssinavel(from: body)
        guard let signableData = signable.data(using: .utf8) else {
            throw SignerError.bodyEncodingFailed
        }

        let key = try loadSigningKey()

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            key,
            .rsaSignatureMessagePKCS1v15SHA256,
            signableData as CFData,
            &error
        ) else {
            let desc = error?.takeRetainedValue().localizedDescription ?? "erro desconhecido"
            throw SignerError.signatureFailed(desc)
        }

        return (signature as Data).base64EncodedString()
    }

    /// Replica a implementacao Java de `RequestHashSignatureData.conteudoAssinavel()`,
    /// concatenando os campos do body em ordem alfabetica do nome da chave.
    /// MANTER em sincronia com `RemoteIdSignature.conteudoAssinavel` na extension.
    static func conteudoAssinavel(from body: [String: Any]) -> String {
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

    /// Busca a chave privada RSA no keychain compartilhado. Espelho de
    /// `RemoteIdSignature.loadSigningKey()` mas usando `applicationTag`/access
    /// group como fonte de verdade (valores hard-coded acima, identicos aos da
    /// extension e do `BearerKeyGenerator.defaultApplicationTag`).
    static func loadSigningKey() throws -> SecKey {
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
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "sem descricao"
            throw SignerError.keyNotFound(status, detail)
        }

        guard CFGetTypeID(result) == SecKeyGetTypeID() else {
            throw SignerError.invalidKeyClass
        }

        let secKey = result as! SecKey
        cachedSigningKey = secKey
        return secKey
    }
}
