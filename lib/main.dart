import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'config/remote_config.dart';
import 'config/wallet_config.dart';
import 'models/carteira_certificate.dart';
import 'models/login_result.dart';
import 'native_bridge.dart';
import 'services/auth_service.dart';
import 'services/certificate_service.dart';
import 'services/http_client.dart';
import 'services/wallet_writer.dart';
import 'state/auth_session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final results = await Future.wait([
    RemoteConfig.load(),
    WalletConfig.load(),
  ]);
  final remoteConfig = results[0] as RemoteConfig;
  final walletConfig = results[1] as WalletConfig;
  final httpClient = RemoteIdHttpClient(config: remoteConfig);
  final authService = AuthService(httpClient: httpClient);
  final certificateService = CertificateService(
    httpClient: httpClient,
    walletConfig: walletConfig,
    signBody: NativeBridge.signRemoteIdBearer,
  );
  // TargetUrl no XML é só o host (ver linha 11 do asset original); o
  // `remoteIdBaseURL` traz o `https://` que não queremos no atributo.
  final remoteIdHost = Uri.parse(remoteConfig.remoteIdBaseURL).host;
  final walletWriter = WalletWriter(
    targetUrl: remoteIdHost,
    desktopCode: walletConfig.desktopCode,
  );

  runApp(MyApp(
    authService: authService,
    certificateService: certificateService,
    walletConfig: walletConfig,
    walletWriter: walletWriter,
  ));
}

class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    required this.authService,
    required this.certificateService,
    required this.walletConfig,
    required this.walletWriter,
  });

  final AuthService authService;
  final CertificateService certificateService;
  final WalletConfig walletConfig;
  final WalletWriter walletWriter;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'sample_flutter',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: MyHomePage(
        title: 'generateBearerKey',
        authService: authService,
        certificateService: certificateService,
        walletConfig: walletConfig,
        walletWriter: walletWriter,
      ),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({
    super.key,
    required this.title,
    required this.authService,
    required this.certificateService,
    required this.walletConfig,
    required this.walletWriter,
  });

  final String title;
  final AuthService authService;
  final CertificateService certificateService;
  final WalletConfig walletConfig;
  final WalletWriter walletWriter;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

void _configureAccountLog(String message) {
  debugPrint('ConfigureAccount: $message');
}

class _MyHomePageState extends State<MyHomePage> {
  static const String _configuringAccountStatus = 'Configurando conta...';
  String _status = '';
  bool _loading = false;

  /// Quando nao-nulo, a area inferior renderiza a lista de certificados
  /// retornada pelo /carteira em vez do texto cru de [_status]. Uma nova
  /// execucao de configurar conta reseta isso para `null` no inicio.
  List<CarteiraCertificate>? _certificates;

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Chamado logo após `loginUsrSenha` + `listarCarteira`: persiste uma
  /// nova `<RemoteIDInstallation>` no `wallet.xml` gravável, já com os
  /// `<KeyReference>` da carteira preenchidos. Não joga erro pra cima —
  /// falha aqui só gera mensagem no status, o login em si continua válido.
  /// Quando [certificates] vem vazia (carteira falhou ou veio sem itens),
  /// o bloco é gravado com `<KeyReferences/>` self-closing.
  Future<String> _persistWalletInstallation(
    LoginResult result,
    List<CarteiraCertificate> certificates,
  ) async {
    final profile = RemoteIdProfile.tryFromLoginResult(
      result,
      certificates: certificates,
    );
    if (profile == null) {
      return 'wallet.xml: campos do usrsenha incompletos (id/nome/'
          'organizacaoId/nomeOrganizacao) — bloco não gravado.';
    }
    try {
      final file = await widget.walletWriter.appendRemoteIdInstallation(profile);
      return 'wallet.xml atualizado em:\n${file.path}';
    } catch (e) {
      return 'Falha ao gravar wallet.xml (login segue válido): $e';
    }
  }

  bool _isConfigureAccountSoftFail(String summary) {
    final lower = summary.toLowerCase();
    return lower.contains('falhou') ||
        lower.contains('pulada') ||
        lower.contains('incompletos') ||
        lower.contains('não gravado') ||
        lower.contains('nao gravado') ||
        lower.contains('bloco não gravado');
  }

  String _firstLine(String text) => text.split('\n').first;

  String _configureAccountSuccessStatus({
    required String carteiraSummary,
    required String installSummary,
    required String walletWriteSummary,
  }) {
    final carteiraUi = _firstLine(carteiraSummary);
    final installUi = _walletOrCtkLineForUi(installSummary);
    final walletUi = _walletOrCtkLineForUi(walletWriteSummary);

    final warnings = <String>[
      if (_isConfigureAccountSoftFail(carteiraSummary)) carteiraUi,
      if (_isConfigureAccountSoftFail(installSummary)) installUi,
      if (_isConfigureAccountSoftFail(walletWriteSummary)) walletUi,
    ];

    if (warnings.isEmpty) {
      return 'Conta configurada com sucesso.\n'
          '$carteiraUi\n'
          '$installUi\n'
          '$walletUi';
    }

    return 'Conta configurada com avisos:\n'
        '${warnings.map((w) => '• $w').join('\n')}';
  }

  String _walletOrCtkLineForUi(String summary) {
    if (summary.startsWith('wallet.xml atualizado')) {
      return 'wallet.xml gravado.';
    }
    return _firstLine(summary);
  }

  void _logConfigureAccountSuccess({
    required String keyLabel,
    required String publicKeyPem,
    required String prettyJson,
    required String carteiraSummary,
    required String installSummary,
    required String walletWriteSummary,
  }) {
    _configureAccountLog('Bearer key "$keyLabel" OK');
    _configureAccountLog('Public key PEM:\n$publicKeyPem');
    _configureAccountLog('Login OK.\nResposta JSON:\n$prettyJson');
    _configureAccountLog(carteiraSummary);
    _configureAccountLog(installSummary);
    _configureAccountLog(walletWriteSummary);
  }

  Future<void> _configureAccount() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      setState(() => _status = 'Informe email e senha antes de configurar a conta.');
      return;
    }

    final keyLabel = widget.walletConfig.privateKeyReference;

    setState(() {
      _loading = true;
      _certificates = null;
      _status = _configuringAccountStatus;
    });

    _configureAccountLog('Garantindo bearer key "$keyLabel" no keychain...');

    final String publicKeyPem;
    try {
      publicKeyPem = await NativeBridge.ensureBearerKey(keyLabel: keyLabel);
      _configureAccountLog('Bearer key "$keyLabel" OK');
    } on PlatformException catch (e) {
      _configureAccountLog(
          'Falha ao garantir bearer key "$keyLabel": ${e.message ?? e.code}');
      setState(() {
        _status =
            'Falha ao garantir bearer key "$keyLabel": ${e.message ?? e.code}';
      });
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    } on MissingPluginException catch (e) {
      _configureAccountLog('Plugin ausente: ${e.message}');
      setState(() => _status = 'Plugin ausente: ${e.message}');
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    } catch (e) {
      _configureAccountLog(
          'Erro inesperado ao garantir bearer key "$keyLabel": $e');
      setState(() =>
          _status = 'Erro inesperado ao garantir bearer key "$keyLabel": $e');
      if (mounted) {
        setState(() => _loading = false);
      }
      return;
    }

    _configureAccountLog('Autenticando $email no backend RemoteID...');

    try {
      final result = await widget.authService.loginUsrSenha(
        email: email,
        password: password,
      );
      authSession.setLogin(result);

      final prettyJson = const JsonEncoder.withIndent('  ').convert(result.raw);
      _configureAccountLog('Login OK');

      // Reusa /carteira como parte do onboarding: a lista alimenta os
      // <KeyReference> dentro do <Wallet> que o WalletWriter está prestes
      // a gravar. Falha aqui é soft — o bloco ainda é gravado, só com
      // <KeyReferences/> vazio; detalhes vão pro stdout, aviso resumido na UI.
      List<CarteiraCertificate> carteiraCerts = const [];
      String carteiraSummary;
      _configureAccountLog('Listando /carteira...');
      try {
        final carteira = await widget.certificateService.listarCarteira();
        carteiraCerts = carteira.certificates;
        carteiraSummary =
            '/carteira: ${carteiraCerts.length} certificado(s).';
      } on HttpClientException catch (e) {
        final body = e.responseBody;
        carteiraSummary = body == null || body.isEmpty
            ? '/carteira falhou (KeyReferences vazio): ${e.message}'
            : '/carteira falhou (KeyReferences vazio): ${e.message}\n'
                'Corpo: $body';
      } on PlatformException catch (e) {
        carteiraSummary =
            '/carteira falhou ao assinar bearer (KeyReferences vazio): '
            '${e.message ?? e.code}';
      } on MissingPluginException catch (e) {
        carteiraSummary =
            '/carteira falhou (plugin ausente, KeyReferences vazio): '
            '${e.message}';
      } catch (e) {
        carteiraSummary =
            '/carteira falhou (erro inesperado, KeyReferences vazio): $e';
      }

      // Instala certs[0] no token virtual via CryptoTokenKit. Soft-fail
      // no mesmo estilo do /carteira: erro vai pro log, fluxo continua
      // ate o WalletWriter pra nao bloquear o onboarding.
      String installSummary;
      if (carteiraCerts.isEmpty) {
        installSummary = 'CTK: nenhum certificado para instalar.';
      } else {
        final firstCert = carteiraCerts.first;
        final firstBase64 = firstCert.base64;
        if (firstBase64 == null || firstBase64.isEmpty) {
          installSummary =
              'CTK: certs[0] sem campo base64 — instalacao pulada.';
        } else {
          _configureAccountLog(
              'Instalando certificado no token (${firstCert.displayName})...');
          try {
            final message =
                await NativeBridge.installCertificate(base64: firstBase64);
            installSummary = 'CTK: $message (${firstCert.displayName}).';
          } on PlatformException catch (e) {
            installSummary = 'CTK falhou: ${e.message ?? e.code}';
          } on MissingPluginException catch (e) {
            installSummary = 'CTK falhou (plugin ausente): ${e.message}';
          } catch (e) {
            installSummary = 'CTK falhou (erro inesperado): $e';
          }
        }
      }

      _configureAccountLog('Gravando wallet.xml...');
      final walletWriteSummary =
          await _persistWalletInstallation(result, carteiraCerts);

      _logConfigureAccountSuccess(
        keyLabel: keyLabel,
        publicKeyPem: publicKeyPem,
        prettyJson: prettyJson,
        carteiraSummary: carteiraSummary,
        installSummary: installSummary,
        walletWriteSummary: walletWriteSummary,
      );

      setState(() {
        _status = _configureAccountSuccessStatus(
          carteiraSummary: carteiraSummary,
          installSummary: installSummary,
          walletWriteSummary: walletWriteSummary,
        );
        if (carteiraCerts.isNotEmpty) {
          _certificates = carteiraCerts;
        }
      });
    } on HttpClientException catch (e) {
      final body = e.responseBody;
      if (body != null && body.isNotEmpty) {
        _configureAccountLog('Falha no login: ${e.message}\nCorpo: $body');
      } else {
        _configureAccountLog('Falha no login: ${e.message}');
      }
      setState(() => _status = 'Falha no login: ${e.message}');
    } on FormatException catch (e) {
      _configureAccountLog('Resposta do servidor não reconhecida: ${e.message}');
      setState(() => _status = 'Resposta do servidor não reconhecida: ${e.message}');
    } catch (e) {
      _configureAccountLog('Erro inesperado no login: $e');
      setState(() => _status = 'Erro inesperado no login: $e');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(widget.title),
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Configurar conta',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _emailController,
              enabled: !_loading,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _passwordController,
              enabled: !_loading,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Senha',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _loading ? null : _configureAccount,
              child: Text(_loading ? 'Processando...' : 'Configurar conta'),
            ),
            const SizedBox(height: 24),
            Expanded(
              child: _buildResultArea(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildResultArea(BuildContext context) {
    final certs = _certificates;
    if (certs == null) {
      return SingleChildScrollView(
        child: SelectableText(
          _status,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
              ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            _status,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: ListView.separated(
            itemCount: certs.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) =>
                _CertificateTile(certificate: certs[index]),
          ),
        ),
      ],
    );
  }
}

class _CertificateTile extends StatelessWidget {
  const _CertificateTile({required this.certificate});

  final CarteiraCertificate certificate;

  @override
  Widget build(BuildContext context) {
    final issuer = certificate.issuerCN ?? certificate.issuerDN;
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.badge_outlined),
        title: Text(certificate.displayName),
        subtitle: Text(
          issuer == null || issuer.isEmpty
              ? 'Emissor desconhecido'
              : 'Emitido por: $issuer',
        ),
        isThreeLine: false,
      ),
    );
  }
}
