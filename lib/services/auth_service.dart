import '../models/login_result.dart';
import 'http_client.dart';

/// Camada de serviço para os endpoints `/api/manager/usuarios/...`.
///
/// Hoje expõe apenas [loginUsrSenha], que abre a fase de instalação
/// (login com email + senha). Os próximos endpoints da fase de onboarding
/// — listar certificados do usuário, finalizar instalação — devem
/// entrar como métodos adicionais aqui (ou em um `CertificateService`
/// separado, conforme o tamanho cresça).
class AuthService {
  AuthService({required this.httpClient});

  static const String _loginPath = '/api/manager/usuarios/login/usrsenha';

  final RemoteIdHttpClient httpClient;

  /// Faz login com email + senha e devolve um [LoginResult] com o token
  /// que deve ser usado nas próximas chamadas.
  ///
  /// O nome dos campos do payload (`email`/`senha`) é provisório: o
  /// contrato real do backend ainda vai ser fornecido. Quando chegar,
  /// ajusta-se aqui sem mexer na UI.
  Future<LoginResult> loginUsrSenha({
    required String email,
    required String password,
  }) async {
    final body = <String, dynamic>{
      'email': email,
      'senha': password,
    };

    final response = await httpClient.postJson(_loginPath, body: body);

    return LoginResult.fromJson(response);
  }
}
