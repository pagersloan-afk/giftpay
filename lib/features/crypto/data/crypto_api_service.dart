import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';

/// GiftPay crypto endpoints: market data, internal ledger, trades, receive-address
/// preview, and PIN-authorized crypto withdrawals.
class CryptoApiService {
  static Future<Map<String, String>> _headers() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in to use GiftPay Crypto.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw Exception('Your session has expired. Please sign in again.');
    return {'Authorization': 'Bearer $token', 'Accept': 'application/json', 'Content-Type': 'application/json'};
  }
  static Future<dynamic> _request(String method, String path, {Map<String, dynamic>? body}) async {
    final uri = Uri.parse(ApiConfig.apiRoute('/crypto$path'));
    final headers = await _headers();
    late http.Response response;
    if (method == 'POST') response = await http.post(uri, headers: headers, body: jsonEncode(body ?? {}));
    else response = await http.get(uri, headers: headers);
    dynamic decoded;
    try { decoded = jsonDecode(response.body); } catch (_) { throw Exception('Invalid response from GiftPay Crypto.'); }
    if (response.statusCode < 200 || response.statusCode >= 300 || decoded is! Map || decoded['status'] != true) {
      final message = decoded is Map ? (decoded['message'] ?? decoded['code'] ?? 'Crypto request failed.').toString() : 'Crypto request failed.';
      throw Exception(message);
    }
    return decoded['data'];
  }
  static Future<dynamic> _get(String path) => _request('GET', path);
  static Future<dynamic> _post(String path, Map<String, dynamic> body) => _request('POST', path, body: body);

  static Future<dynamic> getMyCustomerProfile() => _get('/customer/me');
  static Future<dynamic> createMyCustomerProfile(Map<String, dynamic> profile) => _post('/customer/me', profile);
  static Future<dynamic> getCustomerStatus() => _get('/customer/status');
  static Future<dynamic> getCurrencies() => _get('/currencies');
  static Future<dynamic> getPairs() => _get('/pairs');
  static Future<dynamic> getWallets() => _get('/wallet');
  static Future<dynamic> getWallet(String asset) => _get('/wallet/${Uri.encodeComponent(asset)}');
  static Future<dynamic> getLedgerHistory({int limit = 30}) => _get('/ledger/history?limit=$limit');
  static Future<dynamic> getTradeHistory({int limit = 30}) => _get('/history?limit=$limit');

  static Future<dynamic> getReceiveAddress(String asset) => _get('/receive/${Uri.encodeComponent(asset)}');
  static Future<dynamic> getWithdrawalNetworks(String asset) => _get('/send/networks/${Uri.encodeComponent(asset)}');
  static Future<dynamic> createSendQuote({required String asset, required String amount, required String network, required String address, String memo = '', required String requestId}) => _post('/send/quote', {'asset':asset,'amount':amount,'network':network,'address':address,'memo':memo,'requestId':requestId});
  static Future<dynamic> submitSend({required String quoteId, required String requestId, required String transactionPin}) => _post('/send', {'quoteId':quoteId,'requestId':requestId,'transactionPin':transactionPin});
  static Future<dynamic> getSendStatus(String requestId) => _get('/send/${Uri.encodeComponent(requestId)}');
  static Future<dynamic> requerySend(String requestId) => _post('/send/${Uri.encodeComponent(requestId)}/requery', {});

  static Future<dynamic> createBuyQuote({required String asset, required String amount, required String requestId}) => _post('/quote/buy', {'asset':asset,'amount':amount,'requestId':requestId});
  static Future<dynamic> createSellQuote({required String asset, required String amount, required String requestId}) => _post('/quote/sell', {'asset':asset,'amount':amount,'requestId':requestId});
  static Future<dynamic> executeBuy({required String quoteId, required String requestId, required String transactionPin}) => _post('/buy', {'quoteId':quoteId,'requestId':requestId,'transactionPin':transactionPin});
  static Future<dynamic> executeSell({required String quoteId, required String requestId, required String transactionPin}) => _post('/sell', {'quoteId':quoteId,'requestId':requestId,'transactionPin':transactionPin});
  static Future<dynamic> getTrade(String reference) => _get('/trades/${Uri.encodeComponent(reference)}');
  static Future<dynamic> requeryTrade(String reference) => _post('/trades/${Uri.encodeComponent(reference)}/requery', {});
}
