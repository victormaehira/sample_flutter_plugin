import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;

/// Lê o arquivo `assets/config/remoteid.properties` empacotado pelo Flutter
/// e expõe as chaves de forma tipada.
///
/// Hoje a única fonte é o asset bundled. Quando habilitarmos override por
/// App Group container, `_mergeOverrideIfPresent` passa a procurar
/// `~/Library/Group Containers/<group>/remoteid.properties` e sobrescreve
/// as chaves correspondentes — sem mexer nos consumidores.
class RemoteConfig {
  RemoteConfig._(this._properties);

  /// Construtor utilitário para testes: monta uma instância a partir de um
  /// mapa em memória, sem ler nenhum asset. Útil para evitar dependência do
  /// `rootBundle` em testes unitários/widget.
  @visibleForTesting
  factory RemoteConfig.forTesting(Map<String, String> properties) =>
      RemoteConfig._(Map<String, String>.from(properties));

  static const String _assetPath = 'assets/config/remoteid.properties';
  static const String _remoteIdUrlKey = 'remoteid.url';

  /// Default que entra em vigor caso o asset esteja ausente ou a chave
  /// não esteja definida. Espelha o fallback do lado Swift
  /// (`RemoteConfig.fallbackRemoteIdHost`) para manter as duas camadas
  /// alinhadas.
  static const String _fallbackRemoteIdHost = 'remoteidcertisign.com.br';

  static RemoteConfig? _cached;

  final Map<String, String> _properties;

  /// `https://<host>` pronto para uso.
  String get remoteIdBaseURL {
    final host = _properties[_remoteIdUrlKey] ?? _fallbackRemoteIdHost;
    return 'https://$host';
  }

  /// Carrega o properties (com cache). Seguro chamar várias vezes — o
  /// arquivo é lido do bundle apenas na primeira invocação.
  static Future<RemoteConfig> load() async {
    final existing = _cached;
    if (existing != null) {
      return existing;
    }
    final defaults = await _loadFromBundle();
    final merged = await _mergeOverrideIfPresent(defaults);
    final config = RemoteConfig._(merged);
    _cached = config;
    return config;
  }

  static Future<Map<String, String>> _loadFromBundle() async {
    try {
      final contents = await rootBundle.loadString(_assetPath);
      return parseProperties(contents);
    } catch (_) {
      return <String, String>{};
    }
  }

  /// Hook para a evolução B/C: hoje devolve os defaults intactos. Quando
  /// habilitarmos App Group, aqui é onde lemos o arquivo do container e
  /// fazemos `{...defaults, ...override}`.
  static Future<Map<String, String>> _mergeOverrideIfPresent(
    Map<String, String> defaults,
  ) async {
    return defaults;
  }

  /// Parser minimalista de `.properties`:
  /// - linhas vazias e comentários (`#` ou `!`) são ignorados;
  /// - cada linha é dividida no PRIMEIRO `=`;
  /// - chave e valor têm whitespace removido nas pontas.
  static Map<String, String> parseProperties(String contents) {
    final result = <String, String>{};
    for (final rawLine in contents.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#') || line.startsWith('!')) continue;
      final separatorIndex = line.indexOf('=');
      if (separatorIndex <= 0) continue;
      final key = line.substring(0, separatorIndex).trim();
      final value = line.substring(separatorIndex + 1).trim();
      if (key.isEmpty) continue;
      result[key] = value;
    }
    return result;
  }
}
