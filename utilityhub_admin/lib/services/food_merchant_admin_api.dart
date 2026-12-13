import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Override for production deployments:
/// flutter run -d chrome --dart-define=API_BASE_URL=https://api.example.com
const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://localhost:4000',
);

class FoodMerchantReviewResult {
  final String message;
  final bool? emailSent;

  const FoodMerchantReviewResult({
    required this.message,
    this.emailSent,
  });
}

class FoodMerchantAdminApi {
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

  static Uri _uri(String path) {
    final base = _apiBaseUrl.replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base$path');
  }

  static Map<String, dynamic> _decode(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // Report a useful HTTP error below for non-JSON responses.
    }
    throw Exception('The GiftPay backend returned an invalid response (${response.statusCode}).');
  }

  static Future<List<Map<String, dynamic>>> listApplications({
    String status = 'pending',
  }) async {
    final token = await _token();
    final uri = _uri('/api/food-admin/merchant-applications').replace(
      queryParameters: {'status': status, 'limit': '250'},
    );
    final response = await http.get(uri, headers: {
      'Accept': 'application/json',
      'Authorization': 'Bearer $token',
    });
    final payload = _decode(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        payload['status'] != true) {
      throw Exception(
        (payload['message'] ?? 'Unable to load storefront applications (${response.statusCode}).').toString(),
      );
    }
    final rows = payload['applications'];
    if (rows is! List) return <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  static Future<FoodMerchantReviewResult> reviewCategoryApplication({
    required String applicationId,
    required String decision,
    required bool registrationChecked,
    required bool categoryPermitChecked,
    required String notes,
    bool legacyFoodMerchant = false,
  }) async {
    final token = await _token();
    final uri = legacyFoodMerchant
        ? _uri('/api/food-admin/merchant/${Uri.encodeComponent(applicationId)}/review')
        : _uri('/api/food-admin/merchant-applications/${Uri.encodeComponent(applicationId)}/review');
    final response = await http.post(
      uri,
      headers: {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'decision': decision,
        'registrationChecked': registrationChecked,
        'categoryPermitChecked': categoryPermitChecked,
        'notes': notes,
      }),
    );
    final payload = _decode(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        payload['status'] != true) {
      throw Exception(
        (payload['message'] ?? 'Review request failed (${response.statusCode}).').toString(),
      );
    }
    return FoodMerchantReviewResult(
      message: (payload['message'] ?? 'Review completed.').toString(),
      emailSent: payload['emailSent'] is bool ? payload['emailSent'] as bool : null,
    );
  }
}
