import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../models/carteira_certificate.dart';
import '../models/login_result.dart';
import '../native_bridge.dart';

/// Dados de uma `<RemoteIDInstallation>` que sabemos preencher hoje.
///
/// Os quatro primeiros campos vêm do response do `usrsenha`; [certificates]
/// é a lista devolvida pelo `/carteira` que será materializada em
/// `<KeyReference>` dentro do `<Wallet>`. Quando o `/create` entrar, este
/// DTO ainda pode ganhar `<DesktopCode>` real e metadata da instalação.
class RemoteIdProfile {
  const RemoteIdProfile({
    required this.userId,
    required this.userName,
    required this.organizationId,
    required this.organizationName,
    this.certificates = const [],
  });

  final int userId;
  final String userName;
  final int organizationId;
  final String organizationName;

  /// Lista de certificados retornados por
  /// `POST /api/manager/desktopid/<id>/carteira`. Cada item vira um
  /// `<KeyReference>` dentro de `<Wallet><KeyReferences>`. Quando vazia,
  /// o writer escreve `<KeyReferences/>` self-closing (igual ao seed).
  final List<CarteiraCertificate> certificates;

  /// Conveniência: extrai os campos de um [LoginResult] se todos os
  /// quatro estiverem presentes. Devolve `null` quando algo falta, para
  /// o chamador decidir se pula a escrita. [certificates] é opcional —
  /// passa-se a lista do `/carteira` quando disponível, ou `const []`
  /// quando a chamada falhou e queremos gravar o bloco mesmo assim.
  static RemoteIdProfile? tryFromLoginResult(
    LoginResult result, {
    List<CarteiraCertificate> certificates = const [],
  }) {
    final userId = result.userId;
    final userName = result.userName;
    final organizationId = result.organizationId;
    final organizationName = result.organizationName;
    if (userId == null ||
        userName == null ||
        organizationId == null ||
        organizationName == null) {
      return null;
    }
    return RemoteIdProfile(
      userId: userId,
      userName: userName,
      organizationId: organizationId,
      organizationName: organizationName,
      certificates: certificates,
    );
  }
}

/// Assina os hooks externos (filesystem + bundle + relógio) do
/// [WalletWriter] para que possamos rodar testes sem inicializar
/// `path_provider`, `rootBundle` ou `DateTime.now()` real.
typedef WalletFileResolver = Future<File> Function();
typedef WalletSeedLoader = Future<String> Function();
typedef WalletClock = DateTime Function();

/// Gera 20 bytes para o `<KeyID>` de cada `<KeyReference>`. O default usa
/// [Random.secure]; testes podem injetar uma sequência determinística.
typedef KeyIdGenerator = List<int> Function();

/// Materializa o `wallet.xml` em runtime.
///
/// O asset `assets/config/wallet.xml` é read-only (vai dentro do bundle
/// do `.app`). Para qualquer alteração persistente — adicionar um
/// `<RemoteIDInstallation>` novo logo após o login, por exemplo — a
/// gente clona o asset para um caminho gravável (Application Support no
/// macOS) na primeira chamada e edita essa cópia daí em diante.
///
/// Esta etapa cobre apenas o append puro: cada chamada de
/// [appendRemoteIdInstallation] adiciona um bloco novo dentro de
/// `<RemoteIDInstallations>`, sem dedupar. Edição/deduplicação fica
/// para quando todas as chamadas da fase de onboarding estiverem no
/// lugar.
///
/// Não usa `package:xml` de propósito — segue o estilo regex/string do
/// [`WalletConfig`](../config/wallet_config.dart) para manter a barra
/// de dependências baixa. Quando precisarmos manipular subárvores
/// complexas (`<KeyReferences>` real), trocamos por um parser de árvore.
class WalletWriter {
  WalletWriter({
    required this.targetUrl,
    required this.desktopCode,
    WalletFileResolver? fileResolver,
    WalletSeedLoader? seedLoader,
    WalletClock? clock,
    KeyIdGenerator? keyIdGenerator,
  })  : _fileResolver = fileResolver ?? _defaultFileResolver,
        _seedLoader = seedLoader ?? _defaultSeedLoader,
        _clock = clock ?? DateTime.now,
        _keyIdGenerator = keyIdGenerator ?? _defaultKeyIdGenerator;

  /// `TargetUrl` do `<RemoteIDInstallation>` recém-criado. Vem do
  /// [RemoteConfig] (host do backend) na hora de instanciar.
  final String targetUrl;

  /// `<DesktopCode>` do bloco recém-criado. Por enquanto reaproveita o
  /// valor lido do `WalletConfig` atual.
  final String desktopCode;

  final WalletFileResolver _fileResolver;
  final WalletSeedLoader _seedLoader;
  final WalletClock _clock;
  final KeyIdGenerator _keyIdGenerator;

  static const String _bundleAssetPath = 'assets/config/wallet.xml';
  static const String _runtimeFileName = 'wallet.xml';
  static const String _remoteIdInstallationsCloseTag =
      '</RemoteIDInstallations>';

  /// Anexa uma `<RemoteIDInstallation>` ao `wallet.xml` gravável.
  ///
  /// Comportamento:
  ///   1. Resolve o arquivo gravável (`Application Support/wallet.xml`).
  ///   2. Se ele ainda não existe, copia o conteúdo do asset bundled.
  ///   3. Injeta o bloco novo imediatamente antes de
  ///      `</RemoteIDInstallations>` e regrava o arquivo.
  ///
  /// Falha com [StateError] se o XML carregado não contém a tag de
  /// fechamento esperada — caso patológico que indica corrupção do
  /// arquivo gravável; o consumidor decide se apaga e tenta de novo.
  Future<File> appendRemoteIdInstallation(RemoteIdProfile profile) async {
    final file = await _fileResolver();
    final current = await _readOrSeed(file);

    if (!current.contains(_remoteIdInstallationsCloseTag)) {
      throw StateError(
        'wallet.xml gravável (${file.path}) não contém '
        '$_remoteIdInstallationsCloseTag — não dá para anexar bloco novo.',
      );
    }

    final block = _renderInstallation(profile);
    final updated = current.replaceFirst(
      _remoteIdInstallationsCloseTag,
      '$block\n    $_remoteIdInstallationsCloseTag',
    );

    await file.writeAsString(updated, flush: true);
    debugPrint('WalletWriter: wallet.xml atualizado em ${file.path}');
    return file;
  }

  Future<String> _readOrSeed(File file) async {
    if (await file.exists()) {
      return file.readAsString();
    }
    final seed = await _seedLoader();
    await file.parent.create(recursive: true);
    await file.writeAsString(seed, flush: true);
    debugPrint('WalletWriter: seed copiado para ${file.path}');
    return seed;
  }

  /// Constrói um bloco com a mesma indentação das linhas 11-30 do asset
  /// original (`<RemoteIDInstallation>` com 8 espaços, filhos com 12).
  String _renderInstallation(RemoteIdProfile profile) {
    final lastModified = HttpDate.format(_clock().toUtc());
    final buffer = StringBuffer();
    buffer.writeln(
        '        <RemoteIDInstallation TargetUrl="${_escapeAttribute(targetUrl)}">');
    buffer.writeln('            <UserID>${profile.userId}</UserID>');
    buffer.writeln(
        '            <UserName>${_escapeText(profile.userName)}</UserName>');
    buffer.writeln(
        '            <OrganizationID>${profile.organizationId}</OrganizationID>');
    buffer.writeln(
        '            <OrganizationName>${_escapeText(profile.organizationName)}</OrganizationName>');
    buffer.writeln(
        '            <DesktopCode>${_escapeText(desktopCode)}</DesktopCode>');
    buffer.writeln('            <AuthorizationMode>local</AuthorizationMode>');
    buffer.writeln(
        '            <Wallet LastModified="${_escapeAttribute(lastModified)}">');
    _appendKeyReferences(buffer, profile.certificates);
    buffer.writeln('            </Wallet>');
    buffer.write('        </RemoteIDInstallation>');
    return buffer.toString();
  }

  /// Renderiza `<KeyReferences>` dentro do `<Wallet>`. Mantém compat com
  /// o seed do asset: lista vazia vira `<KeyReferences/>` self-closing
  /// (linha 28 do [assets/config/wallet.xml]). Quando há certificados,
  /// expande para `<KeyReferences>` com um `<KeyReference>` por item,
  /// preservando a indentação 16/20/24 do asset (linhas 19-28).
  void _appendKeyReferences(
    StringBuffer buffer,
    List<CarteiraCertificate> certificates,
  ) {
    final renderable = certificates.where(_isRenderable).toList(growable: false);
    final skipped = certificates.length - renderable.length;
    if (skipped > 0) {
      debugPrint(
          'WalletWriter: $skipped certificado(s) ignorado(s) por keyName/base64 ausente.');
    }
    if (renderable.isEmpty) {
      buffer.writeln('                <KeyReferences/>');
      return;
    }
    buffer.writeln('                <KeyReferences>');
    for (final cert in renderable) {
      _appendKeyReference(buffer, cert);
    }
    buffer.writeln('                </KeyReferences>');
  }

  /// Critério mínimo para virar `<KeyReference>`: precisamos do `keyName`
  /// (vira `<KeyName>` literal) e do `base64` (vira `<Certificate>`). O
  /// `friendlyName` é opcional na resposta do `/carteira` moderno —
  /// quando ausente, [_appendKeyReference] cai no `subjectCommonName`
  /// parseado do DER (formato ICP-Brasil `NOME:CPF`).
  static bool _isRenderable(CarteiraCertificate cert) {
    final keyName = cert.keyName;
    final base64 = cert.base64;
    return keyName != null &&
        keyName.isNotEmpty &&
        base64 != null &&
        base64.isNotEmpty;
  }

  void _appendKeyReference(StringBuffer buffer, CarteiraCertificate cert) {
    // Os campos foram filtrados em [_isRenderable], então `!` é seguro.
    final keyName = cert.keyName!;
    final base64 = cert.base64!;
    // `displayName` resolve para `friendlyName` quando vier no envelope;
    // senão usa o `Common Name` extraído do DER (que no ICP-Brasil já é
    // `NOME:CPF`, mesmo formato do `<FriendlyName>` histórico do asset).
    final friendlyName = cert.displayName;
    final keyId = _formatKeyId(_keyIdGenerator());

    buffer.writeln('                    <KeyReference>');
    buffer.writeln(
        '                        <KeyName>${_escapeText(keyName)}</KeyName>');
    buffer.writeln(
        '                        <FriendlyName>${_escapeText(friendlyName)}</FriendlyName>');
    buffer.writeln(
        '                        <Certificate>${_escapeText(base64)}</Certificate>');
    buffer.writeln('                        <KeyID>$keyId</KeyID>');
    buffer.writeln('                    </KeyReference>');
  }

  /// Converte os 20 bytes do gerador em 40 hex chars lowercase, espelhando
  /// o formato histórico do `<KeyID>` no [assets/config/wallet.xml] (linha
  /// 26: `38b969da53f90382f32a827b31ee8a89870ceb59`). Aceita listas com
  /// quantidade arbitrária de bytes para flexibilizar testes; o default
  /// [_defaultKeyIdGenerator] sempre devolve 20.
  static String _formatKeyId(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write((byte & 0xff).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static String _escapeText(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _escapeAttribute(String value) =>
      _escapeText(value).replaceAll('"', '&quot;');

  static Future<File> _defaultFileResolver() async {
    // Preferimos o `wallet.xml` no App Group container — é o caminho que
    // a CertTokenExtension também lê, então qualquer escrita aqui passa
    // a valer pra extension sem rebuild. Caímos no `Application Support`
    // só quando o host não consegue resolver o container (entitlement
    // ausente, ambiente não-macOS, etc.).
    final groupPath = await NativeBridge.walletXmlPath();
    if (groupPath != null && groupPath.isNotEmpty) {
      debugPrint('WalletWriter: usando App Group container em $groupPath');
      return File(groupPath);
    }
    final dir = await getApplicationSupportDirectory();
    final fallback = File('${dir.path}/$_runtimeFileName');
    debugPrint(
        'WalletWriter: App Group indisponível, fallback em ${fallback.path}');
    return fallback;
  }

  static Future<String> _defaultSeedLoader() =>
      rootBundle.loadString(_bundleAssetPath);

  /// 20 bytes de [Random.secure] — formato histórico do `<KeyID>`. O
  /// legado C++ (`KeyReference::generateRandomKeyIdIfEmpty` em
  /// `source/CertiNextDesktop/Model/KeyReference.cpp`) usa um array fixo
  /// de 20 bytes preenchido com `mt19937`; aqui trocamos por
  /// [Random.secure] para evitar PRNG previsível.
  static List<int> _defaultKeyIdGenerator() {
    final random = Random.secure();
    return List<int>.generate(20, (_) => random.nextInt(256));
  }
}
