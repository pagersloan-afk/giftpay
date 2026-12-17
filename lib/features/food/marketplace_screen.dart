import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/widgets/giftpay_background.dart';
import 'package:utilityhub/features/food/food_merchant_launcher.dart';
import 'package:utilityhub/features/food/food_ordering_screen.dart';
import 'package:utilityhub/features/food/marketplace_customer_orders_screen.dart';
import 'package:utilityhub/features/food/marketplace_product_detail_screen.dart';
import 'package:utilityhub/features/food/marketplace_storefront_screen.dart';
import 'package:utilityhub/features/food/marketplace_formatters.dart';
import 'package:utilityhub/features/wallet/transfer/wigets/pin_entry_dialog.dart';

class MarketplaceScreen extends StatefulWidget {
  final List<Map<String, dynamic>> initialFoodItems;
  final String initialDeliveryAddress;
  final String initialPhone;
  final String initialNotes;
  final VoidCallback? onCheckoutComplete;

  const MarketplaceScreen({
    super.key,
    this.initialFoodItems = const [],
    this.initialDeliveryAddress = '',
    this.initialPhone = '',
    this.initialNotes = '',
    this.onCheckoutComplete,
  });

  @override
  State<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends State<MarketplaceScreen> {
  static const _navy = Color(0xFF0F172A);
  static const _blue = Color(0xFF2563EB);
  static const _cyan = Color(0xFF67E8F9);
  static const _muted = Color(0xFF94A3B8);

  final _search = TextEditingController();
  List<Map<String, dynamic>> _categories = [];
  List<Map<String, dynamic>> _products = [];
  final Map<String, Map<String, dynamic>> _cart = {};
  String _selectedCategory = '';
  bool _loading = true;
  String? _error;
  bool _checkoutBusy = false;
  String? _pendingCheckoutKey;
  String? _checkoutFailureMessage;
  String? _lastCheckoutId;

  Uri _uri(String path) => Uri.parse(ApiConfig.api(path));

  @override
  void initState() {
    super.initState();
    for (final item in widget.initialFoodItems) {
      final product = Map<String, dynamic>.from(item);
      final id = '${product['id'] ?? product['foodMenuItemId'] ?? ''}';
      final quantity = (product['initialQuantity'] as num?)?.toInt() ?? 1;
      if (id.isNotEmpty) {
        product['source'] = 'food';
        product['isFoodMenuItem'] = true;
        _cart['food:$id'] = {'product': product, 'quantity': quantity.clamp(1, 50).toInt()};
      }
    }
    _loadCategories();
    _loadProducts();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    try {
      final response = await http.get(_uri('/api/marketplace/categories'));
      final body = jsonDecode(response.body);
      if (body is Map && body['status'] == true && body['categories'] is List && mounted) {
        setState(() => _categories = (body['categories'] as List)
            .whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } catch (_) {}
  }

  Future<void> _loadProducts() async {
    setState(() { _loading = true; _error = null; });
    try {
      final params = <String, String>{'limit': '60'};
      if (_selectedCategory.isNotEmpty) params['category'] = _selectedCategory;
      if (_search.text.trim().isNotEmpty) params['search'] = _search.text.trim();
      final uri = _uri('/api/marketplace/products').replace(queryParameters: params);
      final response = await http.get(uri);
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        throw Exception(body is Map ? body['message'] ?? 'Unable to load marketplace' : 'Unable to load marketplace');
      }
      final rows = body['products'];
      if (!mounted) return;
      setState(() => _products = rows is List
          ? rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : []);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _addToCart(Map<String, dynamic> product, {int quantity = 1}) {
    final id = '${product['id'] ?? ''}';
    if (id.isEmpty) return;
    final source = product['source'] == 'food' || product['isFoodMenuItem'] == true ? 'food' : 'marketplace';
    final cartKey = '$source:$id';
    final requested = quantity.clamp(1, 50).toInt();
    setState(() {
      final existing = _cart[cartKey];
      if (existing == null) {
        _cart[cartKey] = {'product': Map<String, dynamic>.from(product), 'quantity': requested};
      } else {
        existing['quantity'] = ((existing['quantity'] as int) + requested).clamp(1, 50).toInt();
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to your shopping cart')));
  }

  Future<void> _openProductStorefront(Map<String, dynamic> product) async {
    final storefrontId = '${product['storefrontId'] ?? ''}'.trim();
    final merchantUid = '${product['merchantUid'] ?? ''}'.trim();
    final storeId = storefrontId.isNotEmpty && !storefrontId.startsWith('legacy_')
        ? storefrontId
        : merchantUid;
    if (storeId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Store information is unavailable for this listing.')),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MarketplaceStorefrontScreen(
          storeId: storeId,
          onAddToCart: (item, quantity) => _addToCart(item, quantity: quantity),
          onOpenCart: _showCart,
        ),
      ),
    );
  }

  void _openMarketplaceProduct(Map<String, dynamic> product) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MarketplaceProductDetailScreen(
        product: product,
        onAddToCart: (item, quantity) => _addToCart(item, quantity: quantity),
        onOpenCart: _showCart,
      ),
    ));
  }

  double get _cartTotal => _cart.values.fold<double>(0, (sum, item) {
    final p = item['product'] as Map<String, dynamic>;
    return sum + (double.tryParse('${p['price']}') ?? 0) * (item['quantity'] as int);
  });

  Future<String> _authToken() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in to checkout.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw Exception('Your session expired. Please sign in again.');
    return token;
  }

  Future<void> _showCart() async {
    final address = TextEditingController(text: widget.initialDeliveryAddress);
    final phone = TextEditingController(text: widget.initialPhone);
    final notes = TextEditingController(text: widget.initialNotes);
    bool paid = false;
    try {
      paid = await showModalBottomSheet<bool>(
        context: context, isScrollControlled: true, backgroundColor: const Color(0xFF101827),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        builder: (sheetContext) => StatefulBuilder(builder: (context, refresh) {
          final entries = _cart.entries.toList();
          final total = _cartTotal;
          return Padding(
            padding: EdgeInsets.fromLTRB(18, 18, 18, MediaQuery.of(context).viewInsets.bottom + 22),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .82),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [const Expanded(child: Text('Your shopping cart', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900))), IconButton(onPressed: () => Navigator.pop(sheetContext, false), icon: const Icon(Icons.close, color: Colors.white))]),
                if (entries.isEmpty) const Padding(padding: EdgeInsets.all(28), child: Center(child: Text('Your cart is empty.', style: TextStyle(color: _muted))))
                else Flexible(child: ListView(shrinkWrap: true, children: [
                  for (final entry in entries)
                    ListTile(contentPadding: EdgeInsets.zero, title: Text('${entry.value['product']['name']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)), subtitle: Text('${formatMarketplaceNgn(entry.value['product']['price'])} each', style: const TextStyle(color: _muted)), trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(onPressed: () { setState(() { final q = entry.value['quantity'] as int; if (q <= 1) { _cart.remove(entry.key); } else { entry.value['quantity'] = q - 1; } }); refresh(() {}); }, icon: const Icon(Icons.remove_circle_outline, color: Colors.white)), Text('${entry.value['quantity']}', style: const TextStyle(color: Colors.white)), IconButton(onPressed: () { setState(() { final q = entry.value['quantity'] as int; if (q < 50) entry.value['quantity'] = q + 1; }); refresh(() {}); }, icon: const Icon(Icons.add_circle_outline, color: _cyan))])),
                ])),
                const Divider(color: Colors.white24),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Subtotal', style: TextStyle(color: Colors.white70)), Text(formatMarketplaceNgn(total), style: const TextStyle(color: _cyan, fontWeight: FontWeight.w900, fontSize: 18))]),
                const SizedBox(height: 4), const Text('Applicable food delivery fees are added by GiftPay at checkout.', style: TextStyle(color: _muted, fontSize: 11)),
                const SizedBox(height: 12),
                TextField(controller: address, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Delivery address', labelStyle: TextStyle(color: _muted), enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)))),
                TextField(controller: phone, keyboardType: TextInputType.phone, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Contact phone', labelStyle: TextStyle(color: _muted), enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)))),
                TextField(controller: notes, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Order notes (optional)', labelStyle: TextStyle(color: _muted), enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)))),
                const SizedBox(height: 16),
                SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: entries.isEmpty || _checkoutBusy ? null : () async {
                    if (address.text.trim().length < 5 || phone.text.trim().length < 7) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a valid delivery address and phone number.')));
                      return;
                    }
                    final result = await _openPinAndPay(address.text.trim(), phone.text.trim(), notes.text.trim());
                    if (result && sheetContext.mounted) Navigator.pop(sheetContext, true);
                  },
                  icon: const Icon(Icons.lock_outline),
                  label: Text(_checkoutBusy ? 'Processing secure payment…' : 'Pay from GiftPay wallet'),
                )),
              ]),
            ),
          );
        }),
      ) ?? false;
    } finally {
      address.dispose();
      phone.dispose();
      notes.dispose();
    }
    if (paid && mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF111B29),
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          icon: const Icon(Icons.check_circle, color: Color(0xFF43D9A3), size: 48),
          title: const Text('Order successful', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
          content: Text('Your order ${_lastCheckoutId ?? ''} has been placed. Your payment is reserved while the sellers process your items.', style: const TextStyle(color: Colors.white70)),
          actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('OK'))],
        ),
      );
    }
  }

  Future<PinVerificationResult> _verifyMarketplacePin(String pin) async {
    try {
      final response = await http.post(
        _uri('/api/transaction-pin/verify'),
        headers: {
          'Authorization': 'Bearer ${await _authToken()}',
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({'transactionPin': pin}),
      ).timeout(const Duration(seconds: 20));
      final body = jsonDecode(response.body);
      if (response.statusCode >= 200 && response.statusCode < 300 && body is Map && body['status'] == true) {
        return const PinVerificationResult(status: PinVerificationStatus.success);
      }
      final code = '${body is Map ? body['code'] ?? '' : ''}';
      final message = '${body is Map ? body['message'] ?? 'PIN verification failed.' : 'PIN verification failed.'}';
      if (code == 'PIN_LOCKED') {
        final raw = body is Map ? body['lockedUntil'] : null;
        DateTime? lockedUntil;
        if (raw is num) lockedUntil = DateTime.fromMillisecondsSinceEpoch(raw.toInt());
        if (raw is String) lockedUntil = DateTime.tryParse(raw);
        return PinVerificationResult(status: PinVerificationStatus.locked, message: message, lockedUntil: lockedUntil);
      }
      if (code == 'PIN_NOT_SET') return PinVerificationResult(status: PinVerificationStatus.pinNotSet, message: message);
      if (code == 'AUTH_REQUIRED') return PinVerificationResult(status: PinVerificationStatus.authRequired, message: message);
      if (code == 'PIN_INVALID' || code == 'PIN_REQUIRED') return PinVerificationResult(status: PinVerificationStatus.invalid, message: message);
      return PinVerificationResult(status: PinVerificationStatus.error, message: message);
    } catch (error) {
      debugPrint('[GiftPay Marketplace] PIN verification request failed: $error');
      return PinVerificationResult(
        status: PinVerificationStatus.error,
        message: 'Unable to verify your PIN right now. Please check your connection and try again.',
      );
    }
  }

  Future<bool> _openPinAndPay(String address, String phone, String notes) async {
    if (_cart.isEmpty || _checkoutBusy) return false;
    try {
      await _authToken();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return false;
    }

    // Follow the same PIN-dialog sequence used by the working electricity flow:
    // verify the entered PIN first, then submit the payment with that PIN.
    String enteredPin = '';
    final pinResult = await showDialog<PinVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinEntryDialog(
        onCompleted: (pin) async {
          enteredPin = pin;
          return _verifyMarketplacePin(pin);
        },
        onChangeMethod: () {},
        processingTitle: 'Authorising your marketplace order',
        processingMessage: 'Please wait while GiftPay securely verifies your PIN and reserves your payment. This is a marketplace purchase, not a bank transfer.',
        processingFooter: 'Marketplace payment authorisation',
      ),
    );
    if (!mounted || pinResult == null || !pinResult.isSuccess || !RegExp(r'^\d{4}$').hasMatch(enteredPin)) return false;

    return _submitCheckout(address, phone, notes, transactionPin: enteredPin);
  }

  Future<bool> _submitCheckout(
    String address,
    String phone,
    String notes, {
    required String transactionPin,
  }) async {
    if (_cart.isEmpty || _checkoutBusy) return false;
    setState(() => _checkoutBusy = true);
    final items = _cart.entries.map((e) {
      final product = e.value['product'] as Map<String, dynamic>;
      return {
        'productId': '${product['id'] ?? e.key}',
        'quantity': e.value['quantity'],
        'source': product['source'] == 'food' || product['isFoodMenuItem'] == true ? 'food' : 'marketplace',
      };
    }).toList();
    try {
      // Match the working Food ordering flow: a timestamp-based idempotency
      // key is sufficient because the backend also scopes it to the customer.
      // Avoid Random.secure().nextInt(1 << 32), which can become nextInt(0)
      // on Flutter Web due to the 32-bit shift boundary.
      final key = _pendingCheckoutKey ??
          'mp_${DateTime.now().microsecondsSinceEpoch}';
      _pendingCheckoutKey = key;

      final response = await http.post(
        _uri('/api/marketplace/checkout'),
        headers: {'Authorization': 'Bearer ${await _authToken()}', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'items': items,
          'deliveryAddress': address,
          'phone': phone,
          'notes': notes,
          'idempotencyKey': key,
          'transactionPin': transactionPin,
        }),
      ).timeout(const Duration(seconds: 45));
      dynamic body;
      try {
        body = jsonDecode(response.body);
      } catch (_) {
        _checkoutFailureMessage = 'The checkout response could not be read. Check My Orders before retrying.';
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_checkoutFailureMessage!)));
        return false;
      }
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        final message = '${body is Map ? body['message'] ?? 'Checkout failed' : 'Checkout failed'}';
        _checkoutFailureMessage = message;
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
        return false;
      }
      if (!mounted) return false;
      setState(() {
        _cart.clear();
        _pendingCheckoutKey = null;
        _lastCheckoutId = '${body['checkout'] is Map ? body['checkout']['id'] ?? '' : body['checkoutId'] ?? ''}';
      });
      widget.onCheckoutComplete?.call();
      await _loadProducts();
      return true;
    } catch (e) {
      _checkoutFailureMessage = e.toString().replaceFirst('Exception: ', '');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Checkout could not be confirmed. Your cart is kept. ${_checkoutFailureMessage!}')));
      return false;
    } finally {
      if (mounted) setState(() => _checkoutBusy = false);
    }
  }

  IconData _categoryIcon(String id) {
    switch (id) {
      case 'food': return Icons.restaurant_outlined;
      case 'fashion': return Icons.checkroom_outlined;
      case 'groceries': return Icons.local_grocery_store_outlined;
      case 'electronics': return Icons.devices_outlined;
      case 'health_medical': return Icons.medical_services_outlined;
      case 'home_living': return Icons.chair_outlined;
      case 'beauty': return Icons.face_retouching_natural_outlined;
      case 'services': return Icons.handyman_outlined;
      case 'automobiles': return Icons.directions_car_filled_outlined;
      default: return Icons.storefront_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        title: const Text('GiftPay Marketplace', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          IconButton(onPressed: _showCart, icon: Badge(label: Text('${_cart.values.fold<int>(0, (n, item) => n + (item['quantity'] as int))}'), child: const Icon(Icons.shopping_cart_outlined)), tooltip: 'Shopping cart'),
          IconButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MarketplaceCustomerOrdersScreen())), icon: const Icon(Icons.receipt_long_outlined), tooltip: 'My orders'),
          IconButton(onPressed: () => openFoodMerchantDashboard(context), icon: const Icon(Icons.storefront_outlined), tooltip: 'Become a seller / Seller Center'),
        ],
      ),
      body: GiftPayBackground(
        child: RefreshIndicator(
          onRefresh: _loadProducts,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [Color(0xFF153A70), Color(0xFF101827)]),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('DISCOVER MORE ON GIFTPAY', style: TextStyle(color: _cyan, fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 1.1)),
                      const SizedBox(height: 7),
                      const Text('Shop products, discover stores.', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 5),
                      const Text('Explore local sellers, everyday essentials and vehicle listings.', style: TextStyle(color: _muted)),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _search,
                        onSubmitted: (_) => _loadProducts(),
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'Search products, brands, stores or cars',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: IconButton(onPressed: _loadProducts, icon: const Icon(Icons.arrow_forward)),
                          filled: true,
                          fillColor: Colors.white,
                          hintStyle: const TextStyle(color: Colors.black54),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 112,
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    scrollDirection: Axis.horizontal,
                    children: [
                      _categoryTile('', 'All', Icons.apps),
                      for (final category in _categories)
                        _categoryTile('${category['id']}', '${category['name']}', _categoryIcon('${category['id']}')),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(children: [
                    Expanded(child: Text(_selectedCategory.isEmpty ? 'Discover products' : _categories.firstWhere((c) => c['id'] == _selectedCategory, orElse: () => {'name': 'Products'})['name'].toString(), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900))),
                    Text('${_products.length} items', style: const TextStyle(color: _muted, fontSize: 12)),
                  ]),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator(color: _cyan))),
              if (!_loading && _error != null)
                SliverFillRemaining(hasScrollBody: false, child: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white))))),
              if (!_loading && _error == null && _products.isEmpty)
                const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('No listings found in this category yet.', style: TextStyle(color: _muted)))),
              if (!_loading && _error == null && _products.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _productCard(_products[index]),
                      childCount: _products.length,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      // Jumia/Temu-style compact catalogue: five cards across
                      // on desktop, then progressively fewer on smaller screens.
                      crossAxisCount: MediaQuery.sizeOf(context).width >= 1200
                          ? 5
                          : MediaQuery.sizeOf(context).width >= 900
                              ? 4
                              : MediaQuery.sizeOf(context).width >= 600
                                  ? 3
                                  : 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: .65,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _categoryTile(String id, String name, IconData icon) {
    final selected = _selectedCategory == id;
    return GestureDetector(
      onTap: () { setState(() => _selectedCategory = id); _loadProducts(); },
      child: Container(
        width: 88,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: selected ? _blue.withOpacity(.28) : Colors.white.withOpacity(.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? _cyan : Colors.white12),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, color: selected ? _cyan : Colors.white, size: 24),
          const SizedBox(height: 6),
          Text(name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(color: selected ? Colors.white : _muted, fontSize: 10, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  Future<void> _openFoodProduct(Map<String, dynamic> product) async {
    final id = '${product['id'] ?? product['foodMenuItemId'] ?? ''}';
    if (id.isEmpty) return;
    final cartKey = 'food:$id';
    final existing = _cart[cartKey]?['quantity'] as int? ?? 0;
    final quantity = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => FoodItemDetailScreen(item: product, initialQuantity: existing),
      ),
    );
    if (!mounted || quantity == null || quantity < 1) return;
    setState(() {
      _cart[cartKey] = {'product': {...product, 'id': id, 'source': 'food', 'isFoodMenuItem': true}, 'quantity': quantity.clamp(1, 50).toInt()};
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Food item added to your shopping cart')));
  }

  Widget _productCard(Map<String, dynamic> product) {
    final images = product['images'] is List ? product['images'] as List : [];
    final imageUrl = images.isNotEmpty
        ? '${images.first}'
        : '${product['imageUrl'] ?? ''}';
    final attributes = product['attributes'] is Map
        ? Map<String, dynamic>.from(product['attributes'])
        : <String, dynamic>{};
    final automobile = product['category'] == 'automobiles';
    final foodItem = product['isFoodMenuItem'] == true || product['source'] == 'food';
    final subtitle = foodItem
        ? '${product['subcategory'] ?? 'Meals'}'
        : automobile
            ? '${attributes['make'] ?? ''} ${attributes['model'] ?? ''} • ${attributes['year'] ?? ''}'
            : '${product['subcategory'] ?? product['categoryName'] ?? ''}';
    return GestureDetector(
      onTap: () { if (foodItem) { _openFoodProduct(product); } else { _openMarketplaceProduct(product); } },
      child: Container(
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                imageUrl.startsWith('https://')
                    ? Image.network(
                        imageUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _placeholder(automobile),
                      )
                    : _placeholder(automobile),
                if (automobile || foodItem)
                  Positioned(
                    left: 7,
                    top: 7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                        color: _blue,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        foodItem ? 'FOOD' : 'VEHICLE',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 8,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${product['name'] ?? ''}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _muted, fontSize: 9),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatMarketplaceNgn(product['price']),
                    style: const TextStyle(
                      color: _cyan,
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                    ),
                  ),
                  InkWell(
                    onTap: ('${product['storefrontId'] ?? ''}'.trim().isNotEmpty ||
                            '${product['merchantUid'] ?? ''}'.trim().isNotEmpty)
                        ? () => _openProductStorefront(product)
                        : null,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        const Icon(Icons.storefront_outlined, color: _cyan, size: 12),
                        const SizedBox(width: 4),
                        Expanded(child: Text(
                          '${product['storeName'] ?? 'GiftPay Seller'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _cyan, fontSize: 9, fontWeight: FontWeight.w700),
                        )),
                        const Icon(Icons.open_in_new, color: _muted, size: 10),
                      ]),
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    height: 29,
                    child: OutlinedButton(
                      onPressed: () {
                        _addToCart(product);
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _cyan,
                        side: const BorderSide(color: _cyan),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        'Add to cart',
                        maxLines: 1,
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }
  Widget _placeholder(bool automobile) => Container(
    color: const Color(0xFF1E293B),
    child: Center(child: Icon(automobile ? Icons.directions_car_outlined : Icons.inventory_2_outlined, size: 48, color: _muted)),
  );
}
