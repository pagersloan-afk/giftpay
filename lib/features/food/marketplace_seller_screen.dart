import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/widgets/giftpay_background.dart';
import 'package:utilityhub/features/food/food_merchant_access.dart';
import 'package:utilityhub/features/food/food_merchant_screen.dart';
import 'package:utilityhub/features/food/food_merchant_sections/merchant_chat_inbox_screen.dart';

class MarketplaceSellerScreen extends StatefulWidget {
  final String? initialOrderId;
  final String? initialStorefrontId;
  const MarketplaceSellerScreen({
    super.key,
    this.initialOrderId,
    this.initialStorefrontId,
  });

  @override
  State<MarketplaceSellerScreen> createState() => _MarketplaceSellerScreenState();
}

class _MarketplaceSellerScreenState extends State<MarketplaceSellerScreen> {
  static const _navy = Color(0xFF0F172A);
  static const _blue = Color(0xFF2563EB);
  static const _cyan = Color(0xFF67E8F9);
  static const _muted = Color(0xFF94A3B8);

  final _picker = ImagePicker();
  List<Map<String, dynamic>> _products = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String get _category => FoodMerchantAccess.businessCategory;
  String get _storeName => '${FoodMerchantAccess.sellerProfile['storeName'] ?? 'My GiftPay Store'}';
  String get _storefrontId => (widget.initialStorefrontId ?? '').trim().isNotEmpty
      ? widget.initialStorefrontId!.trim()
      : FoodMerchantAccess.storefrontId;

  static const _categoryNames = {
    'food': 'Food & Restaurants',
    'fashion': 'Fashion & Lifestyle',
    'groceries': 'Groceries & Supermarket',
    'electronics': 'Electronics & Gadgets',
    'health_medical': 'Health & Medical',
    'home_living': 'Home & Living',
    'beauty': 'Beauty & Personal Care',
    'services': 'Services & Professionals',
    'automobiles': 'Automobiles & Vehicles',
  };

  Future<String> _token() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Please sign in again.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) throw Exception('Authentication token unavailable.');
    return token;
  }

  Uri _uri(String path) => Uri.parse(ApiConfig.api(path));

  String _money(dynamic value) {
    final amount = num.tryParse('$value') ?? 0;
    return NumberFormat.currency(locale: 'en_NG', symbol: '₦', decimalDigits: 2)
        .format(amount);
  }

  Future<void> _loadProducts() async {
    setState(() { _loading = true; _error = null; });
    try {
      final productsUri = _uri('/api/marketplace/seller/products')
          .replace(queryParameters: {'storefrontId': _storefrontId});
      debugPrint('[GiftPay Marketplace diagnostic] Seller products request: '
          '${productsUri.scheme}://${productsUri.host}${productsUri.path}; '
          'storefrontIdType=${_storefrontId.startsWith('legacy_') ? 'legacy' : _storefrontId.isEmpty ? 'missing' : 'storefront'}.');
      final response = await http.get(
        productsUri,
        headers: {'Authorization': 'Bearer ${await _token()}', 'Accept': 'application/json'},
      );
      final body = jsonDecode(response.body);
      debugPrint('[GiftPay Marketplace diagnostic] Seller products response: '
          'HTTP ${response.statusCode}; success=${body is Map ? body['status'] : 'invalid-json'}; '
          'productCount=${body is Map && body['products'] is List ? (body['products'] as List).length : 0}.');
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        throw Exception(body is Map ? body['message'] ?? 'Unable to load products' : 'Unable to load products');
      }
      final rows = body['products'];
      if (!mounted) return;
      setState(() => _products = rows is List
          ? rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : []);
    } catch (e) {
      debugPrint('[GiftPay Marketplace diagnostic] Seller products failed: ${e.runtimeType}: '
          '${e.toString().replaceAll(RegExp(r'Bearer\s+\S+'), 'Bearer [redacted]')}');
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<String> _uploadImage(XFile file) async {
    final bytes = await file.readAsBytes();
    final uploadPath = _category == 'food'
        ? '/api/food/merchant/menu-image'
        : '/api/marketplace/seller/product-image';
    final request = http.MultipartRequest('POST', _uri(uploadPath));
    request.headers['Authorization'] = 'Bearer ${await _token()}';
    request.fields['storefrontId'] = _storefrontId;
    request.files.add(http.MultipartFile.fromBytes(
      'image', bytes, filename: file.name,
      contentType: MediaType('image', file.mimeType?.split('/').last ?? 'jpeg'),
    ));
    final streamed = await request.send();
    final response = await http.Response.fromStream(streamed);
    final body = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
      throw Exception(body is Map ? body['message'] ?? 'Image upload failed' : 'Image upload failed');
    }
    return '${body['imageUrl']}';
  }


  Future<void> _showSellerSettlement() async {
    Map<String, dynamic> settlement = {};
    List<Map<String, dynamic>> entries = [];
    bool loading = true;
    String? error;

    Future<void> load(StateSetter update) async {
      try {
        final response = await http.get(
          _uri('/api/marketplace/seller/settlement').replace(queryParameters: {'storefrontId': _storefrontId}),
          headers: {'Authorization': 'Bearer ${await _token()}', 'Accept': 'application/json'},
        );
        final body = jsonDecode(response.body);
        if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
          throw Exception(body is Map ? body['message'] ?? 'Unable to load GiftPay wallet' : 'Unable to load GiftPay wallet');
        }
        settlement = body['settlement'] is Map ? Map<String, dynamic>.from(body['settlement']) : {};
        entries = settlement['entries'] is List
            ? (settlement['entries'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : [];
        error = null;
      } catch (e) {
        error = e.toString().replaceFirst('Exception: ', '');
      }
      loading = false;
      update(() {});
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          if (loading) Future.microtask(() => load(update));
          return AlertDialog(
            backgroundColor: _navy,
            title: const Text('Merchant GiftPay wallet', style: TextStyle(color: Colors.white)),
            content: SizedBox(
              width: 480,
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : error != null
                      ? Text(error!, style: const TextStyle(color: Colors.white))
                      : ListView(
                          shrinkWrap: true,
                          children: [
                            const Text('Current wallet balance', style: TextStyle(color: _muted, fontSize: 12)),
                            const SizedBox(height: 5),
                            Text(_money(settlement['availableBalance']), style: const TextStyle(color: _cyan, fontSize: 25, fontWeight: FontWeight.w900)),
                            const SizedBox(height: 12),
                            const Text('All eligible food and marketplace order earnings are credited directly to this GiftPay wallet.', style: TextStyle(color: _muted, fontSize: 12, height: 1.5)),
                            const SizedBox(height: 8),
                            const Text('Withdraw to your preferred bank account using GiftPay single transfer or bulk transfer. You do not need to create a separate marketplace payout request.', style: TextStyle(color: Colors.white, fontSize: 12, height: 1.5)),
                            const Divider(color: Colors.white12, height: 24),
                            const Text('Recent marketplace wallet credits', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                            if (entries.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('No marketplace settlements yet.', style: TextStyle(color: _muted)))
                            else for (final entry in entries.take(10))
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(_money(entry['amount']), style: const TextStyle(color: Colors.white)),
                                subtitle: Text('${entry['description'] ?? entry['orderId'] ?? 'Marketplace order'}', style: const TextStyle(color: _muted)),
                                trailing: const Icon(Icons.check_circle, color: _cyan, size: 18),
                              ),
                          ],
                        ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
          );
        },
      ),
    );
  }

  Future<void> _showSellerOrders({String? initialOrderId}) async {
    List<Map<String, dynamic>> orders = [];
    bool loading = true;
    String? error;
    Future<void> load(StateSetter update) async {
      try {
        final ordersUri = _uri('/api/marketplace/seller/orders')
            .replace(queryParameters: {'storefrontId': _storefrontId});
        debugPrint('[GiftPay Marketplace diagnostic] Seller orders request: '
            '${ordersUri.scheme}://${ordersUri.host}${ordersUri.path}; '
            'storefrontIdType=${_storefrontId.startsWith('legacy_') ? 'legacy' : _storefrontId.isEmpty ? 'missing' : 'storefront'}.');
        final response = await http.get(ordersUri, headers: {'Authorization': 'Bearer ${await _token()}', 'Accept': 'application/json'});
        final body = jsonDecode(response.body);
        debugPrint('[GiftPay Marketplace diagnostic] Seller orders response: '
            'HTTP ${response.statusCode}; success=${body is Map ? body['status'] : 'invalid-json'}; '
            'orderCount=${body is Map && body['orders'] is List ? (body['orders'] as List).length : 0}.');
        if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) throw Exception(body is Map ? body['message'] ?? 'Unable to load orders' : 'Unable to load orders');
        orders = body['orders'] is List ? (body['orders'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
        error = null;
      } catch (e) {
        debugPrint('[GiftPay Marketplace diagnostic] Seller orders failed: ${e.runtimeType}: '
            '${e.toString().replaceAll(RegExp(r'Bearer\s+\S+'), 'Bearer [redacted]')}');
        error = e.toString().replaceFirst('Exception: ', '');
      }
      loading = false;
      update(() {});
    }
    await showDialog<void>(context: context, builder: (dialogContext) => StatefulBuilder(builder: (context, update) {
      if (loading) { Future.microtask(() => load(update)); }
      return AlertDialog(
        backgroundColor: _navy,
        title: const Text('Marketplace orders', style: TextStyle(color: Colors.white)),
        content: SizedBox(width: 520, child: loading ? const Center(child: CircularProgressIndicator()) : error != null ? Text(error!, style: const TextStyle(color: Colors.white)) : orders.isEmpty ? const Text('No marketplace orders yet.', style: TextStyle(color: _muted)) : ListView(shrinkWrap: true, children: [
          for (final order in orders) ...[
            ListTile(
              tileColor: initialOrderId != null && '${order['id']}' == initialOrderId
                  ? _blue.withOpacity(.18)
                  : null,
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${order['id']}' == initialOrderId ? 'New order • ${order['id']}' : 'Order ${order['id']}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
              subtitle: Text('${order['items'] is List ? (order['items'] as List).length : 0} item(s) • ₦${order['total'] ?? order['subtotal']} • ${order['status']} • payment: ${order['paymentStatus'] ?? 'unknown'}', style: const TextStyle(color: _muted)), trailing: PopupMenuButton<String>(onSelected: (status) async {
              if (status == 'cancelled') {
                final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                  backgroundColor: _navy,
                  title: const Text('Cancel this order?', style: TextStyle(color: Colors.white)),
                  content: const Text('The customer’s reserved GiftPay wallet amount will be refunded, and tracked stock will be restored.', style: TextStyle(color: _muted)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep order')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel order and refund')),
                  ],
                ));
                if (confirmed != true) return;
              }
              try {
                if (status == 'confirm_delivery') {
                  final codeController = TextEditingController();
                  final code = await showDialog<String>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      backgroundColor: _navy,
                      title: const Text('Verify customer delivery code', style: TextStyle(color: Colors.white)),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Ask the customer for the six-digit code only after the order has been handed over. Enter it here to verify delivery and release the eligible settlement.',
                            style: TextStyle(color: _muted),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: codeController,
                            autofocus: true,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: const InputDecoration(
                              labelText: 'Customer delivery code',
                              counterText: '',
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                        FilledButton(
                          onPressed: () {
                            final value = codeController.text.trim();
                            if (RegExp(r'^\d{6}$').hasMatch(value)) {
                              Navigator.pop(ctx, value);
                            }
                          },
                          child: const Text('Verify delivery'),
                        ),
                      ],
                    ),
                  );
                  codeController.dispose();
                  if (code == null) return;

                  final response = await http.post(
                    _uri('/api/marketplace/seller/orders/${order['id']}/confirm-delivery'),
                    headers: {
                      'Authorization': 'Bearer ${await _token()}',
                      'Content-Type': 'application/json',
                    },
                    body: jsonEncode({'deliveryCode': code, 'storefrontId': _storefrontId}),
                  );
                  final body = jsonDecode(response.body);
                  if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
                    throw Exception(body is Map ? body['message'] ?? 'Unable to verify delivery' : 'Unable to verify delivery');
                  }
                  await load(update);
                  if (mounted) {
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(content: Text(body['message']?.toString() ?? 'Delivery verified successfully.')),
                    );
                  }
                  return;
                }

                final courier = TextEditingController(text: '${order['courierName'] ?? ''}'); final note = TextEditingController(text: '${order['deliveryNote'] ?? ''}');
                if (status == 'shipped') { final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(backgroundColor: _navy, title: const Text('Dispatch order', style: TextStyle(color: Colors.white)), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: courier, decoration: const InputDecoration(labelText: 'Courier / delivery service')), TextField(controller: note, decoration: const InputDecoration(labelText: 'Delivery note')), const SizedBox(height: 8), const Text('GiftPay will generate a unique tracking reference automatically.', style: TextStyle(color: Colors.white70, fontSize: 12))]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dispatch'))])); if (ok != true) { courier.dispose(); note.dispose(); return; } }
                final response = await http.patch(_uri('/api/marketplace/seller/orders/${order['id']}'), headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'}, body: jsonEncode({'status': status, 'courierName': courier.text.trim(), 'deliveryNote': note.text.trim(), 'storefrontId': _storefrontId})); courier.dispose(); note.dispose();
                final body = jsonDecode(response.body);
                if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) throw Exception(body is Map ? body['message'] ?? 'Unable to update order' : 'Unable to update order');
                await load(update);
              } catch (e) { if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')))); }
            }, itemBuilder: (_) => [
              if (['pending', 'placed', 'processing', 'ready_for_pickup'].contains('${order['status']}')) const PopupMenuItem(value: 'cancelled', child: Text('Cancel order and refund customer')),
              if (['pending', 'placed'].contains('${order['status']}')) const PopupMenuItem(value: 'processing', child: Text('Accept / Processing')),
              if ('${order['status']}' == 'processing') const PopupMenuItem(value: 'ready_for_pickup', child: Text('Ready for pickup')),
              if (['processing', 'ready_for_pickup'].contains('${order['status']}')) const PopupMenuItem(value: 'shipped', child: Text('Shipped / Out for delivery')),
              if ('${order['status']}' == 'shipped') const PopupMenuItem(value: 'delivered_pending_confirmation', child: Text('Mark delivered (customer code required)')),
              if ('${order['status']}' == 'delivered_pending_confirmation') const PopupMenuItem(value: 'confirm_delivery', child: Text('Verify delivery with customer code')),
            ], child: const Icon(Icons.more_vert, color: _cyan))),
            const Divider(color: Colors.white12),
          ],
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
      );
    }));
  }

  Future<void> _showStoreSettings() async {
    Map<String, dynamic> store = {};
    try {
      final response = await http.get(
        _uri('/api/marketplace/seller/store').replace(
          queryParameters: {'storefrontId': _storefrontId},
        ),
        headers: {
          'Authorization': 'Bearer ${await _token()}',
          'Accept': 'application/json',
        },
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 ||
          body is! Map || body['status'] != true || body['store'] is! Map) {
        throw Exception(body is Map
            ? body['message'] ?? 'Unable to load store profile'
            : 'Unable to load store profile');
      }
      store = Map<String, dynamic>.from(body['store'] as Map);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
      return;
    }

    final storeName = TextEditingController(text: '${store['storeName'] ?? _storeName}');
    final description = TextEditingController(text: '${store['description'] ?? ''}');
    final address = TextEditingController(text: '${store['address'] ?? ''}');
    final phone = TextEditingController(text: '${store['phone'] ?? ''}');
    final logoUrl = TextEditingController(text: '${store['logoUrl'] ?? ''}');
    final coverUrl = TextEditingController(text: '${store['coverUrl'] ?? ''}');
    bool saving = false;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: _navy,
            title: const Text('Store profile', style: TextStyle(color: Colors.white)),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: storeName, decoration: const InputDecoration(labelText: 'Store name *')),
                  TextField(controller: description, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Store description')),
                  TextField(controller: address, decoration: const InputDecoration(labelText: 'Store address')),
                  TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Contact phone')),
                  TextField(controller: logoUrl, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Logo image URL (HTTPS)')),
                  TextField(controller: coverUrl, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Cover image URL (HTTPS)')),
                  const SizedBox(height: 8),
                  const Text('Existing logo and cover URLs are loaded before saving so they are not accidentally erased.', style: TextStyle(color: _muted, fontSize: 11)),
                ]),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: saving ? null : () async {
                  if (storeName.text.trim().length < 2) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Store name must contain at least 2 characters.')));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    final response = await http.put(
                      _uri('/api/marketplace/seller/store'),
                      headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
                      body: jsonEncode({
                        'storefrontId': _storefrontId,
                        'storeName': storeName.text.trim(),
                        'description': description.text.trim(),
                        'address': address.text.trim(),
                        'phone': phone.text.trim(),
                        'logoUrl': logoUrl.text.trim(),
                        'coverUrl': coverUrl.text.trim(),
                      }),
                    );
                    final body = jsonDecode(response.body);
                    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
                      throw Exception(body is Map ? body['message'] ?? 'Unable to save store' : 'Unable to save store');
                    }
                    FoodMerchantAccess.sellerProfile.addAll({
                      'storeName': storeName.text.trim(),
                      'description': description.text.trim(),
                      'address': address.text.trim(),
                      'phone': phone.text.trim(),
                      'logoUrl': logoUrl.text.trim(),
                      'coverUrl': coverUrl.text.trim(),
                    });
                    FoodMerchantAccess.selectedStorefront.addAll({
                      'storeName': storeName.text.trim(),
                      'description': description.text.trim(),
                      'address': address.text.trim(),
                      'phone': phone.text.trim(),
                      'logoUrl': logoUrl.text.trim(),
                      'coverUrl': coverUrl.text.trim(),
                    });
                    if (!mounted) return;
                    Navigator.pop(dialogContext);
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Store profile saved.')));
                  } catch (e) {
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                    setDialogState(() => saving = false);
                  }
                },
                child: Text(saving ? 'Saving…' : 'Save store'),
              ),
            ],
          ),
        ),
      );
    } finally {
      for (final c in [storeName, description, address, phone, logoUrl, coverUrl]) {
        c.dispose();
      }
    }
  }

  Future<void> _showAddProduct() => _showProductForm();

  Future<void> _showEditProduct(Map<String, dynamic> product) =>
      _showProductForm(product: product);

  Future<void> _showProductForm({Map<String, dynamic>? product}) async {
    final editing = product != null;
    final existingAttributes = product?['attributes'] is Map
        ? Map<String, dynamic>.from(product!['attributes'] as Map)
        : <String, dynamic>{};
    String textValue(dynamic value) {
      if (value == null) return '';
      if (value is List) return value.map((v) => '$v').join(', ');
      return '$value';
    }

    final name = TextEditingController(text: textValue(product?['name']));
    final description = TextEditingController(text: textValue(product?['description']));
    final price = TextEditingController(text: textValue(product?['price']));
    final stock = TextEditingController(text: textValue(product?['stockQuantity']));
    final subcategory = TextEditingController(text: textValue(product?['subcategory']));
    final attributeControllers = <String, TextEditingController>{};
    TextEditingController attribute(String key) => attributeControllers.putIfAbsent(
          key,
          () => TextEditingController(
            text: textValue(key == 'brand' ? (existingAttributes[key] ?? product?['brand']) : existingAttributes[key]),
          ),
        );

    final List<Map<String, String>> categoryFields;
    if (_category == 'automobiles') {
      categoryFields = [
        {'key': 'make', 'label': 'Make *'},
        {'key': 'model', 'label': 'Model *'},
        {'key': 'year', 'label': 'Year'},
        {'key': 'mileage', 'label': 'Mileage (km)'},
        {'key': 'transmission', 'label': 'Transmission'},
        {'key': 'fuelType', 'label': 'Fuel type'},
        {'key': 'condition', 'label': 'Condition (new / used / foreign used)'},
        {'key': 'bodyStyle', 'label': 'Body style'},
        {'key': 'exteriorColor', 'label': 'Exterior colour'},
        {'key': 'engineCapacity', 'label': 'Engine capacity (cc)'},
        {'key': 'registrationStatus', 'label': 'Registration status'},
      ];
    } else if (_category == 'fashion') {
      categoryFields = [
        {'key': 'sizes', 'label': 'Available sizes (comma separated)'},
        {'key': 'color', 'label': 'Colour'},
        {'key': 'material', 'label': 'Material'},
      ];
    } else if (_category == 'electronics') {
      categoryFields = [
        {'key': 'modelNumber', 'label': 'Model number'},
        {'key': 'warranty', 'label': 'Warranty'},
        {'key': 'compatibility', 'label': 'Compatibility'},
        {'key': 'condition', 'label': 'Condition'},
      ];
    } else if (_category == 'groceries') {
      categoryFields = [
        {'key': 'weight', 'label': 'Pack weight / quantity'},
        {'key': 'unit', 'label': 'Unit (kg, g, litre, pack)'},
        {'key': 'expiryDate', 'label': 'Expiry date (YYYY-MM-DD)'},
        {'key': 'manufacturer', 'label': 'Manufacturer / brand owner'},
      ];
    } else if (_category == 'health_medical') {
      categoryFields = [
        {'key': 'manufacturer', 'label': 'Manufacturer'},
        {'key': 'modelNumber', 'label': 'Model / product number'},
        {'key': 'batchNumber', 'label': 'Batch number (where applicable)'},
        {'key': 'expiryDate', 'label': 'Expiry date (YYYY-MM-DD)'},
      ];
    } else if (_category == 'home_living') {
      categoryFields = [
        {'key': 'material', 'label': 'Material'},
        {'key': 'dimensions', 'label': 'Dimensions'},
        {'key': 'color', 'label': 'Colour'},
        {'key': 'capacity', 'label': 'Capacity'},
      ];
    } else if (_category == 'beauty') {
      categoryFields = [
        {'key': 'manufacturer', 'label': 'Manufacturer'},
        {'key': 'skinType', 'label': 'Skin / hair type'},
        {'key': 'volume', 'label': 'Volume / size'},
        {'key': 'expiryDate', 'label': 'Expiry date (YYYY-MM-DD)'},
      ];
    } else if (_category == 'services') {
      categoryFields = [
        {'key': 'serviceType', 'label': 'Service type'},
        {'key': 'duration', 'label': 'Estimated duration'},
        {'key': 'location', 'label': 'Service location / coverage area'},
      ];
    } else {
      categoryFields = [
        {'key': 'material', 'label': 'Material / ingredients (optional)'},
        {'key': 'unit', 'label': 'Unit / serving size (optional)'},
      ];
    }

    final rawImages = product?['images'] is List
        ? (product!['images'] as List).map((e) => '$e').where((e) => e.startsWith('https://')).toList()
        : <String>[];
    final existingImage = textValue(product?['imageUrl']);
    if (existingImage.startsWith('https://') && !rawImages.contains(existingImage)) {
      rawImages.insert(0, existingImage);
    }
    final imageUrls = <String>[...rawImages.take(12)];
    bool busy = false;
    bool active = product?['active'] != false;
    final archived = product?['status'] == 'archived';

    Widget attributeField(Map<String, String> field) {
      final key = field['key']!;
      final numeric = const {'year', 'mileage', 'engineCapacity'}.contains(key);
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: TextField(
          controller: attribute(key),
          keyboardType: numeric
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          decoration: InputDecoration(
            labelText: field['label'],
            hintText: key == 'expiryDate' ? '2027-12-31' : null,
          ),
        ),
      );
    }

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !busy,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: Colors.black,
            surfaceTintColor: Colors.black,
            title: Text(
              editing ? 'Edit listing' : (_category == 'automobiles' ? 'List a vehicle' : 'Add a product'),
              style: const TextStyle(color: Colors.white),
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(alignment: Alignment.centerLeft, child: Chip(label: Text(_categoryNames[_category] ?? 'Marketplace'))),
                    TextField(controller: name, decoration: const InputDecoration(labelText: 'Product / listing title *')),
                    TextField(controller: description, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Description')),
                    TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Price (NGN) *')),
                    TextField(controller: subcategory, decoration: InputDecoration(labelText: _category == 'automobiles' ? 'Vehicle type (e.g. SUV, Sedan)' : 'Subcategory')),
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: TextField(controller: attribute('brand'), decoration: const InputDecoration(labelText: 'Brand (optional)')),
                    ),
                    if (categoryFields.isNotEmpty) ...[
                      const Divider(height: 26),
                      const Align(alignment: Alignment.centerLeft, child: Text('Category specifications', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                      ...categoryFields.map(attributeField),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: stock,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Stock quantity (leave blank for unlimited stock)'),
                    ),
                    if (editing && !archived)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Listing active', style: TextStyle(color: Colors.white)),
                        subtitle: const Text('Inactive listings are hidden from customers.', style: TextStyle(color: _muted, fontSize: 11)),
                        value: active,
                        onChanged: busy ? null : (value) => setDialogState(() => active = value),
                      ),
                    if (archived)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('This listing is archived. Restore it from the listing actions menu after saving your edits.', style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
                      ),
                    const Divider(height: 24),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: busy || imageUrls.length >= 12 ? null : () async {
                            final image = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 82, maxWidth: 1800);
                            if (image == null) return;
                            setDialogState(() => busy = true);
                            try {
                              final uploaded = await _uploadImage(image);
                              if (!imageUrls.contains(uploaded) && imageUrls.length < 12) imageUrls.add(uploaded);
                            } catch (e) {
                              if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                            } finally {
                              setDialogState(() => busy = false);
                            }
                          },
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: const Text('Add image'),
                        ),
                        Text('${imageUrls.length}/12 images', style: const TextStyle(color: _muted, fontSize: 12)),
                      ],
                    ),
                    if (imageUrls.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: List.generate(imageUrls.length, (index) => InputChip(
                          label: Text('Photo ${index + 1}'),
                          avatar: const Icon(Icons.image_outlined, size: 16),
                          onDeleted: busy ? null : () => setDialogState(() => imageUrls.removeAt(index)),
                        )),
                      ),
                    ],
                    const SizedBox(height: 6),
                    const Text('Use clear product photographs. Removing a photo here removes it from the listing; it does not delete the stored file.', style: TextStyle(fontSize: 11, color: _muted)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: busy ? null : () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: busy ? null : () async {
                  final parsedPrice = double.tryParse(price.text.trim());
                  if (name.text.trim().length < 2 || parsedPrice == null || parsedPrice <= 0) {
                    ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Enter a product name and valid price.')));
                    return;
                  }
                  if (_category == 'automobiles' &&
                      (attribute('make').text.trim().isEmpty || attribute('model').text.trim().isEmpty)) {
                    ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Vehicle make and model are required.')));
                    return;
                  }
                  final stockValue = stock.text.trim().isEmpty ? null : int.tryParse(stock.text.trim());
                  if (stock.text.trim().isNotEmpty && (stockValue == null || stockValue < 0)) {
                    ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Stock quantity must be a whole number of zero or greater.')));
                    return;
                  }

                  final attributes = Map<String, dynamic>.from(existingAttributes);
                  for (final field in categoryFields) {
                    final key = field['key']!;
                    final value = attribute(key).text.trim();
                    if (value.isEmpty) {
                      attributes.remove(key);
                    } else if (const {'year', 'mileage'}.contains(key)) {
                      final parsed = int.tryParse(value);
                      if (parsed == null || parsed < 0) {
                        ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text('${field['label']} must be a valid non-negative whole number.')));
                        return;
                      }
                      attributes[key] = parsed;
                    } else if (key == 'engineCapacity') {
                      final parsed = double.tryParse(value);
                      if (parsed == null || parsed <= 0) {
                        ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Engine capacity must be a positive number.')));
                        return;
                      }
                      attributes[key] = parsed;
                    } else if (key == 'sizes') {
                      final parsed = value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                      if (parsed.length > 40) {
                        ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Enter no more than 40 sizes.')));
                        return;
                      }
                      attributes[key] = parsed;
                    } else {
                      attributes[key] = value;
                    }
                  }
                  final brandValue = attribute('brand').text.trim();
                  if (brandValue.isEmpty) {
                    attributes.remove('brand');
                  } else {
                    attributes['brand'] = brandValue;
                  }
                  final body = <String, dynamic>{
                    'storefrontId': _storefrontId,
                    'name': name.text.trim(),
                    'description': description.text.trim(),
                    'subcategory': subcategory.text.trim(),
                    'price': parsedPrice,
                    'images': imageUrls,
                    'attributes': attributes,
                    'stockQuantity': stockValue,
                    if (editing) 'active': active,
                    if (!editing) 'category': _category,
                    if (!editing) 'currency': 'NGN',
                  };
                  setDialogState(() => busy = true);
                  try {
                    final endpoint = editing
                        ? _uri('/api/marketplace/seller/products/${product!['id']}').replace(queryParameters: {'storefrontId': _storefrontId})
                        : _uri('/api/marketplace/seller/products');
                    final response = editing
                        ? await http.patch(endpoint, headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'}, body: jsonEncode(body))
                        : await http.post(endpoint, headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'}, body: jsonEncode(body));
                    final result = jsonDecode(response.body);
                    if (response.statusCode < 200 || response.statusCode >= 300 || result is! Map || result['status'] != true) {
                      throw Exception(result is Map ? result['message'] ?? (editing ? 'Unable to update product' : 'Unable to publish product') : 'Unable to save product');
                    }
                    if (!mounted) return;
                    Navigator.pop(dialogContext);
                    await _loadProducts();
                    if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(editing ? 'Product updated.' : 'Product published to GiftPay Marketplace.')));
                  } catch (e) {
                    if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                    setDialogState(() => busy = false);
                  }
                },
                child: Text(busy ? 'Saving…' : (editing ? 'Save changes' : 'Publish listing')),
              ),
            ],
          ),
        ),
      );
    } finally {
      for (final c in [name, description, price, stock, subcategory, ...attributeControllers.values]) {
        c.dispose();
      }
    }
  }

  Future<void> _archiveProduct(Map<String, dynamic> product, {required bool archive}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _navy,
        title: Text(archive ? 'Archive listing?' : 'Restore listing?', style: const TextStyle(color: Colors.white)),
        content: Text(
          archive
              ? 'This listing will be hidden from customers. Existing order records will remain unchanged.'
              : 'This listing will return to the published catalogue using its previous active state.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(archive ? 'Archive' : 'Restore')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final response = await http.patch(
        _uri('/api/marketplace/seller/products/${product['id']}').replace(queryParameters: {'storefrontId': _storefrontId}),
        headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
        body: jsonEncode({'archived': archive, 'storefrontId': _storefrontId}),
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        throw Exception(body is Map ? body['message'] ?? 'Unable to update listing' : 'Unable to update listing');
      }
      await _loadProducts();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(archive ? 'Listing archived.' : 'Listing restored.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _toggleProduct(Map<String, dynamic> product, bool active) async {
    try {
      final response = await http.patch(
        _uri('/api/marketplace/seller/products/${product['id']}').replace(queryParameters: {'storefrontId': _storefrontId}),
        headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
        body: jsonEncode({'active': active, 'storefrontId': _storefrontId}),
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        throw Exception(body is Map ? body['message'] ?? 'Unable to update listing' : 'Unable to update listing');
      }
      await _loadProducts();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  @override
  void initState() {
    super.initState();
    _loadProducts();
    if (widget.initialOrderId != null && widget.initialOrderId!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showSellerOrders(initialOrderId: widget.initialOrderId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _products.where((p) => p['active'] == true).length;
    return Theme(
      data: Theme.of(context).copyWith(brightness: Brightness.dark, colorScheme: const ColorScheme.dark(primary: _cyan, secondary: _blue, surface: _navy)),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('GiftPay Seller Center', style: TextStyle(fontWeight: FontWeight.w800)),
            Text('Manage your store and listings', style: TextStyle(fontSize: 11, color: _muted)),
          ]),
          backgroundColor: _navy, foregroundColor: Colors.white,
          actions: [
            IconButton(onPressed: _showSellerOrders, icon: const Icon(Icons.receipt_long_outlined), tooltip: 'Marketplace orders'),
            IconButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => MerchantChatInboxScreen(storefrontId: _storefrontId),
              )),
              icon: const Icon(Icons.forum_outlined),
              tooltip: 'Customer messages',
            ),
            IconButton(onPressed: _showSellerSettlement, icon: const Icon(Icons.account_balance_wallet_outlined), tooltip: 'Seller settlement'),
            IconButton(onPressed: _showStoreSettings, icon: const Icon(Icons.storefront_outlined), tooltip: 'Store profile'),
            if (_category == 'food')
              IconButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FoodMerchantScreen())),
                icon: const Icon(Icons.restaurant_menu_outlined),
                tooltip: 'Food menu and orders',
              ),
            IconButton(onPressed: _loadProducts, icon: const Icon(Icons.refresh)),
          ],
        ),
        body: GiftPayBackground(
          child: RefreshIndicator(
            onRefresh: _loadProducts,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF173B70), Color(0xFF101827)]),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('YOUR STOREFRONT', style: TextStyle(color: _cyan, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                    const SizedBox(height: 8),
                    Text(_storeName, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 4),
                    Text(_categoryNames[_category] ?? 'GiftPay Marketplace', style: const TextStyle(color: _muted)),
                    const SizedBox(height: 14),
                    Row(children: [
                      _metric('Listings', '${_products.length}'),
                      const SizedBox(width: 22),
                      _metric('Active', '$active'),
                    ]),
                  ]),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  const Expanded(child: Text('Your listings', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800))),
                  FilledButton.icon(onPressed: _showAddProduct, icon: const Icon(Icons.add), label: const Text('Add listing')),
                ]),
                const SizedBox(height: 12),
                if (_loading) const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator())),
                if (!_loading && _error != null) _errorCard(),
                if (!_loading && _error == null && _products.isEmpty) _emptyCard(),
                if (!_loading && _error == null)
                  for (final product in _products) _productCard(product),
                const SizedBox(height: 24),
                const Text('Delivery is managed directly by each seller. Keep your stock, pricing and delivery arrangements up to date.', style: TextStyle(color: _muted, height: 1.5)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _metric(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(value, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
    Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
  ]);

  Widget _productCard(Map<String, dynamic> product) {
    final images = product['images'] is List ? (product['images'] as List) : [];
    final imageUrl = images.isNotEmpty ? '${images.first}' : '${product['imageUrl'] ?? ''}';
    final attributes = product['attributes'] is Map ? Map<String, dynamic>.from(product['attributes']) : <String, dynamic>{};
    final vehicle = product['category'] == 'automobiles';
    final archived = product['status'] == 'archived';
    final stockValue = product['stockQuantity'] == null ? null : int.tryParse('${product['stockQuantity']}');
    final details = vehicle
        ? '${attributes['make'] ?? ''} ${attributes['model'] ?? ''} ${attributes['year'] ?? ''} • ${attributes['mileage'] ?? 'Mileage not specified'} km'
        : '${product['subcategory'] ?? product['categoryName'] ?? ''}';
    final statusLabel = archived
        ? 'Archived'
        : (product['active'] == true ? 'Active' : 'Inactive');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white.withOpacity(.06), borderRadius: BorderRadius.circular(16), border: Border.all(color: archived ? Colors.orangeAccent.withOpacity(.4) : Colors.white12)),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: imageUrl.startsWith('https://')
              ? Image.network(imageUrl, width: 76, height: 76, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _imagePlaceholder())
              : _imagePlaceholder(),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${product['name'] ?? 'Untitled listing'}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(details.trim().isEmpty ? '${product['categoryName'] ?? _categoryNames[_category] ?? 'Marketplace'}' : details, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _muted, fontSize: 11)),
          const SizedBox(height: 5),
          Text(_money(product['price']), style: const TextStyle(color: _cyan, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Wrap(spacing: 6, runSpacing: 4, children: [
            Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3), decoration: BoxDecoration(color: archived ? Colors.orange.withOpacity(.16) : (product['active'] == true ? Colors.green.withOpacity(.15) : Colors.white10), borderRadius: BorderRadius.circular(20)), child: Text(statusLabel, style: TextStyle(color: archived ? Colors.orangeAccent : (product['active'] == true ? Colors.lightGreenAccent : _muted), fontSize: 10, fontWeight: FontWeight.w700))),
            if (stockValue != null) Text(stockValue <= 5 ? 'Low stock: $stockValue' : 'Stock: $stockValue', style: TextStyle(color: stockValue <= 5 ? Colors.orangeAccent : _muted, fontSize: 10)),
            if (stockValue == null) const Text('Unlimited stock', style: TextStyle(color: _muted, fontSize: 10)),
          ]),
        ])),
        if (!archived)
          Switch(value: product['active'] == true, onChanged: (v) => _toggleProduct(product, v)),
        PopupMenuButton<String>(
          tooltip: 'Listing actions',
          icon: const Icon(Icons.more_vert, color: _cyan),
          onSelected: (value) {
            if (value == 'edit') _showEditProduct(product);
            if (value == 'archive') _archiveProduct(product, archive: true);
            if (value == 'restore') _archiveProduct(product, archive: false);
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit listing'), dense: true, contentPadding: EdgeInsets.zero)),
            if (archived)
              const PopupMenuItem(value: 'restore', child: ListTile(leading: Icon(Icons.unarchive_outlined), title: Text('Restore listing'), dense: true, contentPadding: EdgeInsets.zero))
            else
              const PopupMenuItem(value: 'archive', child: ListTile(leading: Icon(Icons.archive_outlined), title: Text('Archive listing'), dense: true, contentPadding: EdgeInsets.zero)),
          ],
        ),
      ]),
    );
  }

  Widget _imagePlaceholder() => Container(width: 76, height: 76, color: Colors.white10, child: const Icon(Icons.inventory_2_outlined, color: _muted));

  Widget _emptyCard() => Container(
    padding: const EdgeInsets.all(26),
    decoration: BoxDecoration(color: Colors.white.withOpacity(.05), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white12)),
    child: const Column(children: [
      Icon(Icons.storefront_outlined, size: 42, color: _cyan),
      SizedBox(height: 10),
      Text('Your storefront is ready', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      SizedBox(height: 6),
      Text('Add your first product or vehicle listing to start building your GiftPay catalogue.', textAlign: TextAlign.center, style: TextStyle(color: _muted)),
    ]),
  );

  Widget _errorCard() => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: Colors.red.withOpacity(.08), borderRadius: BorderRadius.circular(14)),
    child: Column(children: [
      Text(_error!, style: const TextStyle(color: Colors.white)),
      TextButton(onPressed: _loadProducts, child: const Text('Try again')),
    ]),
  );
}
