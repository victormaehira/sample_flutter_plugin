import '../models/login_result.dart';

/// Sessão de autenticação em memória.
///
/// Armazena o token e o [LoginResult] devolvido pela última chamada
/// bem-sucedida de login. É **apenas memória** — nada é persistido em
/// disco. Quando o app reinicia, a sessão precisa ser recriada via novo
/// login. Suficiente para a Fase 1 (onde o login serve para chamar a
/// listagem de certificados em sequência) e para a Fase 2 enquanto o
/// fluxo todo é wizard linear.
///
/// Quando evoluirmos para Provider/Riverpod, este arquivo é o ponto de
/// migração natural: troca-se por um `ChangeNotifier`/`StateNotifier`
/// sem mexer nos consumidores que hoje só leem `token`/`lastLogin`.
class AuthSession {
  AuthSession();

  String? _token;
  LoginResult? _lastLogin;

  String? get token => _token;
  LoginResult? get lastLogin => _lastLogin;
  bool get isAuthenticated => _token != null;

  /// Atalhos para os campos do `usrsenha` que alimentam o `wallet.xml`
  /// (`<UserID>`, `<UserName>`, `<OrganizationID>`, `<OrganizationName>`).
  /// Delegam para `_lastLogin` para não duplicar estado.
  int? get userId => _lastLogin?.userId;
  String? get userName => _lastLogin?.userName;
  int? get organizationId => _lastLogin?.organizationId;
  String? get organizationName => _lastLogin?.organizationName;

  void setLogin(LoginResult result) {
    _token = result.token;
    _lastLogin = result;
  }

  void clear() {
    _token = null;
    _lastLogin = null;
  }
}

/// Instância global. Mantida como top-level final por simplicidade
/// (opção A do plano). Trocar por DI / Provider quando o app crescer.
final AuthSession authSession = AuthSession();
