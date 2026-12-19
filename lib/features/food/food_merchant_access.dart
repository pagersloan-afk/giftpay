import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';

/// GiftPay merchant identity with independently reviewed category storefronts.
/// The old food endpoint remains the compatibility bridge for the Food module.
class FoodMerchantAccess {
  const FoodMerchantAccess._();

  static String applicationStatus = 'unknown';
  static String businessCategory = 'food';
  static String sellerType = 'business';
  static Map<String, dynamic> sellerProfile = {};
  static List<Map<String, dynamic>> storefronts = [];
  static Map<String, dynamic> selectedStorefront = {};

  static String get storefrontId => '${selectedStorefront['id'] ?? sellerProfile['storefrontId'] ?? ''}';

  static void selectStorefront(Map<String, dynamic> store) {
    selectedStorefront = Map<String, dynamic>.from(store);
    businessCategory = '${store['category'] ?? 'food'}';
    sellerProfile = {
      ...sellerProfile,
      ...store,
      'storeName': '${store['storeName'] ?? 'My GiftPay Store'}',
      'businessCategory': businessCategory,
      'storefrontId': '${store['id'] ?? ''}',
    };
  }

  static Future<bool> check() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      debugPrint('[GiftPay Marketplace diagnostic] Seller access: no signed-in Firebase user.');
      debugPrint('[GiftPay Marketplace access] DENIED: no Firebase user is signed in.');
      applicationStatus = 'not_applied';
      sellerProfile = {};
      storefronts = [];
      selectedStorefront = {};
      return false;
    }
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw Exception('Unable to authenticate this account.');
    final accessUri = Uri.parse(ApiConfig.api('/api/food/merchant/access'));
    debugPrint('[GiftPay Marketplace diagnostic] Seller access request: '
        '${accessUri.scheme}://${accessUri.host}${accessUri.path}; tokenAvailable=true.');
    final response = await http.get(
      accessUri,
      headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
    );
    dynamic body;
    try { body = jsonDecode(response.body); } catch (_) { throw Exception('Seller access endpoint returned invalid JSON.'); }
    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map) {
      throw Exception(body is Map ? '${body['message'] ?? 'Request failed.'}' : 'Request failed.');
    }
    debugPrint('[GiftPay Marketplace diagnostic] Seller access response: '
        'HTTP ${response.statusCode}; keys=${body.keys.toList()}; '
        'hasAccess=${body['hasAccess']}; isSeller=${body['isSeller']}; '
        'isMerchant=${body['isMerchant']}; applicationStatus=${body['applicationStatus']}; '
        'storefrontCount=${body['storefronts'] is List ? (body['storefronts'] as List).length : 0}.');
    applicationStatus = '${body['applicationStatus'] ?? 'not_applied'}';
    sellerProfile = body['sellerProfile'] is Map ? Map<String, dynamic>.from(body['sellerProfile'] as Map) : {};
    selectedStorefront = {};
    storefronts = body['storefronts'] is List
        ? (body['storefronts'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : [];
    sellerType = '${sellerProfile['sellerType'] ?? 'business'}';
    final approved = storefronts.where((s) => s['status'] == 'approved' && s['isActive'] != false).toList();
    final chosen = approved.isNotEmpty ? approved.first : (storefronts.isNotEmpty ? storefronts.first : null);
    if (chosen != null) selectStorefront(chosen);
    businessCategory = '${selectedStorefront['category'] ?? sellerProfile['businessCategory'] ?? 'food'}';
    final allowed = body['isSeller'] == true || body['isMerchant'] == true || approved.isNotEmpty;
    debugPrint('[GiftPay Marketplace diagnostic] Seller access decision: '
        'allowed=$allowed; approvedStorefronts=${approved.length}; '
        'selectedCategory=$businessCategory; '
        'selectedIdType=${storefrontId.startsWith('legacy_') ? 'legacy' : storefrontId.isEmpty ? 'missing' : 'storefront'}.');
    return allowed;
  }

  static Future<String> apply({
    required String legalOwnerName,
    required String sellerType,
    required String businessType,
    required String registrationType,
    required String registrationNumber,
    required String phone,
    required String businessEmail,
    required String address,
    required List<Map<String, String>> storefronts,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in first.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw Exception('Unable to authenticate this account.');
    final response = await http.post(
      Uri.parse(ApiConfig.api('/api/food/merchant/apply')),
      headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json', 'Content-Type': 'application/json'},
      body: jsonEncode({
        'legalOwnerName': legalOwnerName.trim(), 'sellerType': sellerType,
        'businessType': businessType, 'registrationType': registrationType,
        'registrationNumber': registrationNumber.trim(), 'phone': phone.trim(),
        'businessEmail': businessEmail.trim(), 'address': address.trim(),
        'storefronts': storefronts.map((s) => {
          'category': s['category'], 'storeName': s['storeName'],
          'regulatoryPermitNumber': s['regulatoryPermitNumber'] ?? '',
          'description': s['description'] ?? '',
        }).toList(),
      }),
    );
    dynamic body;
    try { body = jsonDecode(response.body); } catch (_) { throw Exception('Seller application API returned invalid JSON.'); }
    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
      throw Exception(body is Map ? '${body['message'] ?? 'Unable to submit application.'}' : 'Unable to submit application.');
    }
    applicationStatus = '${body['applicationStatus'] ?? 'pending'}';
    return '${body['message'] ?? 'Storefront applications submitted for review.'}';
  }
}
