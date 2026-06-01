/// DTO inicial para o retorno do endpoint
/// `POST /api/manager/usuarios/login/usrsenha`.
///
/// O contrato real ainda não está fechado; por isso preservamos o JSON
/// completo em [raw] para que a Fase 2 (listagem de certificados, geração
/// do `wallet.xml`) possa consumir os campos extras sem precisar voltar
/// neste DTO. Quando o contrato estabilizar, basta promover os campos
/// adicionais para propriedades tipadas e manter [raw] como fallback.
class LoginResult {
  const LoginResult({
    required this.token,
    required this.raw,
    this.userId,
    this.userName,
    this.organizationId,
    this.organizationName,
  });

  /// Token de autenticação devolvido pelo backend, usado nas próximas
  /// chamadas (listar certificados, etc.).
  final String token;

  /// Identificador numérico do usuário (`id` no payload do backend). Vai
  /// preencher `<UserID>` no `wallet.xml` na escrita pós-login.
  final int? userId;

  /// Nome do usuário (`nome` no payload). Vai preencher `<UserName>`.
  final String? userName;

  /// Identificador da organização (`organizacaoId`). Vai preencher
  /// `<OrganizationID>`.
  final int? organizationId;

  /// Nome da organização (`nomeOrganizacao`). Vai preencher
  /// `<OrganizationName>`.
  final String? organizationName;

  /// Payload JSON cru. Mantido para não perder dados que ainda não
  /// modelamos (ex.: `userId`, `userName`, lista de instalações).
  final Map<String, dynamic> raw;

  /// Constrói a partir do JSON devolvido pelo endpoint.
  ///
  /// Aceita tanto `token` quanto possíveis variantes (`accessToken`,
  /// `bearerToken`) que aparecem em backends legados; isso evita falsos
  /// negativos enquanto o contrato definitivo não chega. A primeira chave
  /// não vazia ganha.
  factory LoginResult.fromJson(Map<String, dynamic> json) {
    final token = _firstNonEmptyString(json, const [
      'token',
      'accessToken',
      'bearerToken',
    ]);

    if (token == null) {
      throw FormatException(
        'Resposta de login não trouxe um token reconhecível '
        '(chaves esperadas: token | accessToken | bearerToken). '
        'Payload: $json',
      );
    }

    return LoginResult(
      token: token,
      userId: _firstInt(json, const ['id']),
      userName: _firstNonEmptyString(json, const ['nome']),
      organizationId: _firstInt(json, const ['organizacaoId']),
      organizationName: _firstNonEmptyString(json, const ['nomeOrganizacao']),
      raw: Map<String, dynamic>.from(json),
    );
  }

  static String? _firstNonEmptyString(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = json[key];
      if (value is String && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  /// Aceita `int`, `num` ou `String` numérica enquanto o contrato do
  /// backend ainda balança entre formatos. Devolve `null` quando a chave
  /// está ausente ou o valor não é interpretável como inteiro.
  static int? _firstInt(Map<String, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      if (value is String && value.isNotEmpty) {
        final parsed = int.tryParse(value);
        if (parsed != null) {
          return parsed;
        }
      }
    }
    return null;
  }
}
