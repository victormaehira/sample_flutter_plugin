import 'package:flutter/services.dart';

class NativeBridge {
  static const MethodChannel _channel =
      MethodChannel('com.example.sample_flutter/bearer_key');

  static const String defaultKeyLabel = 'sample-bearer-key';
  static const String defaultApplicationTag =
      'br.com.certisign.signtoken.bearerKey';

  /// Gera par RSA no keychain nativo e devolve a chave pública em PEM.
  /// Falha se já existir uma chave com o mesmo `applicationTag`; quem
  /// precisar de get-or-create deve chamar [ensureBearerKey].
  static Future<String> generateBearerKey({
    String keyLabel = defaultKeyLabel,
    String applicationTag = defaultApplicationTag,
  }) async {
    final String? result = await _channel.invokeMethod<String>(
      'generateBearerKey',
      {
        'keyLabel': keyLabel,
        'applicationTag': applicationTag,
      },
    );
    return result ?? '';
  }

  /// Get-or-create da bearer key no keychain nativo. Se já existir uma
  /// chave privada RSA com o `applicationTag` informado, devolve a pública
  /// dela em PEM; caso contrário, cria uma nova com `keyLabel` e devolve
  /// a pública em PEM. Idempotente.
  static Future<String> ensureBearerKey({
    String keyLabel = defaultKeyLabel,
    String applicationTag = defaultApplicationTag,
  }) async {
    final String? result = await _channel.invokeMethod<String>(
      'ensureBearerKey',
      {
        'keyLabel': keyLabel,
        'applicationTag': applicationTag,
      },
    );
    return result ?? '';
  }

  /// Instala o certificado X.509 (DER em base64) no token virtual exposto
  /// pela CertTokenExtension via CryptoTokenKit. O `base64` deve vir do
  /// `/carteira` (campo `base64` de cada `CarteiraCertificate`). Sobrescreve
  /// o slot `cert-0`/`key-0` do `tokenInstanceID` fixo (so um cert por vez).
  static Future<String> installCertificate({required String base64}) async {
    final String? result = await _channel.invokeMethod<String>(
      'installCertificate',
      <String, dynamic>{'base64': base64},
    );
    return result ?? '';
  }

  /// Pede ao host Swift para assinar `body` com a RSA `signtoken-bearer-key`
  /// que vive no keychain compartilhado, usando o mesmo `conteudoAssinavel` +
  /// `RSA-PKCS1v15-SHA256` + base64 do backend RemoteID. Devolve a string
  /// pronta para ir no header `Authorization: Bearer <retorno>`.
  static Future<String> signRemoteIdBearer(Map<String, dynamic> body) async {
    final String? result = await _channel.invokeMethod<String>(
      'signRemoteIdBearer',
      <String, dynamic>{'body': body},
    );
    return result ?? '';
  }

  /// Resolve o caminho absoluto do `wallet.xml` no App Group container
  /// compartilhado com a CertTokenExtension. Quando a app está rodando
  /// com o entitlement `com.apple.security.application-groups` ativo,
  /// devolve algo como
  /// `~/Library/Group Containers/SY9CHW6UF7.br.com.certisign.signtoken.shared/wallet.xml`.
  ///
  /// Devolve `null` quando o host não consegue resolver o container
  /// (entitlement ausente, build não-macOS, MethodChannel indisponível
  /// em testes). Nesses casos o chamador deve cair em algum fallback —
  /// o `WalletWriter` vai pra `Application Support`.
  static Future<String?> walletXmlPath() async {
    try {
      return await _channel.invokeMethod<String>('walletXmlPath');
    } on MissingPluginException {
      return null;
    }
  }
}
