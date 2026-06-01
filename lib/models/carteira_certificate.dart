import '../utils/x509_subject.dart';

/// DTO para um item da resposta de `/api/manager/desktopid/<id>/carteira`.
///
/// Espelha o shape herdado do legado C++ (`KeyReference::fromJson` em
/// `source/CertiNextDesktop/Model/KeyReference.cpp`): cada certificado tem
/// `keyName` (formato `<serial>;<issuerDN>`) e `base64` (DER do X.509). O
/// modelo conserva tambem `friendlyName` (nome visivel do titular, ja
/// devolvido pronto pelo backend moderno) e o JSON cru em [raw] para nao
/// perder campos nao mapeados.
class CarteiraCertificate {
  const CarteiraCertificate({
    required this.friendlyName,
    required this.keyName,
    required this.base64,
    required this.raw,
    this.subjectCommonName,
  });

  /// Nome visivel do titular do certificado (ex.: `VICTOR YUJI MAEHIRA`).
  /// Pode estar `null`/vazio se o backend nao mandar — usar [displayName] no
  /// lugar para evitar exibicao em branco.
  final String? friendlyName;

  /// `<serial>;<issuerDN>` ou apenas `<issuerDN>` em casos legados. Mantido
  /// integro porque sera reusado na geracao do `wallet.xml` (mesmo formato
  /// do `<KeyName>` em [assets/config/wallet.xml]).
  final String? keyName;

  /// Certificado X.509 em DER, codificado em base64. Mantido para gerar o
  /// `<Certificate>` no `wallet.xml` quando o usuario escolher um item.
  final String? base64;

  /// JSON cru do item — preservado para a Fase 3 (escolha + escrita de
  /// `wallet.xml`) consumir campos que ainda nao mapeamos.
  final Map<String, dynamic> raw;

  /// `Common Name` do `subject` parseado a partir do DER em [base64].
  /// Calculado uma unica vez em [fromJson] para nao reparsear a cada
  /// rebuild da UI. E o fallback principal para [displayName] quando o
  /// backend nao manda `friendlyName`.
  final String? subjectCommonName;

  /// Texto curto pra exibir como titulo do `ListTile`. Preferencia:
  /// 1. `friendlyName` enviado pelo backend (formato pronto: `NOME:CPF`);
  /// 2. `Common Name` extraido do DER do certificado (cobre o caso reportado
  ///    onde o backend nao manda `friendlyName` e a UI exibia "Certificado
  ///    sem nome");
  /// 3. fallback literal pra nao deixar a `ListTile` em branco.
  String get displayName {
    final fn = friendlyName?.trim();
    if (fn != null && fn.isNotEmpty) return fn;
    final cn = subjectCommonName?.trim();
    if (cn != null && cn.isNotEmpty) return cn;
    return 'Certificado sem nome';
  }

  /// DN completo do emissor extraido de [keyName] — parte depois do `;`.
  /// Devolve `null` se [keyName] for vazio ou nao tiver delimitador.
  String? get issuerDN {
    final kn = keyName;
    if (kn == null || kn.isEmpty) return null;
    final idx = kn.indexOf(';');
    if (idx < 0) return null;
    final issuer = kn.substring(idx + 1).trim();
    return issuer.isEmpty ? null : _normalizeWhitespace(issuer);
  }

  /// Apenas o `CN=...` extraido de [issuerDN] (ex.: `AC Certisign RFB G5`).
  /// Devolve o DN inteiro como fallback se nao houver atributo `CN`.
  String? get issuerCN {
    final dn = issuerDN;
    if (dn == null) return null;
    for (final part in dn.split(',')) {
      final trimmed = part.trim();
      if (trimmed.toUpperCase().startsWith('CN=')) {
        return trimmed.substring(3).trim();
      }
    }
    return dn;
  }

  factory CarteiraCertificate.fromJson(Map<String, dynamic> json) {
    final base64 = _stringOrNull(
        json, const ['base64', 'certificate', 'certificateBase64']);
    return CarteiraCertificate(
      friendlyName: _stringOrNull(json, const ['friendlyName', 'FriendlyName']),
      keyName: _stringOrNull(json, const ['keyName', 'KeyName']),
      base64: base64,
      raw: Map<String, dynamic>.from(json),
      subjectCommonName: extractSubjectCommonName(base64),
    );
  }

  /// Colapsa runs de whitespace (espacos, tabs, quebras de linha) em um unico
  /// espaco. O `<KeyName>` no `wallet.xml` historico vem com o issuer DN
  /// quebrado em duas linhas, e a versao parseada nao deve carregar a
  /// indentacao XML.
  static String _normalizeWhitespace(String input) =>
      input.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ');

  static String? _stringOrNull(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value is String && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }
}
