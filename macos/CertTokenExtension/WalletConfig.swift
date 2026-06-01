import Foundation

/// Centraliza a leitura do `wallet.xml` empacotado dentro do `.appex` e do
/// override gravado pelo host (camada Flutter via `WalletWriter`) no App
/// Group container compartilhado.
///
/// Cache em memória é invalidado por `mtime` do override: cada acesso a
/// um getter chama `ensureFresh()`, que faz `stat` no `wallet.xml` do
/// Group Container e re-merge quando o arquivo é criado, modificado ou
/// removido. Stat() em arquivo local é barato (~µs) e a cadência de
/// chamadas da extension é baixa (1 vez por sessão CTK), então é
/// preferível pagar este custo a obrigar relançamento do appex após
/// `Configurar conta`.
///
/// Espelha o padrão de `RemoteConfig` (mesmo arquivo, mesma extensão), mas
/// é separado por:
///   - formato distinto (XML vs `.properties`);
///   - escopo distinto (identidade/wallet vs endpoint do HSM).
final class WalletConfig {

    static let shared = WalletConfig()

    /// Defaults que entram em vigor quando o XML está ausente do bundle ou
    /// quando o campo correspondente não veio preenchido. Espelham os
    /// valores históricos hard-coded em `RemoteIdSignature.swift` para
    /// preservar comportamento se algo der errado no carregamento.
    private static let fallbackPrivateKeyReference = "signtoken-bearer-key"
    private static let fallbackDesktopCode = "28db78d7-252d-48f0-a613-01d7c89289c9"
    private static let fallbackSerialNumber = "5fc79cc5ece66260482c639ce17fb067"
    private static let fallbackIssue =
        "CN=AC Certisign RFB G5,OU=Secretaria da Receita Federal do Brasil - RFB,O=ICP-Brasil,C=BR"

    private static let resourceName = "wallet"
    private static let resourceExtension = "xml"

    /// App Group ID compartilhado com o host (`signtoken_desktop`).
    /// Espelha o valor declarado em
    /// `macos/CertTokenExtension/CertTokenExtension.entitlements` e em
    /// `macos/Runner/{Debug,Release}*.entitlements`. Mesmo team prefix
    /// (`SY9CHW6UF7`) usado pelo `keychain-access-groups`.
    private static let appGroupID = "SY9CHW6UF7.br.com.certisign.signtoken.shared"

    /// Caminhos XPath-like usados como chave no dicionário interno. A
    /// estratégia path-aware permite distinguir tags com o mesmo nome em
    /// níveis diferentes do XML (ex.: `DisplayName`, `Code`).
    private static let privateKeyReferencePath = "/DesktopID/PrivateKeyReference"
    private static let desktopCodePath = "/DesktopID/RemoteIDInstallations/RemoteIDInstallation/DesktopCode"
    private static let keyNamePath =
        "/DesktopID/RemoteIDInstallations/RemoteIDInstallation/Wallet/KeyReferences/KeyReference/KeyName"

    /// Defaults parseados do bundle uma única vez no init. Não muda em
    /// runtime (o bundle do appex é read-only). O override é re-mesclado
    /// em cima destes em `ensureFresh()`.
    private let bundleDefaults: [String: String]
    /// Lock para proteger `fields` e `overrideMtime` contra acesso
    /// concorrente — chamadas vindas do CryptoTokenKit podem chegar de
    /// queues distintas.
    private let lock = NSLock()
    /// Resultado do último merge (bundle + override). Reescrito por
    /// `ensureFresh()` quando o mtime do override muda.
    private var fields: [String: String]
    /// `mtime` do `wallet.xml` no App Group container vista no último
    /// merge. `nil` quando o override não existe (primeira execução, ou
    /// arquivo apagado entre dois acessos). Comparada a cada
    /// `ensureFresh()` para decidir se vale re-parsear.
    private var overrideMtime: Date?

    private init() {
        let bundleDefaults = Self.loadFromBundle()
        let merge = Self.mergeOverrideIfPresent(bundleDefaults)
        self.bundleDefaults = bundleDefaults
        self.fields = merge.fields
        self.overrideMtime = merge.overrideMtime
        if merge.fields.isEmpty {
            FileLogger.shared.log(
                "WalletConfig: nenhum wallet.xml carregado (bundle ausente?), usando fallbacks hard-coded")
        } else {
            FileLogger.shared.log(
                "WalletConfig: carregadas \(merge.fields.count) chaves no boot (paths=\(merge.fields.keys.sorted())), overrideMtime=\(String(describing: merge.overrideMtime))")
        }
    }

    /// Re-merge bundle + override se o `mtime` do override mudou desde o
    /// último merge (criação, modificação ou remoção). Chamado em cada
    /// getter para garantir leitura sem rebuild após o host gravar nova
    /// versão do `wallet.xml`. Custos: 1 stat() + lock por leitura;
    /// 1 reparse XML quando mtime difere.
    private func ensureFresh() {
        lock.lock()
        defer { lock.unlock() }

        guard let walletURL = Self.overrideURL() else {
            // Sem App Group container disponível: nada a invalidar.
            return
        }

        let currentMtime = Self.mtime(of: walletURL)
        if currentMtime == overrideMtime {
            return
        }

        let merge = Self.mergeOverrideIfPresent(bundleDefaults)
        fields = merge.fields
        overrideMtime = merge.overrideMtime
        FileLogger.shared.log(
            "WalletConfig: override mtime mudou (\(String(describing: overrideMtime))), recarregadas \(merge.fields.count) chaves (paths=\(merge.fields.keys.sorted()))")
    }

    /// Valor de `<DesktopID><PrivateKeyReference>` do `wallet.xml`. Se o
    /// arquivo está ausente ou a tag não está preenchida, cai no fallback
    /// hard-coded e registra um aviso no `FileLogger` para tornar o
    /// problema visível.
    var privateKeyReference: String {
        ensureFresh()
        return value(at: Self.privateKeyReferencePath, fallback: Self.fallbackPrivateKeyReference)
    }

    /// Valor de `<DesktopID><RemoteIDInstallations><RemoteIDInstallation><DesktopCode>`.
    /// Mesma política de fallback/log do `privateKeyReference`.
    var desktopCode: String {
        ensureFresh()
        return value(at: Self.desktopCodePath, fallback: Self.fallbackDesktopCode)
    }

    /// Primeira parte do `<KeyName>` em
    /// `<Wallet><KeyReferences><KeyReference>`, antes do `;`. É o serial
    /// number do certificado.
    var serialNumber: String {
        ensureFresh()
        return keyNameComponent(index: 0, fallback: Self.fallbackSerialNumber)
    }

    /// Segunda parte do `<KeyName>` (depois do `;`). É o DN do emissor
    /// do certificado. Quebras de linha + indentação dentro do XML são
    /// colapsadas em um único espaço (ex.: o `wallet.xml` real tem o
    /// nome do emissor quebrado em duas linhas).
    var issue: String {
        ensureFresh()
        return keyNameComponent(index: 1, fallback: Self.fallbackIssue)
    }

    // MARK: - Field accessor

    /// Helper compartilhado pelos accessors escalares: devolve o valor
    /// extraído do XML para o caminho informado, ou o `fallback` (com log
    /// de aviso) se o campo está ausente/vazio. Pressupõe que o caller
    /// já chamou `ensureFresh()` — leitura simples do dicionário sem
    /// novo lock para evitar reentrância.
    private func value(at path: String, fallback: String) -> String {
        if let raw = fields[path], !raw.isEmpty {
            return raw
        }
        FileLogger.shared.log(
            "WalletConfig: \(path) ausente; usando fallback \(fallback)")
        return fallback
    }

    /// Lê `<KeyName>`, normaliza whitespace (qualquer sequência de
    /// espaços/quebras vira um único espaço) e divide na primeira
    /// ocorrência de `;`. Devolve o componente solicitado ou o fallback,
    /// sempre com log explícito quando cair no fallback.
    private func keyNameComponent(index: Int, fallback: String) -> String {
        guard let raw = fields[Self.keyNamePath], !raw.isEmpty else {
            FileLogger.shared.log(
                "WalletConfig: \(Self.keyNamePath) ausente; usando fallback \(fallback)")
            return fallback
        }
        let normalized = raw
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        let parts = normalized.split(
            separator: ";",
            maxSplits: 1,
            omittingEmptySubsequences: false
        )
        guard index < parts.count else {
            FileLogger.shared.log(
                "WalletConfig: \(Self.keyNamePath) sem ';' suficiente para componente \(index); usando fallback \(fallback)")
            return fallback
        }
        let extracted = String(parts[index]).trimmingCharacters(in: .whitespaces)
        if extracted.isEmpty {
            FileLogger.shared.log(
                "WalletConfig: componente \(index) de \(Self.keyNamePath) vazio; usando fallback \(fallback)")
            return fallback
        }
        return extracted
    }

    // MARK: - Loaders

    private static func loadFromBundle() -> [String: String] {
        guard let url = Bundle.main.url(
            forResource: resourceName,
            withExtension: resourceExtension
        ) else {
            FileLogger.shared.log(
                "WalletConfig: \(resourceName).\(resourceExtension) não encontrado em Bundle.main")
            return [:]
        }

        do {
            let data = try Data(contentsOf: url)
            return parseXML(data: data, sourcePath: url.path)
        } catch {
            FileLogger.shared.log(
                "WalletConfig: falha ao ler \(url.path): \(error.localizedDescription)")
            return [:]
        }
    }

    /// URL do `wallet.xml` no App Group container. `nil` quando o
    /// entitlement de App Group não está presente (não existe nada a
    /// invalidar nesse caso).
    private static func overrideURL() -> URL? {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) else {
            return nil
        }
        return containerURL.appendingPathComponent(resourceName + "." + resourceExtension)
    }

    /// Modification date do arquivo apontado por [url], ou `nil` quando
    /// o arquivo não existe / atributos indisponíveis. Usado pelo
    /// `ensureFresh()` como chave de invalidação.
    private static func mtime(of url: URL) -> Date? {
        guard FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return attrs[.modificationDate] as? Date
    }

    /// Merge do `wallet.xml` no App Group container sobre os defaults do
    /// bundle. O host (camada Flutter via `WalletWriter`) escreve nesse
    /// caminho após onboarding e a extension passa a preferir essa cópia
    /// sem rebuild. Quando o arquivo não existe (primeira execução, ainda
    /// sem `Configurar conta`) ou o entitlement de App Group está
    /// ausente, devolve os defaults intactos.
    ///
    /// Devolve também o `mtime` do override visto neste merge — é a chave
    /// que `ensureFresh()` usa pra detectar mudança em runtime.
    private static func mergeOverrideIfPresent(
        _ defaults: [String: String]
    ) -> (fields: [String: String], overrideMtime: Date?) {
        guard let walletURL = overrideURL() else {
            FileLogger.shared.log(
                "WalletConfig: App Group container indisponível (entitlement ausente?), usando bundle puro")
            return (defaults, nil)
        }
        guard FileManager.default.fileExists(atPath: walletURL.path) else {
            FileLogger.shared.log(
                "WalletConfig: override \(walletURL.path) ainda não existe, usando bundle puro")
            return (defaults, nil)
        }
        let mtime = Self.mtime(of: walletURL)
        do {
            let data = try Data(contentsOf: walletURL)
            let override = parseXML(data: data, sourcePath: walletURL.path)
            if override.isEmpty {
                FileLogger.shared.log(
                    "WalletConfig: override \(walletURL.path) carregado vazio, usando bundle puro")
                return (defaults, mtime)
            }
            FileLogger.shared.log(
                "WalletConfig: override aplicado de \(walletURL.path) (paths=\(override.keys.sorted()))")
            return (defaults.merging(override) { _, new in new }, mtime)
        } catch {
            FileLogger.shared.log(
                "WalletConfig: falha ao ler override \(walletURL.path): \(error.localizedDescription)")
            return (defaults, mtime)
        }
    }

    // MARK: - Parser

    /// Parser path-aware para o `wallet.xml`. Acumula valores indexados pelo
    /// caminho completo do elemento (ex.: `/DesktopID/PrivateKeyReference`).
    /// Em caso de paths repetidos (ex.: várias `<Hierarchy>` em
    /// `<Hierarchies>`), mantém o último valor visto — refinaremos quando
    /// algum consumidor precisar acessar listas.
    static func parseXML(data: Data, sourcePath: String) -> [String: String] {
        let parser = XMLParser(data: data)
        let delegate = WalletXMLDelegate()
        parser.delegate = delegate

        guard parser.parse() else {
            let error = parser.parserError?.localizedDescription ?? "erro desconhecido"
            FileLogger.shared.log(
                "WalletConfig: falha ao parsear \(sourcePath): \(error)")
            return [:]
        }

        return delegate.capturedFields
    }
}

// MARK: - XMLParser delegate

private final class WalletXMLDelegate: NSObject, XMLParserDelegate {

    private(set) var capturedFields: [String: String] = [:]
    private var elementStack: [String] = []
    private var currentText: String = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(elementName)
        currentText = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let path = "/" + elementStack.joined(separator: "/")
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            capturedFields[path] = trimmed
        }
        if !elementStack.isEmpty {
            elementStack.removeLast()
        }
        currentText = ""
    }
}
