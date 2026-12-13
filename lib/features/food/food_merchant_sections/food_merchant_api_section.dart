part of '../food_merchant_screen.dart';

extension _FoodMerchantApiSection on _FoodMerchantScreenState {
  Uri _uri(String path) => Uri.parse(ApiConfig.api(path));

  Future<String> _token() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null)
      throw Exception('Please sign in with the merchant account.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty)
      throw Exception('Your session expired. Sign in again.');
    return token;
  }

  Future<Map<String, String>> _headers() async => {
    'Authorization': 'Bearer ${await _token()}',
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  Map<String, dynamic> _decode(http.Response response) {
    dynamic body;
    try {
      body = jsonDecode(response.body);
    } catch (_) {
      throw Exception('Invalid server response (${response.statusCode}).');
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        (body is Map && body['status'] == false)) {
      throw Exception(
        body is Map
            ? '${body['message'] ?? 'Request failed.'}'
            : 'Request failed.',
      );
    }
    if (body is! Map<String, dynamic>)
      throw Exception('Unexpected server response.');
    return body;
  }

  String _error(Object e) => e.toString().replaceFirst('Exception: ', '');

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1B2635),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  String _money(dynamic value) {
    final fixed = (num.tryParse('$value') ?? 0).toStringAsFixed(2);
    final parts = fixed.split('.');
    final whole = parts[0].replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (match) => ',',
    );
    return '₦$whole.${parts[1]}';
  }

  Future<void> _loadMenu() async {
    if (mounted)
      setState(() {
        _loadingMenu = true;
        _menuError = null;
      });
    try {
      final res = await http.get(
        _uri('/api/food/merchant/menu'),
        headers: await _headers(),
      );
      final raw = _decode(res)['items'];
      if (raw is! List) throw Exception('Menu response has no items list.');
      if (!mounted) return;
      setState(() {
        _menu = raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loadingMenu = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _menuError = _error(e);
          _loadingMenu = false;
        });
    }
  }

  Future<void> _loadOrders() async {
    if (mounted) setState(() { _loadingOrders = true; _ordersError = null; });
    try {
      final headers = await _headers();
      final accessResponse = await http.get(_uri('/api/food/merchant/access'), headers: headers);
      final access = _decode(accessResponse);
      final stores = access['storefronts'] is List ? access['storefronts'] as List : const [];
      final foodStore = stores.whereType<Map>().cast<Map>().firstWhere(
        (store) => store['category'] == 'food' && store['status'] == 'approved',
        orElse: () => <String, dynamic>{},
      );
      final sellerProfile = access['sellerProfile'] is Map ? access['sellerProfile'] as Map : const {};
      final storefrontId = '${foodStore['id'] ?? sellerProfile['storefrontId'] ?? ''}';
      final marketplacePath = storefrontId.isNotEmpty
          ? '/api/marketplace/seller/orders?storefrontId=${Uri.encodeQueryComponent(storefrontId)}'
          : '/api/marketplace/seller/orders';
      final responses = await Future.wait([
        http.get(_uri('/api/food/merchant/orders'), headers: headers),
        http.get(_uri(marketplacePath), headers: headers),
      ]);
      final legacyRaw = _decode(responses[0])['orders'];
      final marketplaceRaw = _decode(responses[1])['orders'];
      if (legacyRaw is! List || marketplaceRaw is! List) throw Exception('Order response has no orders list.');
      final combined = <Map<String, dynamic>>[
        ...marketplaceRaw.whereType<Map>().where((e) => '${e['category'] ?? ''}' == 'food' || (e['items'] is List && (e['items'] as List).any((item) => item is Map && item['source'] == 'food'))).map((e) => {...Map<String, dynamic>.from(e), '_marketplaceOrder': true}),
        ...legacyRaw.whereType<Map>().map((e) => {...Map<String, dynamic>.from(e), '_legacyFoodOrder': true}),
      ];
      int stamp(dynamic value) {
        if (value is num) return value.toInt();
        if (value is Map && value['_seconds'] is num) return (value['_seconds'] as num).toInt() * 1000;
        return DateTime.tryParse('$value')?.millisecondsSinceEpoch ?? 0;
      }
      combined.sort((a, b) => stamp(b['createdAt']).compareTo(stamp(a['createdAt'])));
      if (!mounted) return;
      setState(() { _orders = combined; _loadingOrders = false; });
    } catch (e) {
      if (mounted) setState(() { _ordersError = _error(e); _loadingOrders = false; });
    }
  }

  Future<void> _loadRestaurantSettings() async {
    if (mounted)
      setState(() {
        _loadingSettings = true;
        _settingsError = null;
      });
    try {
      final res = await http.get(
        _uri('/api/food/merchant/settings'),
        headers: await _headers(),
      );
      final raw = _decode(res)['settings'];
      if (raw is! Map) throw Exception('Settings response is invalid.');
      if (!mounted) return;
      setState(() {
        _restaurantSettings = Map<String, dynamic>.from(raw);
        _loadingSettings = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _settingsError = _error(e);
          _loadingSettings = false;
        });
    }
  }
}


extension _FoodMerchantPayoutApi on _FoodMerchantScreenState {
  Future<List<Map<String, String>>> _loadFoodPayoutBanks() async {
    final response = await http.get(
      _uri('/api/food/merchant/payout-banks'),
      headers: await _headers(),
    );
    final raw = _decode(response)['data'];
    if (raw is! List) throw Exception('Flutterwave bank list is unavailable.');
    return raw.whereType<Map>().map((e) => {
      'name': '${e['name'] ?? ''}',
      'code': '${e['code'] ?? ''}',
    }).where((e) => e['name']!.isNotEmpty && e['code']!.isNotEmpty).toList();
  }
}
