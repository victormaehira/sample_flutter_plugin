import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

import '../native_bridge.dart';

/// Le o `wallet.xml` empacotado pelo Flutter (`assets/config/wallet.xml`)
/// e, quando existe, faz override pelo `wallet.xml` no App Group container
/// (escrito pelo [`WalletWriter`](../services/wallet_writer.dart) e lido
/// também pela CertTokenExtension). Expõe os campos planos que a camada
/// Dart precisa hoje (`DesktopCode`, `PrivateKeyReference`).
///
/// Espelho mínimo de
/// `macos/CertTokenExtension/WalletConfig.swift` — mesma fonte (`wallet.xml`),
/// mesma chave conceitual, mas usando um parser regex porque so precisamos de
/// um campo. Quando precisarmos de varios, troca-se por `package:xml`.
class WalletConfig {
  WalletConfig._(this._fields);

  /// Construtor utilitario para testes: monta uma instancia a partir de um
  /// mapa em memoria, sem ler nenhum asset. Util para evitar dependencia do
  /// `rootBundle` em testes unitarios/widget.
  @visibleForTesting
  factory WalletConfig.forTesting(Map<String, String> fields) =>
      WalletConfig._(Map<String, String>.from(fields));

  static const String _assetPath = 'assets/config/wallet.xml';
  static const String _desktopCodeKey = 'desktopCode';
  static const String _privateKeyReferenceKey = 'privateKeyReference';

  /// Default que entra em vigor caso o asset esteja ausente ou o campo nao
  /// esteja preenchido. Espelha o fallback do lado Swift
  /// (`WalletConfig.fallbackDesktopCode`) para manter as duas camadas
  /// alinhadas.
  static const String _fallbackDesktopCode = '28db78d7-252d-48f0-a613-01d7c89289c9';

  /// Espelha `WalletConfig.fallbackPrivateKeyReference` da extension
  /// (`macos/CertTokenExtension/WalletConfig.swift`).
  static const String _fallbackPrivateKeyReference = 'signtoken-bearer-key';

  static WalletConfig? _cached;

  final Map<String, String> _fields;

  /// Valor de `<DesktopCode>` em `wallet.xml`. Se o asset estiver ausente ou a
  /// tag estiver vazia, devolve um fallback hard-coded para evitar quebrar
  /// silenciosamente em desenvolvimento.
  String get desktopCode =>
      _fields[_desktopCodeKey]?.trim().isNotEmpty == true
          ? _fields[_desktopCodeKey]!.trim()
          : _fallbackDesktopCode;

  /// Valor de `<PrivateKeyReference>` em `wallet.xml`. Usado como
  /// `kSecAttrLabel` na criacao da bearer key no keychain. O lookup real
  /// no keychain continua sendo feito pelo `applicationTag` hardcoded
  /// (ver `BearerKeyGenerator.defaultApplicationTag`).
  String get privateKeyReference =>
      _fields[_privateKeyReferenceKey]?.trim().isNotEmpty == true
          ? _fields[_privateKeyReferenceKey]!.trim()
          : _fallbackPrivateKeyReference;

  /// Carrega o XML (com cache). Seguro chamar varias vezes — o arquivo e lido
  /// do bundle apenas na primeira invocacao. Quando o `wallet.xml` no App
  /// Group container existe, os campos dele sobrescrevem os do bundle —
  /// é assim que `<DesktopCode>` real vindo do `/create` passa a valer
  /// pra Fase 3 sem rebuild.
  static Future<WalletConfig> load() async {
    final existing = _cached;
    if (existing != null) {
      return existing;
    }
    final bundleFields = await _loadFromBundle();
    final overrideFields = await _loadFromOverride();
    final merged = <String, String>{
      ...bundleFields,
      ...overrideFields,
    };
    final config = WalletConfig._(merged);
    _cached = config;
    return config;
  }

  static Future<Map<String, String>> _loadFromBundle() async {
    try {
      final contents = await rootBundle.loadString(_assetPath);
      return parseFields(contents);
    } catch (_) {
      return <String, String>{};
    }
  }

  /// Lê o `wallet.xml` do App Group container (mesmo caminho que o
  /// [`WalletWriter`](../services/wallet_writer.dart) grava). Devolve mapa
  /// vazio quando o entitlement está ausente, o arquivo ainda não foi
  /// criado (primeiro run pré-`Configurar conta`) ou a leitura falha —
  /// nesses casos só o bundle vale.
  static Future<Map<String, String>> _loadFromOverride() async {
    try {
      final path = await NativeBridge.walletXmlPath();
      if (path == null || path.isEmpty) {
        return const <String, String>{};
      }
      final file = File(path);
      if (!await file.exists()) {
        return const <String, String>{};
      }
      final contents = await file.readAsString();
      final fields = parseFields(contents);
      if (fields.isNotEmpty) {
        debugPrint('WalletConfig: override aplicado de $path '
            '(${fields.keys.toList()})');
      }
      return fields;
    } catch (e) {
      debugPrint('WalletConfig: falha ao ler override do App Group: $e');
      return const <String, String>{};
    }
  }

  /// Parser minimalista: extrai os campos planos que a camada Dart consome
  /// hoje (`DesktopCode`, `PrivateKeyReference`). Trocar por `package:xml`
  /// quando precisarmos de campos aninhados (ex.: `<KeyReference>`).
  static Map<String, String> parseFields(String contents) {
    final result = <String, String>{};
    final desktopCodeMatch =
        RegExp(r'<DesktopCode>([^<]+)</DesktopCode>').firstMatch(contents);
    if (desktopCodeMatch != null) {
      final value = desktopCodeMatch.group(1)?.trim();
      if (value != null && value.isNotEmpty) {
        result[_desktopCodeKey] = value;
      }
    }
    final privateKeyReferenceMatch = RegExp(
      r'<PrivateKeyReference>([^<]+)</PrivateKeyReference>',
    ).firstMatch(contents);
    if (privateKeyReferenceMatch != null) {
      final value = privateKeyReferenceMatch.group(1)?.trim();
      if (value != null && value.isNotEmpty) {
        result[_privateKeyReferenceKey] = value;
      }
    }
    return result;
  }
}
