import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:uuid/uuid.dart';

import '../models/app_asset.dart';
import '../models/chat_message.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class UqenioApi {
  UqenioApi({required String baseUrl, required this.token, http.Client? client})
      : baseUrl = normalizeBaseUrl(baseUrl),
        _client = client ?? http.Client();

  final String baseUrl;
  final String token;
  final http.Client _client;
  bool _closed = false;

  static const Duration _requestTimeout = Duration(seconds: 60);
  static const Duration _uploadTimeout = Duration(minutes: 3);
  static final Uuid _uuid = Uuid();

  static String normalizeBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.userInfo.isNotEmpty) {
      throw const ApiException('Nieprawidłowy adres serwera.');
    }

    final cleanPath = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: cleanPath,
    ).toString().replaceFirst(RegExp(r'/+$'), '');
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$baseUrl${path.startsWith('/') ? path : '/$path'}');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    Duration timeout = _requestTimeout,
  }) async {
    if (_closed) throw const ApiException('Połączenie z API zostało zamknięte.');
    try {
      final uri = _uri(path, query);
      late final http.Response response;
      switch (method) {
        case 'GET':
          response = await _client.get(uri, headers: _headers).timeout(timeout);
          break;
        case 'POST':
          response = await _client
              .post(uri, headers: _headers, body: jsonEncode(body ?? const {}))
              .timeout(timeout);
          break;
        case 'DELETE':
          response = await _client.delete(uri, headers: _headers).timeout(timeout);
          break;
        default:
          throw const ApiException('Nieobsługiwana metoda HTTP.');
      }
      final decoded = _decode(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(_errorMessage(decoded, response.statusCode), statusCode: response.statusCode);
      }
      return decoded;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException('Serwer nie odpowiedział w wyznaczonym czasie.');
    } on http.ClientException {
      throw const ApiException('Nie można połączyć się z serwerem. Sprawdź internet i adres API.');
    } on FormatException {
      throw const ApiException('Serwer zwrócił nieprawidłową odpowiedź JSON.');
    }
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode == 204 || response.bodyBytes.isEmpty) return <String, dynamic>{};
    final raw = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    if (raw.isEmpty) return <String, dynamic>{};
    final value = jsonDecode(raw);
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is List) return {'items': value};
    return {'value': value};
  }

  String _errorMessage(Map<String, dynamic> data, int status) {
    if (status == 401 || status == 403) {
      return 'Brak autoryzacji lub token wygasł. Rozłącz i połącz serwer ponownie.';
    }
    final detail = data['detail'] ?? data['error'] ?? data['message'];
    return detail is String && detail.trim().isNotEmpty
        ? detail
        : 'Błąd serwera HTTP $status.';
  }

  Future<Map<String, dynamic>> health() async {
    if (_closed) throw const ApiException('Połączenie z API zostało zamknięte.');
    try {
      final response = await _client
          .get(_uri('/health'), headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 20));
      final data = _decode(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(_errorMessage(data, response.statusCode), statusCode: response.statusCode);
      }
      return data;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException('Serwer nie odpowiedział na kontrolę dostępności.');
    } on http.ClientException {
      throw const ApiException('Nie można połączyć się z serwerem.');
    } on FormatException {
      throw const ApiException('Serwer zwrócił nieprawidłowy format odpowiedzi.');
    }
  }

  static Future<String> register({required String baseUrl, required String installId}) async {
    final normalized = normalizeBaseUrl(baseUrl);
    final client = http.Client();
    try {
      final response = await client
          .post(
            Uri.parse('$normalized/v1/register'),
            headers: {'Accept': 'application/json', 'Content-Type': 'application/json'},
            body: jsonEncode({'install_id': installId}),
          )
          .timeout(const Duration(seconds: 25));
      final data = _decodeStatic(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(_staticError(data, response.statusCode), statusCode: response.statusCode);
      }
      final value = data['token'];
      if (value is! String || value.trim().isEmpty) {
        throw const ApiException('Serwer rejestracji nie zwrócił prawidłowego tokenu.');
      }
      return value;
    } on TimeoutException {
      throw const ApiException('Przekroczono czas rejestracji urządzenia.');
    } on http.ClientException {
      throw const ApiException('Nie można połączyć się z serwerem rejestracji.');
    } finally {
      client.close();
    }
  }

  static Map<String, dynamic> _decodeStatic(http.Response response) {
    if (response.bodyBytes.isEmpty) return <String, dynamic>{};
    final value = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  static String _staticError(Map<String, dynamic> data, int status) =>
      (data['detail'] ?? data['error'] ?? data['message'] ?? 'Rejestracja nie powiodła się (HTTP $status).').toString();

  Future<List<Map<String, dynamic>>> conversations() async {
    final data = await _request('GET', '/v1/conversations');
    final list = data['items'] ?? data['conversations'] ?? data['data'] ?? const [];
    if (list is! List) throw const ApiException('Nieprawidłowa lista rozmów.');
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> createConversation(String title) async {
    final data = await _request('POST', '/v1/conversations', body: {'title': title});
    if ((data['id'] ?? '').toString().isEmpty) {
      throw const ApiException('Serwer nie zwrócił identyfikatora nowej rozmowy.');
    }
    return data;
  }

  Future<List<ChatMessage>> conversationMessages(String id) async {
    final data = await _request('GET', '/v1/conversations/${Uri.encodeComponent(id)}/messages');
    final list = data['items'] ?? data['messages'] ?? data['data'] ?? const [];
    if (list is! List) throw const ApiException('Nieprawidłowa historia rozmowy.');
    return list.whereType<Map>().map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<void> saveMessage(String conversationId, String role, String content, {String? messageId}) async {
    await _request('POST', '/v1/conversations/${Uri.encodeComponent(conversationId)}/messages',
        body: {'role': role, 'content': content, if (messageId != null) 'id': messageId});
  }

  Future<String> chat(String prompt, {required List<ChatMessage> history, String? conversationId, String model = 'auto', bool webSearch = false}) async {
    final data = await _request('POST', '/v1/chat', body: {
      'message': prompt,
      if (conversationId != null) 'conversation_id': conversationId,
      'history': history.map((m) => {'role': m.role, 'content': m.content}).toList(),
      'model': model,
      'web_search': webSearch,
    }, timeout: const Duration(minutes: 2));
    final answer = data['answer'] ?? data['response'] ?? data['text'] ?? data['content'];
    if (answer is! String || answer.trim().isEmpty) {
      throw const ApiException('AI zwróciło pustą odpowiedź.');
    }
    return answer;
  }

  Future<Map<String, dynamic>> googleAuth(String idToken) =>
      _request('POST', '/v1/auth/google', body: {'id_token': idToken});

  Future<Map<String, dynamic>> account() => _request('GET', '/v1/me');

  Future<List<Map<String, dynamic>>> models() async {
    final data = await _request('GET', '/v1/models');
    final items = data['models'];
    if (items is! List) throw const ApiException('Serwer nie zwrócił listy modeli.');
    return items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> verifyPurchase({
    required String productId,
    required String purchaseToken,
  }) => _request('POST', '/v1/billing/verify', body: {
        'product_id': productId,
        'purchase_token': purchaseToken,
      });

  Future<Map<String, dynamic>> generateImage(String prompt, {required String size}) =>
      _request('POST', '/v1/images/generate', body: {'prompt': prompt, 'size': size}, timeout: _uploadTimeout);

  Future<Map<String, dynamic>> analyzeFile({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (_closed) throw const ApiException('Połączenie z API zostało zamknięte.');
    final request = http.MultipartRequest('POST', _uri('/v1/files/analyze'));
    request.headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'});
    request.files.add(http.MultipartFile.fromBytes(
      'file', bytes, filename: filename, contentType: _parseMediaType(mimeType),
    ));
    try {
      final streamed = await _client.send(request).timeout(_uploadTimeout);
      final response = await http.Response.fromStream(streamed).timeout(_uploadTimeout);
      final data = _decode(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(_errorMessage(data, response.statusCode), statusCode: response.statusCode);
      }
      return data;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException('Przekroczono czas przesyłania lub analizy pliku.');
    } on http.ClientException {
      throw const ApiException('Nie udało się połączyć podczas przesyłania pliku.');
    } on FormatException {
      throw const ApiException('Serwer zwrócił nieprawidłową odpowiedź po analizie pliku.');
    }
  }

  MediaType _parseMediaType(String value) {
    final parts = value.split('/');
    if (parts.length != 2 || parts.any((p) => p.trim().isEmpty)) {
      return MediaType('application', 'octet-stream');
    }
    return MediaType(parts[0].trim(), parts[1].trim());
  }

  Future<void> saveAsset({
    required String kind,
    required String title,
    String? mimeType,
    String? textContent,
    String? contentBase64,
    String? remoteUrl,
  }) async {
    await _request('POST', '/v1/assets', body: {
      'kind': kind,
      'title': title,
      if (mimeType != null) 'mime_type': mimeType,
      if (textContent != null) 'text_content': textContent,
      if (contentBase64 != null) 'content_base64': contentBase64,
      if (remoteUrl != null) 'url': remoteUrl,
    });
  }

  Future<List<AppAsset>> assets() async {
    final data = await _request('GET', '/v1/assets');
    final list = data['items'] ?? data['assets'] ?? data['data'] ?? const [];
    if (list is! List) throw const ApiException('Nieprawidłowa lista plików.');
    return list.whereType<Map>().map((e) => AppAsset.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<void> deleteAsset(String id) async => _request('DELETE', '/v1/assets/${Uri.encodeComponent(id)}');
  Future<void> deleteConversation(String id) async => _request('DELETE', '/v1/conversations/${Uri.encodeComponent(id)}');

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close();
  }

  static String newInstallId() => _uuid.v4();
  static String newMessageId() => _uuid.v4();
}
