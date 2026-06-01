import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:sample_flutter/config/remote_config.dart';
import 'package:sample_flutter/config/wallet_config.dart';
import 'package:sample_flutter/main.dart';
import 'package:sample_flutter/services/auth_service.dart';
import 'package:sample_flutter/services/certificate_service.dart';
import 'package:sample_flutter/services/http_client.dart';
import 'package:sample_flutter/services/wallet_writer.dart';

/// Resolver/seed que esculacha quem tentar invocá-los — o smoke test não
/// clica em "Configurar conta", então nada deveria chegar até aqui.
Future<File> _unreachableResolver() async {
  throw StateError('WalletWriter file resolver should not be called in widget test');
}

Future<String> _unreachableSeed() async {
  throw StateError('WalletWriter seed loader should not be called in widget test');
}

void main() {
  testWidgets('home renders login form + configurar conta button',
      (WidgetTester tester) async {
    final remoteConfig = RemoteConfig.forTesting(<String, String>{});
    final walletConfig = WalletConfig.forTesting(<String, String>{
      'desktopCode': 'test-uuid',
    });
    // Cliente HTTP que falha qualquer chamada — ninguém deve disparar
    // network durante este smoke test.
    final mockClient = MockClient((_) async => http.Response('unused', 500));
    final httpClient = RemoteIdHttpClient(
      config: remoteConfig,
      httpClient: mockClient,
    );
    final authService = AuthService(httpClient: httpClient);
    final certificateService = CertificateService(
      httpClient: httpClient,
      walletConfig: walletConfig,
      signBody: (_) async => 'fakesig',
    );
    // WalletWriter com hooks que jogam erro se forem chamados — o smoke
    // test não dispara o botão "Configurar conta", então o writer não
    // deveria tocar filesystem nem rootBundle aqui.
    final walletWriter = WalletWriter(
      targetUrl: 'example.invalid',
      desktopCode: 'test-uuid',
      fileResolver: _unreachableResolver,
      seedLoader: _unreachableSeed,
    );

    await tester.pumpWidget(MyApp(
      authService: authService,
      certificateService: certificateService,
      walletConfig: walletConfig,
      walletWriter: walletWriter,
    ));

    expect(find.widgetWithText(ElevatedButton, 'Configurar conta'),
        findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
  });
}
