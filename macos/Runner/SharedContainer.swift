import Foundation

/// Resolve o caminho do `wallet.xml` no App Group container compartilhado
/// entre o host (`signtoken_desktop`) e a CertTokenExtension. É a fonte
/// única de verdade do XML em runtime — escrita pela camada Flutter via
/// [`WalletWriter`](../../lib/services/wallet_writer.dart) e lida pelo
/// [`WalletConfig`](../CertTokenExtension/WalletConfig.swift) da extension.
///
/// O App Group ID espelha a convenção do `keychain-access-groups`:
/// `<TEAMID>.br.com.certisign.signtoken.shared`. Tanto o host quanto a
/// extension precisam declarar `com.apple.security.application-groups`
/// com este valor (ver `*.entitlements`).
enum SharedContainer {

    /// App Group ID. Hardcoded de propósito: o team prefix vem de
    /// `DEVELOPMENT_TEAM` no `.pbxproj` (mesmo `SY9CHW6UF7` do
    /// `keychain-access-groups`), e o nome do grupo é o reverse-DNS do
    /// app + `shared`.
    static let appGroupID = "SY9CHW6UF7.br.com.certisign.signtoken.shared"

    /// Nome do arquivo dentro do Group Container. Mantido em paridade
    /// com o asset bundled (`assets/config/wallet.xml`).
    static let walletFileName = "wallet.xml"

    /// URL absoluta do `wallet.xml` no Group Container, ou `nil` se o
    /// entitlement de App Group não estiver presente. Não cria o arquivo
    /// — só resolve o caminho.
    static var walletURL: URL? {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) else {
            return nil
        }
        return containerURL.appendingPathComponent(walletFileName)
    }
}
