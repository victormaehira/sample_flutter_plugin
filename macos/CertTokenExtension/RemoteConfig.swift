import Foundation

/// Centraliza a leitura do arquivo `remoteid.properties` empacotado dentro
/// do `.appex`. Mantém um cache em memória para evitar I/O repetido em cada
/// chamada de assinatura.
///
/// Por enquanto a fonte é apenas o bundle. Quando habilitarmos override
/// via App Group, `mergeOverrideIfPresent(_:)` passa a procurar
/// `~/Library/Group Containers/<group>/remoteid.properties` e sobrescreve
/// as chaves correspondentes — sem mexer em quem consome este singleton.
final class RemoteConfig {

    static let shared = RemoteConfig()

    /// Default que entra em vigor quando o arquivo está ausente do bundle
    /// (build quebrado, regressão em pbxproj, etc.). Evita queda silenciosa
    /// para `nil`/crash em produção; o problema fica visível pelos logs.
    private static let fallbackRemoteIdHost = "remoteidcertisign.com.br"

    private static let propertiesResourceName = "remoteid"
    private static let propertiesResourceExtension = "properties"
    private static let remoteIdURLKey = "remoteid.url"

    private let properties: [String: String]
    private let usedFallback: Bool

    private init() {
        let bundleDefaults = Self.loadFromBundle()
        let merged = Self.mergeOverrideIfPresent(bundleDefaults)
        if merged.isEmpty {
            FileLogger.shared.log(
                "RemoteConfig: nenhum properties carregado (bundle ausente?), usando fallbacks hard-coded")
            self.properties = [:]
            self.usedFallback = true
        } else {
            self.properties = merged
            self.usedFallback = false
            FileLogger.shared.log(
                "RemoteConfig: carregadas \(merged.count) chaves do bundle (keys=\(merged.keys.sorted()))")
        }
    }

    /// `https://<host>` pronto para uso. Se o arquivo está ausente ou a
    /// chave não está definida, cai no host hard-coded de fallback.
    var remoteIdBaseURL: String {
        let host = properties[Self.remoteIdURLKey] ?? Self.fallbackRemoteIdHost
        if properties[Self.remoteIdURLKey] == nil {
            FileLogger.shared.log(
                "RemoteConfig: chave \(Self.remoteIdURLKey) ausente; usando fallback \(Self.fallbackRemoteIdHost)")
        }
        return "https://\(host)"
    }

    // MARK: - Loaders

    private static func loadFromBundle() -> [String: String] {
        guard let url = Bundle.main.url(
            forResource: propertiesResourceName,
            withExtension: propertiesResourceExtension
        ) else {
            FileLogger.shared.log(
                "RemoteConfig: \(propertiesResourceName).\(propertiesResourceExtension) não encontrado em Bundle.main")
            return [:]
        }

        do {
            let contents = try String(contentsOf: url, encoding: .utf8)
            return parseProperties(contents)
        } catch {
            FileLogger.shared.log(
                "RemoteConfig: falha ao ler \(url.path): \(error.localizedDescription)")
            return [:]
        }
    }

    /// Hook para a evolução B/C: hoje devolve os defaults intactos.
    /// Quando habilitarmos App Group, aqui é onde lemos
    /// `~/Library/Group Containers/<group>/remoteid.properties` e fazemos
    /// `defaults.merging(override) { _, new in new }`.
    private static func mergeOverrideIfPresent(_ defaults: [String: String]) -> [String: String] {
        return defaults
    }

    // MARK: - Parser

    /// Parser minimalista de `.properties`:
    /// - linhas vazias e comentários (`#` ou `!`) são ignorados;
    /// - cada linha é dividida no PRIMEIRO `=`;
    /// - chave e valor têm whitespace removido nas pontas.
    static func parseProperties(_ contents: String) -> [String: String] {
        var result: [String: String] = [:]
        contents.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }).forEach { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return }
            guard !line.hasPrefix("#") && !line.hasPrefix("!") else { return }
            guard let separatorIndex = line.firstIndex(of: "=") else { return }
            let key = line[..<separatorIndex].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separatorIndex)...]
                .trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return }
            result[key] = value
        }
        return result
    }
}
