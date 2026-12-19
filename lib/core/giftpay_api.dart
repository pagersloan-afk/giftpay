import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:utilityhub/config/api.dart';

class GiftPayAPI {
  static final String baseUrl = ApiConfig.baseUrl;

  static Future<dynamic> get(String path) async {
    final uri = Uri.parse("$baseUrl$path");
    final res = await http.get(uri);

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body);
    }

    throw Exception("GET request failed: ${res.statusCode}");
  }

  static Future<dynamic> post(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse("$baseUrl$path");
    final res = await http.post(
      uri,
      headers: {"Content-Type": "application/json"},
      body: jsonEncode(body),
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body);
    }

    throw Exception("POST request failed: ${res.statusCode}");
  }
  static Future<dynamic> postAuthenticated(
    String path,
    Map<String, dynamic> body,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception("Please sign in again.");
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw Exception("Authentication token unavailable. Please sign in again.");
    }

    final uri = Uri.parse("$baseUrl$path");
    final res = await http.post(
      uri,
      headers: {
        "Content-Type": "application/json",
        "Authorization": "Bearer $token",
      },
      body: jsonEncode(body),
    );

    dynamic decoded;
    try {
      decoded = jsonDecode(res.body);
    } catch (_) {
      decoded = null;
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }

    final message = decoded is Map
        ? (decoded["message"] ?? decoded["error"] ?? "Payment request failed")
        : "Payment request failed (${res.statusCode})";
    throw Exception(message.toString());
  }

}
