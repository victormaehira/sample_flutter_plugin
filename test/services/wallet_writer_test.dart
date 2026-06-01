import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sample_flutter/models/carteira_certificate.dart';
import 'package:sample_flutter/models/login_result.dart';
import 'package:sample_flutter/services/wallet_writer.dart';

/// Seed mínimo que reproduz a árvore que `WalletWriter` espera para
/// poder anexar dentro de `</RemoteIDInstallations>`. Mantém a indentação
/// de 4 espaços nos colchetes externos como no asset real.
const String _seedXml = '''
<?xml version="1.0"?>
<DesktopID>
    <PrivateKeyReference>signtoken-bearer-key</PrivateKeyReference>
    <RemoteIDInstallations>
    </RemoteIDInstallations>
</DesktopID>
''';

/// Base64 do certificado ICP-Brasil real observado na resposta do
/// `/api/manager/desktopid/<id>/carteira` (subject CN
/// `VICTOR YUJI MAEHIRA:27709797873`). Usado para validar que o
/// `WalletWriter` cai no Common Name do DER quando o backend não envia
/// `friendlyName`. Mesma string do bloco `<Certificate>` no asset
/// [assets/config/wallet.xml].
const String _icpBrasilCertBase64 =
    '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';

void main() {
  late Directory tempDir;
  late File walletFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wallet_writer_test_');
    walletFile = File('${tempDir.path}/wallet.xml');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  WalletWriter makeWriter({
    DateTime? frozenNow,
    KeyIdGenerator? keyIdGenerator,
  }) =>
      WalletWriter(
        targetUrl: 'remoteidcertisign.com.br',
        desktopCode: '28db78d7-252d-48f0-a613-01d7c89289c9',
        fileResolver: () async => walletFile,
        seedLoader: () async => _seedXml,
        clock: frozenNow == null ? null : () => frozenNow,
        keyIdGenerator: keyIdGenerator,
      );

  const profile = RemoteIdProfile(
    userId: 291739,
    userName: 'VICTOR YUJI MAEHIRA',
    organizationId: 0,
    organizationName: 'Certisign - Varejo',
  );

  test('seeds o arquivo a partir do asset quando ele não existe', () async {
    expect(await walletFile.exists(), isFalse);

    await makeWriter().appendRemoteIdInstallation(profile);

    expect(await walletFile.exists(), isTrue);
    final contents = await walletFile.readAsString();
    // Conteúdo de seed preservado.
    expect(contents, contains('<PrivateKeyReference>signtoken-bearer-key'));
    // Bloco novo apareceu antes do fechamento.
    expect(contents, contains('<UserID>291739</UserID>'));
    expect(contents, contains('<UserName>VICTOR YUJI MAEHIRA</UserName>'));
    expect(contents, contains('<OrganizationID>0</OrganizationID>'));
    expect(
      contents,
      contains('<OrganizationName>Certisign - Varejo</OrganizationName>'),
    );
    expect(
      contents,
      contains('<DesktopCode>28db78d7-252d-48f0-a613-01d7c89289c9</DesktopCode>'),
    );
    expect(contents, contains('<AuthorizationMode>local</AuthorizationMode>'));
    expect(
      contents,
      contains(
        '<RemoteIDInstallation TargetUrl="remoteidcertisign.com.br">',
      ),
    );
    // Wallet vazia mas presente — ponto de extensão para a próxima fase.
    // Aceita o atributo LastModified (HTTP-date) injetado pelo writer.
    expect(contents, contains('<Wallet LastModified="'));
    expect(contents, contains('<KeyReferences/>'));
  });

  test('cada chamada anexa um <RemoteIDInstallation> novo sem dedup',
      () async {
    final writer = makeWriter();
    await writer.appendRemoteIdInstallation(profile);
    await writer.appendRemoteIdInstallation(
      const RemoteIdProfile(
        userId: 42,
        userName: 'Outro Usuário',
        organizationId: 7,
        organizationName: 'Org B',
      ),
    );

    final contents = await walletFile.readAsString();
    final openTags =
        RegExp(r'<RemoteIDInstallation\s').allMatches(contents).length;
    expect(openTags, 2);
    expect(contents, contains('<UserID>291739</UserID>'));
    expect(contents, contains('<UserID>42</UserID>'));
    // Garantir que o append manteve a tag de fechamento da coleção.
    expect(contents, contains('</RemoteIDInstallations>'));
  });

  test('inclui Wallet LastModified em formato HTTP-date (UTC)', () async {
    final fixedNow = DateTime.utc(2026, 4, 16, 17, 21, 19);
    await makeWriter(frozenNow: fixedNow).appendRemoteIdInstallation(profile);

    final contents = await walletFile.readAsString();
    expect(
      contents,
      contains('<Wallet LastModified="Thu, 16 Apr 2026 17:21:19 GMT">'),
    );
  });

  test('escapa caracteres XML especiais em nomes', () async {
    await makeWriter().appendRemoteIdInstallation(
      const RemoteIdProfile(
        userId: 1,
        userName: 'A & B <c>',
        organizationId: 2,
        organizationName: 'Org "X"',
      ),
    );

    final contents = await walletFile.readAsString();
    expect(contents, contains('<UserName>A &amp; B &lt;c&gt;</UserName>'));
    expect(contents, contains('<OrganizationName>Org "X"</OrganizationName>'));
    expect(contents, isNot(contains('<UserName>A & B <c></UserName>')));
  });

  test('joga StateError quando o XML não tem </RemoteIDInstallations>',
      () async {
    final writer = WalletWriter(
      targetUrl: 'host',
      desktopCode: 'code',
      fileResolver: () async => walletFile,
      seedLoader: () async => '<DesktopID></DesktopID>',
    );

    expect(
      () => writer.appendRemoteIdInstallation(profile),
      throwsA(isA<StateError>()),
    );
  });

  test('tryFromLoginResult devolve null quando algum campo está ausente',
      () {
    final incomplete = LoginResult(
      token: 't',
      raw: const {},
      userId: 1,
      // userName ausente
      organizationId: 2,
      organizationName: 'X',
    );
    expect(RemoteIdProfile.tryFromLoginResult(incomplete), isNull);
  });

  test('tryFromLoginResult monta o profile quando todos os campos vieram',
      () {
    final complete = LoginResult(
      token: 't',
      raw: const {},
      userId: 1,
      userName: 'Alice',
      organizationId: 2,
      organizationName: 'X',
    );
    final profile = RemoteIdProfile.tryFromLoginResult(complete);
    expect(profile, isNotNull);
    expect(profile!.userId, 1);
    expect(profile.userName, 'Alice');
    expect(profile.organizationId, 2);
    expect(profile.organizationName, 'X');
    // Default mantém compat com chamadores que ainda não passam certs.
    expect(profile.certificates, isEmpty);
  });

  test('tryFromLoginResult propaga certificates para o profile', () {
    final complete = LoginResult(
      token: 't',
      raw: const {},
      userId: 1,
      userName: 'Alice',
      organizationId: 2,
      organizationName: 'X',
    );
    final cert = CarteiraCertificate.fromJson(const {
      'keyName': 'serial;CN=AC',
      'friendlyName': 'Alice',
      'base64': 'AAAA',
    });
    final profile = RemoteIdProfile.tryFromLoginResult(
      complete,
      certificates: [cert],
    );
    expect(profile, isNotNull);
    expect(profile!.certificates, hasLength(1));
    expect(profile.certificates.first.keyName, 'serial;CN=AC');
  });

  group('<KeyReferences>', () {
    /// Gera 20 bytes determinísticos para que os asserts possam comparar
    /// o `<KeyID>` literal sem falsear o teste com `RegExp` apenas. A
    /// sequência avança a cada chamada para diferenciar os blocos quando
    /// o teste roda com múltiplos certificados.
    KeyIdGenerator deterministicKeyId() {
      var counter = 0;
      return () {
        final base = counter++;
        return List<int>.generate(20, (i) => (base * 20 + i) & 0xff);
      };
    }

    CarteiraCertificate buildCert({
      required String keyName,
      required String friendlyName,
      required String base64,
    }) =>
        CarteiraCertificate.fromJson({
          'keyName': keyName,
          'friendlyName': friendlyName,
          'base64': base64,
        });

    test('lista vazia mantém <KeyReferences/> self-closing', () async {
      await makeWriter().appendRemoteIdInstallation(profile);
      final contents = await walletFile.readAsString();
      expect(contents, contains('<KeyReferences/>'));
      expect(contents, isNot(contains('</KeyReferences>')));
    });

    test('gera um <KeyReference> por certificado retornado pelo /carteira',
        () async {
      final certs = [
        buildCert(
          keyName: 'serial-1;CN=AC One',
          friendlyName: 'Alice',
          base64: 'AAAA',
        ),
        buildCert(
          keyName: 'serial-2;CN=AC Two',
          friendlyName: 'Bob',
          base64: 'BBBB',
        ),
      ];

      await makeWriter(keyIdGenerator: deterministicKeyId())
          .appendRemoteIdInstallation(
        RemoteIdProfile(
          userId: profile.userId,
          userName: profile.userName,
          organizationId: profile.organizationId,
          organizationName: profile.organizationName,
          certificates: certs,
        ),
      );

      final contents = await walletFile.readAsString();
      expect(contents, contains('<KeyReferences>'));
      expect(contents, contains('</KeyReferences>'));
      expect(contents, isNot(contains('<KeyReferences/>')));

      // Um <KeyReference> por item.
      expect(
        RegExp(r'<KeyReference>').allMatches(contents).length,
        2,
      );

      // Campos de cada item batem.
      expect(contents, contains('<KeyName>serial-1;CN=AC One</KeyName>'));
      expect(contents, contains('<FriendlyName>Alice</FriendlyName>'));
      expect(contents, contains('<Certificate>AAAA</Certificate>'));
      expect(contents, contains('<KeyName>serial-2;CN=AC Two</KeyName>'));
      expect(contents, contains('<FriendlyName>Bob</FriendlyName>'));
      expect(contents, contains('<Certificate>BBBB</Certificate>'));

      // `<KeyID>` é hex de 40 chars lowercase. Com o gerador determinístico,
      // o primeiro bloco carrega a sequência 00..13, o segundo 14..27.
      final keyIds =
          RegExp(r'<KeyID>([0-9a-f]{40})</KeyID>').allMatches(contents).toList();
      expect(keyIds, hasLength(2));
      expect(
        keyIds[0].group(1),
        '000102030405060708090a0b0c0d0e0f10111213',
      );
      expect(
        keyIds[1].group(1),
        '1415161718191a1b1c1d1e1f2021222324252627',
      );
    });

    test('escapa caracteres XML especiais nos campos do <KeyReference>',
        () async {
      final cert = buildCert(
        keyName: 'serial;CN=A & B',
        friendlyName: 'Alice <test>',
        base64: 'AA==',
      );
      await makeWriter(keyIdGenerator: deterministicKeyId())
          .appendRemoteIdInstallation(
        RemoteIdProfile(
          userId: profile.userId,
          userName: profile.userName,
          organizationId: profile.organizationId,
          organizationName: profile.organizationName,
          certificates: [cert],
        ),
      );
      final contents = await walletFile.readAsString();
      expect(contents, contains('<KeyName>serial;CN=A &amp; B</KeyName>'));
      expect(
        contents,
        contains('<FriendlyName>Alice &lt;test&gt;</FriendlyName>'),
      );
    });

    test('pula apenas certificados com keyName ou base64 ausentes', () async {
      final valid = buildCert(
        keyName: 'serial-ok;CN=AC',
        friendlyName: 'Alice',
        base64: 'AAAA',
      );
      // base64 ausente → cai fora do render.
      final missingBase64 = CarteiraCertificate.fromJson(const {
        'keyName': 'serial-bad;CN=AC',
        'friendlyName': 'Bob',
      });
      // keyName ausente → também cai fora do render.
      final missingKeyName = CarteiraCertificate.fromJson(const {
        'friendlyName': 'Carol',
        'base64': 'CCCC',
      });
      await makeWriter(keyIdGenerator: deterministicKeyId())
          .appendRemoteIdInstallation(
        RemoteIdProfile(
          userId: profile.userId,
          userName: profile.userName,
          organizationId: profile.organizationId,
          organizationName: profile.organizationName,
          certificates: [valid, missingBase64, missingKeyName],
        ),
      );
      final contents = await walletFile.readAsString();
      expect(
        RegExp(r'<KeyReference>').allMatches(contents).length,
        1,
      );
      expect(contents, contains('<KeyName>serial-ok;CN=AC</KeyName>'));
      expect(contents, isNot(contains('serial-bad')));
      expect(contents, isNot(contains('CCCC')));
    });

    test('renderiza KeyReference quando friendlyName está ausente '
        '(carteira moderna)', () async {
      // Reproduz exatamente o shape observado em runtime:
      // {"certificados": [{"keyName": "...", "base64": "..."}]} — sem
      // `friendlyName`. O writer precisa cair no Common Name parseado do
      // DER em vez de filtrar o item.
      final cert = CarteiraCertificate.fromJson(const {
        'keyName':
            '5fc79cc5ece66260482c639ce17fb067;CN=AC Certisign RFB G5,'
                'OU=Secretaria da Receita Federal do Brasil - RFB,'
                'O=ICP-Brasil,C=BR',
        'base64': _icpBrasilCertBase64,
      });
      expect(cert.friendlyName, isNull);
      expect(cert.subjectCommonName, isNotNull);

      await makeWriter(keyIdGenerator: deterministicKeyId())
          .appendRemoteIdInstallation(
        RemoteIdProfile(
          userId: profile.userId,
          userName: profile.userName,
          organizationId: profile.organizationId,
          organizationName: profile.organizationName,
          certificates: [cert],
        ),
      );
      final contents = await walletFile.readAsString();
      // Bloco saiu de fato (sem <KeyReferences/> vazio).
      expect(contents, contains('<KeyReferences>'));
      expect(contents, isNot(contains('<KeyReferences/>')));
      // FriendlyName caiu no subject CN (formato ICP-Brasil NOME:CPF).
      expect(
        contents,
        contains(
          '<FriendlyName>VICTOR YUJI MAEHIRA:27709797873</FriendlyName>',
        ),
      );
    });
  });
}
