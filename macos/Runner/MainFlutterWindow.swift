import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "com.example.sample_flutter/bearer_key",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )

    channel.setMethodCallHandler { (call, result) in
      switch call.method {
      case "generateBearerKey":
        self.handleGenerateBearerKey(call: call, result: result)
      case "ensureBearerKey":
        self.handleEnsureBearerKey(call: call, result: result)
      case "installCertificate":
        self.handleInstallCertificate(call: call, result: result)
      case "signRemoteIdBearer":
        self.handleSignRemoteIdBearer(call: call, result: result)
      case "walletXmlPath":
        self.handleWalletXmlPath(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  private func handleSignRemoteIdBearer(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    guard let body = args?["body"] as? [String: Any] else {
      result(FlutterError(
        code: "SIGN_BEARER_INVALID_ARGUMENTS",
        message: "Argumento 'body' ausente ou nao e um dicionario JSON",
        details: nil
      ))
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let signature = try BearerKeySigner.signBody(body)
        DispatchQueue.main.async {
          result(signature)
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(
            code: "SIGN_BEARER_FAILED",
            message: error.localizedDescription,
            details: nil
          ))
        }
      }
    }
  }

  private func handleInstallCertificate(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    guard let base64 = args?["base64"] as? String, !base64.isEmpty else {
      result(FlutterError(
        code: "INSTALL_CERTIFICATE_INVALID_ARGUMENTS",
        message: "Argumento 'base64' ausente ou vazio",
        details: nil
      ))
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try TokenRegistration.registerIfPossible(base64: base64)
        DispatchQueue.main.async {
          result("Certificado instalado com sucesso")
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(
            code: "INSTALL_CERTIFICATE_FAILED",
            message: error.localizedDescription,
            details: nil
          ))
        }
      }
    }
  }

  private func handleGenerateBearerKey(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let keyLabel = args?["keyLabel"] as? String ?? "sample-bearer-key"
    let applicationTag = args?["applicationTag"] as? String ?? BearerKeyGenerator.defaultApplicationTag

    do {
      let pem = try BearerKeyGenerator.generate(
        keyLabel: keyLabel,
        applicationTag: applicationTag
      )
      result(pem)
    } catch {
      result(FlutterError(
        code: "GENERATE_BEARER_KEY_FAILED",
        message: error.localizedDescription,
        details: nil
      ))
    }
  }

  private func handleEnsureBearerKey(call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let keyLabel = args?["keyLabel"] as? String ?? "sample-bearer-key"
    let applicationTag = args?["applicationTag"] as? String ?? BearerKeyGenerator.defaultApplicationTag

    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let pem = try BearerKeyGenerator.ensure(
          keyLabel: keyLabel,
          applicationTag: applicationTag
        )
        DispatchQueue.main.async {
          result(pem)
        }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(
            code: "ENSURE_BEARER_KEY_FAILED",
            message: error.localizedDescription,
            details: nil
          ))
        }
      }
    }
  }

  /// Resolve o caminho do `wallet.xml` no App Group container compartilhado
  /// com a CertTokenExtension. Devolve `nil` (via `result(nil)`) quando o
  /// entitlement de App Group não está presente — nesse caso o lado Dart
  /// cai num fallback de `Application Support`.
  private func handleWalletXmlPath(result: @escaping FlutterResult) {
    if let url = SharedContainer.walletURL {
      result(url.path)
    } else {
      result(nil)
    }
  }
}
