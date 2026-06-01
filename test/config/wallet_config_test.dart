import 'package:flutter_test/flutter_test.dart';
import 'package:sample_flutter/config/wallet_config.dart';

/// XML mínimo que reproduz a árvore parseada por `WalletConfig.parseFields`
/// (só os campos que a camada Dart consome hoje). Usado para validar que o
/// parser regex do bundle aceita o mesmo shape do override gravado pelo
/// `WalletWriter` no App Group container.
const String _bundleXml = '''
<?xml version="1.0"?>
<DesktopID>
    <PrivateKeyReference>signtoken-bearer-key</PrivateKeyReference>
    <RemoteIDInstallations>
        <RemoteIDInstallation TargetUrl="example.invalid">
            <DesktopCode>bundle-desktop</DesktopCode>
        </RemoteIDInstallation>
    </RemoteIDInstallations>
</DesktopID>
''';

const String _overrideXml = '''
<?xml version="1.0"?>
<DesktopID>
    <PrivateKeyReference>signtoken-bearer-key</PrivateKeyReference>
    <RemoteIDInstallations>
        <RemoteIDInstallation TargetUrl="example.invalid">
            <DesktopCode>override-desktop</DesktopCode>
        </RemoteIDInstallation>
    </RemoteIDInstallations>
</DesktopID>
''';

void main() {
  group('WalletConfig.parseFields', () {
    test('extrai DesktopCode + PrivateKeyReference do shape canônico', () {
      final fields = WalletConfig.parseFields(_bundleXml);
      expect(fields['desktopCode'], 'bundle-desktop');
      expect(fields['privateKeyReference'], 'signtoken-bearer-key');
    });

    test('parseia override com mesmo shape — base do merge bundle+override',
        () {
      // O override gravado pelo `WalletWriter` no App Group container tem o
      // mesmo shape do bundle, então o mesmo parser deve servir pros dois
      // lados. Sem essa garantia, `_loadFromOverride` em wallet_config.dart
      // viraria silenciosamente um no-op.
      final fields = WalletConfig.parseFields(_overrideXml);
      expect(fields['desktopCode'], 'override-desktop');
      expect(fields['privateKeyReference'], 'signtoken-bearer-key');
    });

    test('spread `{...bundle, ...override}` faz override vencer', () {
      // Espelha a lógica de `WalletConfig.load()`. Documentado como teste
      // pra travar a expectativa: campos presentes no override sobrescrevem
      // os do bundle, e o que só o bundle tem permanece.
      final bundle = WalletConfig.parseFields(_bundleXml);
      final override = <String, String>{
        'desktopCode': 'override-desktop',
      };
      final merged = <String, String>{...bundle, ...override};
      expect(merged['desktopCode'], 'override-desktop');
      expect(merged['privateKeyReference'], 'signtoken-bearer-key');
    });
  });

  test('forTesting devolve os campos puros sem ler bundle ou override', () {
    final config = WalletConfig.forTesting(<String, String>{
      'desktopCode': 'literal-uuid',
    });
    expect(config.desktopCode, 'literal-uuid');
    // Sem privateKeyReference no map → cai no fallback hard-coded
    // (espelho do `WalletConfig.swift` da extension).
    expect(config.privateKeyReference, 'signtoken-bearer-key');
  });
}
