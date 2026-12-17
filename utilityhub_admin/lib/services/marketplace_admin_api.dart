import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Set the production API endpoint with:
/// --dart-define=API_BASE_URL=https://your-api-host
const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://localhost:4000',
);

class MarketplaceAdminApi {
  static Future<String> _token() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception('Admin session expired. Please sign in again.');
    }
    final token = await user.getIdToken(true);
    if (token == null || token.isEmpty) {
      throw Exception('Unable to obtain your Firebase authentication token.');
    }
    return token;
  }

  static Uri _uri(String path, [Map<String, String>? query]) {
    final base = _apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base$path').replace(queryParameters: query);
  }

  static Map<String, dynamic> _decode(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // The message below handles non-JSON responses.
    }
    throw Exception(
      'The GiftPay backend returned an invalid response (${response.statusCode}).',
    );
  }

  static Future<Map<String, dynamic>> _get(
    String path, [Map<String, String>? query]
  ) async {
    final token = await _token();
    final response = await http.get(
      _uri(path, query),
      headers: {
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
      },
    );
    return _checked(response);
  }

  static Future<Map<String, dynamic>> _patch(
    String path,
    Map<String, dynamic> body,
  ) async {
    final token = await _token();
    final response = await http.patch(
      _uri(path),
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    );
    return _checked(response);
  }

  static Map<String, dynamic> _checked(http.Response response) {
    final payload = _decode(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        payload['status'] != true) {
      throw Exception(
        (payload['message'] ??
                'Marketplace administration request failed (${response.statusCode}).')
            .toString(),
      );
    }
    return payload;
  }

  static Future<Map<String, dynamic>> overview() async {
    return _get('/api/marketplace/admin/overview');
  }

  static Future<List<Map<String, dynamic>>> products({
    String status = 'all',
  }) async {
    final payload = await _get(
      '/api/marketplace/admin/products',
      {'status': status, 'limit': '150'},
    );
    final rows = payload['products'];
    if (rows is! List) return <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  static Future<List<Map<String, dynamic>>> stores({
    String status = 'all',
  }) async {
    final payload = await _get(
      '/api/marketplace/admin/stores',
      {'status': status, 'limit': '150'},
    );
    final rows = payload['stores'];
    if (rows is! List) return <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  static Future<List<Map<String, dynamic>>> orders({
    String status = 'all',
  }) async {
    final payload = await _get(
      '/api/marketplace/admin/orders',
      {'status': status, 'limit': '150'},
    );
    final rows = payload['orders'];
    if (rows is! List) return <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  static Future<String> moderateProduct({
    required String productId,
    required String source,
    required String action,
    required String reason,
  }) async {
    final payload = await _patch(
      '/api/marketplace/admin/products/${Uri.encodeComponent(productId)}/moderation',
      {
        'source': source,
        'action': action,
        'reason': reason,
      },
    );
    return (payload['message'] ?? 'Product moderation updated.').toString();
  }

  static Future<String> moderateStore({
    required String storeId,
    required String recordType,
    required String action,
    required String reason,
  }) async {
    final payload = await _patch(
      '/api/marketplace/admin/stores/${Uri.encodeComponent(storeId)}/moderation',
      {
        'recordType': recordType,
        'action': action,
        'reason': reason,
      },
    );
    return (payload['message'] ?? 'Storefront moderation updated.').toString();
  }
}
