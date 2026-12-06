import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';

/// Keeps the existing food merchant endpoint and collection as the migration
/// bridge while exposing the generalized GiftPay seller profile.
class FoodMerchantAccess {
  const FoodMerchantAccess._();

  static String applicationStatus = 'unknown';
  static String businessCategory = 'food';
  static String sellerType = 'business';
  static Map<String, dynamic> sellerProfile = {};

  static Future<bool> check() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      debugPrint('[GiftPay Marketplace access] DENIED: no Firebase user is signed in.');
      applicationStatus = 'not_applied';
      sellerProfile = {};
      return false;
    }

    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw Exception('Unable to authenticate this account.');
    }

    final response = await http.get(
      Uri.parse(ApiConfig.api('/api/food/merchant/access')),
      headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
    );

    dynamic body;
    try {
      body = jsonDecode(response.body);
    } catch (_) {
      throw Exception('Seller access endpoint returned invalid JSON.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map) {
      final message = body is Map ? '${body['message'] ?? 'Request failed.'}' : 'Request failed.';
      throw Exception('Seller access API HTTP ${response.statusCode}: $message');
    }

    applicationStatus = '${body['applicationStatus'] ?? (body['isMerchant'] == true ? 'approved' : 'not_applied')}';
    sellerProfile = body['sellerProfile'] is Map
        ? Map<String, dynamic>.from(body['sellerProfile'] as Map)
        : {};
    businessCategory = '${sellerProfile['businessCategory'] ?? 'food'}';
    sellerType = '${sellerProfile['sellerType'] ?? 'business'}';
    return body['isSeller'] == true || body['isMerchant'] == true;
  }

  static Future<String> apply({
    required String legalOwnerName,
    required String businessName,
    required String businessCategory,
    required String sellerType,
    required String businessType,
    required String registrationType,
    required String registrationNumber,
    required String phone,
    required String businessEmail,
    required String address,
    required String regulatoryPermitNumber,
    required String description,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in first.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw Exception('Unable to authenticate this account.');

    final response = await http.post(
      Uri.parse(ApiConfig.api('/api/food/merchant/apply')),
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'legalOwnerName': legalOwnerName.trim(),
        'businessName': businessName.trim(),
        'restaurantName': businessName.trim(), // legacy compatibility
        'businessCategory': businessCategory,
        'sellerType': sellerType,
        'businessType': businessType,
        'registrationType': registrationType,
        'registrationNumber': registrationNumber.trim(),
        'phone': phone.trim(),
        'businessEmail': businessEmail.trim(),
        'address': address.trim(),
        'regulatoryPermitNumber': regulatoryPermitNumber.trim(),
        'foodSafetyPermitNumber': businessCategory == 'food' ? regulatoryPermitNumber.trim() : '',
        'description': description.trim(),
      }),
    );

    dynamic body;
    try {
      body = jsonDecode(response.body);
    } catch (_) {
      throw Exception('Seller application API returned invalid JSON.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
      throw Exception(body is Map ? '${body['message'] ?? 'Unable to submit application.'}' : 'Unable to submit application.');
    }
    applicationStatus = '${body['applicationStatus'] ?? 'pending'}';
    return '${body['message'] ?? 'Seller application submitted for review.'}';
  }
}
