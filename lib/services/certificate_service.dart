import '../config/wallet_config.dart';
import '../models/carteira_certificate.dart';
import 'http_client.dart';

/// Tipo da funcao que assina o body do request com a chave bearer.
/// Recebe o JSON cru e devolve a assinatura base64 pronta para
/// `Authorization: Bearer <retorno>`. A assinatura real e feita em Swift via
/// `NativeBridge.signRemoteIdBearer`; este typedef permite trocar por um stub
/// nos testes sem acoplar o servico ao MethodChannel.
typedef SignBody = Future<String> Function(Map<String, dynamic> body);

/// Resultado de [CertificateService.listarCarteira]: a lista parseada de
/// certificados, mais o JSON cru da resposta para inspecao/log.
class CarteiraResult {
  const CarteiraResult({
    required this.certificates,
    required this.raw,
  });

  final List<CarteiraCertificate> certificates;
  final Map<String, dynamic> raw;
}

/// Camada de servico para os endpoints `/api/manager/desktopid/...`.
///
/// Hoje expoe apenas [listarCarteira] (segunda chamada da fase de onboarding,
/// equivalente ao `listCertificates/<installationCode>` do legado C++).
/// Quando precisarmos finalizar a instalacao / persistir o certificado
/// escolhido, novos metodos entram aqui ou em um WalletWriter dedicado.
class CertificateService {
  CertificateService({
    required this.httpClient,
    required this.walletConfig,
    required this.signBody,
  });

  final RemoteIdHttpClient httpClient;
  final WalletConfig walletConfig;
  final SignBody signBody;

  /// Chaves candidatas onde o array de certificados pode aparecer no envelope
  /// da resposta. A primeira que devolver uma lista nao vazia ganha.
  /// Contempla os tres nomes plausiveis do backend moderno + o
  /// formato legado `devices[].certificates`.
  static const List<String> _certificateListKeys = [
    'certificados',
    'carteira',
    'certificates',
  ];

  /// Lista os certificados disponiveis para o desktop atual.
  ///
  /// Monta `{"momento": "<unix-ts em segundos>"}` (mesmo formato do
  /// curl de referencia), pede ao Swift para assinar o body com a bearer key
  /// e faz `POST /api/manager/desktopid/<DesktopCode>/carteira` com o header
  /// `Authorization: Bearer <signature>`. Devolve um [CarteiraResult] com os
  /// certificados ja parseados e o JSON cru para debug.
  Future<CarteiraResult> listarCarteira() async {
    final desktopCode = walletConfig.desktopCode;
    final momento = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final body = <String, dynamic>{'momento': momento};

    final signature = await signBody(body);

    final raw = await httpClient.postJson(
      '/api/manager/desktopid/$desktopCode/carteira',
      body: body,
      extraHeaders: {'Authorization': 'Bearer $signature'},
    );

    final certificates = _extractCertificates(raw);
    return CarteiraResult(certificates: certificates, raw: raw);
  }

  /// Procura no envelope a lista de certificados, tolerando os formatos
  /// flat (`{certificados: [...]}`) e legado (`{devices: [{certificates: [...]}]}`).
  /// Quando nao encontra nada, devolve lista vazia em vez de jogar erro:
  /// quem chama tem o `raw` para mostrar na UI.
  static List<CarteiraCertificate> _extractCertificates(
    Map<String, dynamic> envelope,
  ) {
    for (final key in _certificateListKeys) {
      final value = envelope[key];
      if (value is List) {
        return _mapItems(value);
      }
    }
    final devices = envelope['devices'];
    if (devices is List) {
      final result = <CarteiraCertificate>[];
      for (final device in devices) {
        if (device is Map) {
          final nested = device['certificates'];
          if (nested is List) {
            result.addAll(_mapItems(nested));
          }
        }
      }
      return result;
    }
    return const [];
  }

  static List<CarteiraCertificate> _mapItems(List<dynamic> items) {
    final result = <CarteiraCertificate>[];
    for (final item in items) {
      if (item is Map<String, dynamic>) {
        result.add(CarteiraCertificate.fromJson(item));
      } else if (item is Map) {
        result.add(CarteiraCertificate.fromJson(
          item.map((k, v) => MapEntry(k.toString(), v)),
        ));
      }
    }
    return result;
  }
}
