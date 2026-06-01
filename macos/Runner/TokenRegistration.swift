import Foundation
import Security
import CryptoTokenKit

enum TokenRegistration {

    private static let extensionBundleID = "br.com.certisign.signtoken.CertTokenExtension"
    private static let tokenInstanceID = "certisign-hsm-token"
    private static let certObjectID = "cert-0"
    private static let keyObjectID = "key-0"

    enum RegistrationError: LocalizedError {
        case invalidBase64Data
        case invalidDERCertificate
        case driverNotFound(availableDrivers: [String], pluginkitStatus: String)
        case keychainError(OSStatus)

        var errorDescription: String? {
            switch self {
            case .invalidBase64Data:
                return "Falha ao decodificar dados base64 do certificado"
            case .invalidDERCertificate:
                return "Os dados nao representam um certificado DER valido"
            case .driverNotFound(let availableDrivers, let pluginkitStatus):
                let driversList = availableDrivers.isEmpty
                    ? "(nenhum driver visivel para o processo)"
                    : availableDrivers.joined(separator: ", ")
                return """
                Extension CryptoTokenKit nao encontrada.

                Drivers visiveis: \(driversList)
                Status do pluginkit: \(pluginkitStatus)

                Verifique se:
                1. A app esta assinada com o entitlement com.apple.security.smartcard
                2. A extensao CertTokenExtension.appex esta embutida em Contents/PlugIns
                3. Nao ha versao antiga instalada em /Applications conflitando
                """
            case .keychainError(let status):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "codigo \(status)"
                return "Erro no Keychain: \(message)"
            }
        }
    }

    /// Imprime um snapshot do estado runtime relevante pra CTK.
    /// Util pra debug quando driverConfigurations volta vazio.
    static func dumpDiagnostics() {
        NSLog("=== CTK DIAGNOSTICS BEGIN ===")
        NSLog("PID: %d EUID: %d", getpid(), geteuid())
        NSLog("Bundle.main.bundleURL: %@", Bundle.main.bundleURL.path)
        NSLog("Bundle.main.bundleIdentifier: %@", Bundle.main.bundleIdentifier ?? "(nil)")
        NSLog("Bundle.main.builtInPlugInsURL: %@",
              Bundle.main.builtInPlugInsURL?.path ?? "(nil)")

        if let pluginsURL = Bundle.main.builtInPlugInsURL {
            let appexURL = pluginsURL.appendingPathComponent("CertTokenExtension.appex")
            NSLog("appex existe: %@ at %@",
                  FileManager.default.fileExists(atPath: appexURL.path) ? "YES" : "NO",
                  appexURL.path)
        }

        let configs = TKTokenDriver.Configuration.driverConfigurations
        NSLog("driverConfigurations.count = %d", configs.count)
        for (key, value) in configs {
            NSLog("  driver: %@ classID: %@", key, value.classID)
        }

        let pkOut = runProcess("/usr/bin/pluginkit",
                               ["-m", "-A", "-i", extensionBundleID])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        NSLog("pluginkit -m -A -i %@ => '%@'", extensionBundleID, pkOut)

        let entitlementsOut = runProcess("/usr/bin/codesign",
                                         ["-d", "--entitlements", "-",
                                          Bundle.main.bundleURL.path])
        NSLog("codesign entitlements:\n%@", entitlementsOut)

        NSLog("=== CTK DIAGNOSTICS END ===")
    }

    static func registerIfPossible(base64: String) throws {
        let cleanBase64 = base64
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")

        guard let derData = Data(base64Encoded: cleanBase64) else {
            throw RegistrationError.invalidBase64Data
        }

        guard let certificate = SecCertificateCreateWithData(nil, derData as CFData) else {
            throw RegistrationError.invalidDERCertificate
        }

        let subjectSummary = SecCertificateCopySubjectSummary(certificate) as String? ?? "(desconhecido)"
        NSLog("Registrando certificado no token: %@", subjectSummary)

        ensureExtensionRegistered()

        try registerTokenConfiguration(certificate: certificate, displayLabel: subjectSummary)

        NSLog("Certificado registrado com sucesso via CryptoTokenKit")
    }

    /// Registra a extensao CryptoTokenKit no sistema via pluginkit,
    /// necessario quando o app e executado fora de /Applications (ex.: via Xcode).
     private static func ensureExtensionRegistered() {
        if TKTokenDriver.Configuration.driverConfigurations[extensionBundleID] != nil {
            NSLog("Extensao ja registrada no sistema")
            return
        }

        let appURL = Bundle.main.bundleURL
        NSLog("Bundle do host app: %@", appURL.path)

        // Forca o registro do app bundle no Launch Services para que
        // o macOS descubra as extensoes embutidas
        let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework" +
            "/Versions/A/Frameworks/LaunchServices.framework" +
            "/Versions/A/Support/lsregister"
        _ = runProcess(lsregisterPath, ["-f", appURL.path])

        guard let pluginsURL = Bundle.main.builtInPlugInsURL else {
            NSLog("BuiltInPlugIns URL nao encontrada")
            return
        }

        let appexURL = pluginsURL.appendingPathComponent("CertTokenExtension.appex")
        guard FileManager.default.fileExists(atPath: appexURL.path) else {
            NSLog("CertTokenExtension.appex nao encontrada em: %@", appexURL.path)
            return
        }

        NSLog("Registrando extensao via pluginkit: %@", appexURL.path)
        _ = runProcess("/usr/bin/pluginkit", ["-a", appexURL.path])
        _ = runProcess("/usr/bin/pluginkit", ["-e", "use", "-i", extensionBundleID])

        Thread.sleep(forTimeInterval: 3.0)
    }

    @discardableResult
    private static func runProcess(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            NSLog("%@ %@ -> exit code: %d output: %@",
                  (path as NSString).lastPathComponent,
                  arguments.joined(separator: " "),
                  process.terminationStatus,
                  output)
            return output
        } catch {
            NSLog("Falha ao executar %@: %@", path, error.localizedDescription)
            return "ERRO: \(error.localizedDescription)"
        }
    }

    /// Consulta o status atual do plugin via pluginkit. Retorna uma string
    /// curta para incluir em mensagens de erro.
    private static func pluginkitStatus() -> String {
        let output = runProcess("/usr/bin/pluginkit", ["-m", "-i", extensionBundleID])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if output.isEmpty {
            return "nao listado em pluginkit (-m -i \(extensionBundleID) sem saida)"
        }
        return output
    }

    private static func registerTokenConfiguration(certificate: SecCertificate, displayLabel: String) throws {
        var configs = TKTokenDriver.Configuration.driverConfigurations

        for attempt in 1...5 where configs[extensionBundleID] == nil {
            NSLog("Driver nao encontrado (tentativa %d/5), aguardando...", attempt)
            Thread.sleep(forTimeInterval: 3.0)
            configs = TKTokenDriver.Configuration.driverConfigurations
        }

        let driverKeys = Array(configs.keys).sorted()
        NSLog("Drivers disponiveis: %@",
              driverKeys.isEmpty ? "(nenhum)" : driverKeys.joined(separator: ", "))

        guard let driverConfig = configs[extensionBundleID] else {
            let status = pluginkitStatus()
            throw RegistrationError.driverNotFound(
                availableDrivers: driverKeys,
                pluginkitStatus: status
            )
        }

        let tokenConfig = driverConfig.addTokenConfiguration(for: tokenInstanceID)

        guard let certItem = TKTokenKeychainCertificate(certificate: certificate, objectID: certObjectID) else {
            throw RegistrationError.invalidDERCertificate
        }
        certItem.label = displayLabel

        guard let keyItem = TKTokenKeychainKey(certificate: certificate, objectID: keyObjectID) else {
            throw RegistrationError.invalidDERCertificate
        }
        keyItem.label = displayLabel + " (chave)"
        keyItem.canSign = true
        keyItem.canDecrypt = true
        keyItem.isSuitableForLogin = true

        tokenConfig.keychainItems = [certItem, keyItem]
    }
}
