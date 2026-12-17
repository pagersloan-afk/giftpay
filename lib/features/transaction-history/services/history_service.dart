import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';

class HistoryService {
  static Future<List<dynamic>> fetchHistory(String userId) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid != userId) return [];
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return [];

      final url = Uri.parse(ApiConfig.api("/transaction-history"));
      final response = await http.get(
        url,
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 12));
      final data = jsonDecode(response.body);

      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          data is Map &&
          data["status"] == true &&
          data["data"] is List) {
        return List<dynamic>.from(data["data"] as List);
      }
      return [];
    } catch (_) {
      return [];
    }
  }
}
