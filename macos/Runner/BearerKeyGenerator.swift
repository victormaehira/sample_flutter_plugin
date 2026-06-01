import Foundation
import Security

enum BearerKeyGenerator {
    static let defaultApplicationTag = "br.com.certisign.signtoken.bearerKey"

    enum GeneratorError: LocalizedError {
        case keyAlreadyExists(applicationTag: String, scope: String)
        case keychainQueryFailed(OSStatus, String)
        case keyGenerationFailed(String)
        case publicKeyExportFailed(String)

        var errorDescription: String? {
            switch self {
            case .keyAlreadyExists(let applicationTag, let scope):
                return "já existe uma chave com tag '\(applicationTag)' neste \(scope); abortando"
            case .keychainQueryFailed(let status, let detail):
                return "consulta ao keychain falhou (OSStatus \(status): \(detail))"
            case .keyGenerationFailed(let detail):
                return "SecKeyCreateRandomKey falhou: \(detail)"
            case .publicKeyExportFailed(let detail):
                return "SecKeyCopyExternalRepresentation falhou: \(detail)"
            }
        }
    }

    /// Gera um par RSA 2048 no keychain e devolve a chave pública em PEM.
    /// Lança `keyAlreadyExists` se já existir uma chave com o mesmo
    /// `applicationTag`; quem precisar de semântica get-or-create deve
    /// chamar `ensure(keyLabel:applicationTag:)`.
    static func generate(
        keyLabel: String,
        applicationTag: String = defaultApplicationTag
    ) throws -> String {
        try validateInputs(keyLabel: keyLabel, applicationTag: applicationTag)

        let accessGroup = resolveAccessGroup()

        switch try keyLookupStatus(applicationTag: applicationTag, accessGroup: accessGroup) {
        case .found:
            let scope = accessGroup.map { "access group '\($0)'" } ?? "keychain local"
            throw GeneratorError.keyAlreadyExists(applicationTag: applicationTag, scope: scope)
        case .notFound:
            break
        }

        return try createNewKey(
            keyLabel: keyLabel,
            applicationTag: applicationTag,
            accessGroup: accessGroup
        )
    }

    /// Get-or-create: se já existir uma chave privada RSA com o
    /// `applicationTag` informado no keychain, devolve a pública dela em
    /// PEM; caso contrário, cria uma nova com o `keyLabel` informado
    /// (mesma lógica do `generate`) e devolve a pública em PEM. Idempotente
    /// — chamadas repetidas devolvem o mesmo PEM enquanto a chave existir.
    static func ensure(
        keyLabel: String,
        applicationTag: String = defaultApplicationTag
    ) throws -> String {
        try validateInputs(keyLabel: keyLabel, applicationTag: applicationTag)

        let accessGroup = resolveAccessGroup()

        switch try keyLookupStatus(applicationTag: applicationTag, accessGroup: accessGroup) {
        case .found:
            let existing = try loadPrivateKey(
                applicationTag: applicationTag,
                accessGroup: accessGroup
            )
            return try exportPublicKey(from: existing)
        case .notFound:
            return try createNewKey(
                keyLabel: keyLabel,
                applicationTag: applicationTag,
                accessGroup: accessGroup
            )
        }
    }

    private static func validateInputs(keyLabel: String, applicationTag: String) throws {
        guard !keyLabel.isEmpty else {
            throw GeneratorError.keyGenerationFailed("keyLabel não pode ser vazio")
        }
        guard !applicationTag.isEmpty else {
            throw GeneratorError.keyGenerationFailed("applicationTag não pode ser vazio")
        }
    }

    private static func createNewKey(
        keyLabel: String,
        applicationTag: String,
        accessGroup: String?
    ) throws -> String {
        let tag = Data(applicationTag.utf8)
        var privateKeyAttrs: [CFString: Any] = [
            kSecAttrIsPermanent: true,
            kSecAttrApplicationTag: tag,
            kSecAttrLabel: keyLabel,
        ]
        if let accessGroup {
            privateKeyAttrs[kSecAttrAccessGroup] = accessGroup
        }

        var attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: privateKeyAttrs,
        ]
        if accessGroup != nil {
            attributes[kSecUseDataProtectionKeychain] = true
        }

        var keyError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &keyError) else {
            let desc = keyError?.takeRetainedValue().localizedDescription ?? "erro desconhecido"
            throw GeneratorError.keyGenerationFailed(desc)
        }

        return try exportPublicKey(from: privateKey)
    }

    private static func loadPrivateKey(
        applicationTag: String,
        accessGroup: String?
    ) throws -> SecKey {
        let tag = Data(applicationTag.utf8)
        var query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: tag,
            kSecReturnRef: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup] = accessGroup
            query[kSecUseDataProtectionKeychain] = true
        }

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let result = item else {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "sem descrição"
            throw GeneratorError.keychainQueryFailed(status, detail)
        }

        guard CFGetTypeID(result) == SecKeyGetTypeID() else {
            throw GeneratorError.publicKeyExportFailed("item retornado pelo keychain não é uma SecKey")
        }

        return result as! SecKey
    }

    private static func exportPublicKey(from privateKey: SecKey) throws -> String {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw GeneratorError.publicKeyExportFailed("SecKeyCopyPublicKey falhou")
        }

        var exportError: Unmanaged<CFError>?
        guard let publicKeyDER = SecKeyCopyExternalRepresentation(publicKey, &exportError) else {
            let desc = exportError?.takeRetainedValue().localizedDescription ?? "erro desconhecido"
            throw GeneratorError.publicKeyExportFailed(desc)
        }

        return pemEncodePublicKey(publicKeyDER as Data)
    }

    private static func resolveAccessGroup() -> String? {
        guard let task = SecTaskCreateFromSelf(nil) else {
            return nil
        }

        guard let groups = SecTaskCopyValueForEntitlement(
            task,
            "keychain-access-groups" as CFString,
            nil
        ) as? [String], let group = groups.first else {
            return nil
        }

        return group
    }

    private enum KeyLookupStatus {
        case found
        case notFound
    }

    private static func keyLookupStatus(
        applicationTag: String,
        accessGroup: String?
    ) throws -> KeyLookupStatus {
        let tag = Data(applicationTag.utf8)
        var query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: tag,
            kSecReturnRef: false,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup] = accessGroup
            query[kSecUseDataProtectionKeychain] = true
        }

        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess { return .found }
        if status == errSecItemNotFound { return .notFound }

        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "sem descrição"
        throw GeneratorError.keychainQueryFailed(status, detail)
    }

    private static func pemEncodePublicKey(_ der: Data) -> String {
        let base64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN PUBLIC KEY-----\n\(base64)\n-----END PUBLIC KEY-----\n"
    }
}
