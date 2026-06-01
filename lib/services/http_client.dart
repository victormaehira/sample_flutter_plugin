import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/remote_config.dart';

/// Cliente HTTP fino para os endpoints REST do backend RemoteID.
///
/// Centraliza:
/// - prefixo da URL via [RemoteConfig.remoteIdBaseURL];
/// - headers padrão JSON (`Content-Type` / `Accept`);
/// - timeout uniforme (30s) compatível com [RemoteIdSignature.performRequest]
///   no lado Swift, para evitar comportamentos divergentes;
/// - tradução de erros de rede / HTTP / parse JSON em [HttpClientException],
///   para que a UI possa tratar tudo num único `catch`.
///
/// O cliente recebe `RemoteConfig` por construtor (em vez de pegar o singleton
/// estático). Isso permite trocar a base URL em testes sem mexer no estado
/// global do `RemoteConfig`.
class RemoteIdHttpClient {
  RemoteIdHttpClient({
    required this.config,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 30),
  }) : _httpClient = httpClient ?? http.Client();

  final RemoteConfig config;
  final Duration timeout;
  final http.Client _httpClient;

  /// Faz `POST <baseURL><path>` com `body` serializado em JSON e devolve a
  /// resposta já decodificada como `Map<String, dynamic>`.
  ///
  /// Lança [HttpClientException] em qualquer falha (rede, timeout, status
  /// não-2xx, JSON inválido).
  Future<Map<String, dynamic>> postJson(
    String path, {
    required Map<String, dynamic> body,
    Map<String, String>? extraHeaders,
  }) async {
    final url = Uri.parse('${config.remoteIdBaseURL}$path');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      ...?extraHeaders,
    };
    final encodedBody = jsonEncode(body);

    debugPrint('RemoteIdHttpClient: REQUEST POST $url');
    debugPrint('RemoteIdHttpClient: REQUEST body -> $encodedBody');

    http.Response response;
    try {
      response = await _httpClient
          .post(url, headers: headers, body: encodedBody)
          .timeout(timeout);
    } on TimeoutException {
      debugPrint('RemoteIdHttpClient: TIMEOUT $path (${timeout.inSeconds}s)');
      throw HttpClientException(
        message: 'Tempo esgotado ao chamar $path',
        path: path,
      );
    } catch (error) {
      debugPrint('RemoteIdHttpClient: NETWORK ERROR $path -> $error');
      throw HttpClientException(
        message: 'Falha de rede ao chamar $path: $error',
        path: path,
        cause: error,
      );
    }

    return _parseJsonResponse(response, path: path);
  }

  Map<String, dynamic> _parseJsonResponse(
    http.Response response, {
    required String path,
  }) {
    final statusCode = response.statusCode;
    final rawBody = response.body;

    if (statusCode < 200 || statusCode >= 300) {
      debugPrint(
          'RemoteIdHttpClient: ERROR RESPONSE $path [HTTP $statusCode] -> $rawBody');
      final serverMessage = _extractServerMessage(rawBody);
      final composed = serverMessage == null
          ? 'HTTP $statusCode'
          : 'HTTP $statusCode: $serverMessage';
      throw HttpClientException(
        message: composed,
        path: path,
        statusCode: statusCode,
        responseBody: rawBody,
      );
    }

    debugPrint('RemoteIdHttpClient: RESPONSE $path [HTTP $statusCode] -> $rawBody');

    if (rawBody.isEmpty) {
      throw HttpClientException(
        message: 'Resposta vazia de $path',
        path: path,
        statusCode: statusCode,
      );
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(rawBody);
    } catch (error) {
      throw HttpClientException(
        message: 'Resposta de $path não é JSON válido',
        path: path,
        statusCode: statusCode,
        responseBody: rawBody,
        cause: error,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw HttpClientException(
        message:
            'Resposta de $path não é um objeto JSON (recebido ${decoded.runtimeType})',
        path: path,
        statusCode: statusCode,
        responseBody: rawBody,
      );
    }

    return decoded;
  }

  /// Tenta extrair `message` de um corpo de erro JSON; se não for parseável,
  /// devolve uma versão truncada do corpo para servir de pista no log/UI.
  String? _extractServerMessage(String rawBody) {
    if (rawBody.isEmpty) return null;
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map<String, dynamic>) {
        final message = decoded['message'];
        if (message is String && message.isNotEmpty) {
          return message;
        }
      }
    } catch (_) {
      // não é JSON válido, segue para o fallback abaixo.
    }
    final trimmed = rawBody.length > 240 ? '${rawBody.substring(0, 240)}…' : rawBody;
    return trimmed;
  }

  /// Libera o `http.Client` interno. Chame apenas se você criou o
  /// [RemoteIdHttpClient] sem passar um `httpClient` externo.
  void close() => _httpClient.close();
}

/// Exceção levantada por [RemoteIdHttpClient] em qualquer condição de erro
/// (rede, timeout, status não-2xx, JSON inválido). Mantém os campos
/// `statusCode`/`responseBody`/`cause` opcionais para diagnóstico.
class HttpClientException implements Exception {
  HttpClientException({
    required this.message,
    required this.path,
    this.statusCode,
    this.responseBody,
    this.cause,
  });

  final String message;
  final String path;
  final int? statusCode;
  final String? responseBody;
  final Object? cause;

  @override
  String toString() => message;
}
