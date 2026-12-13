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
  const MarketplaceSellerScreen({super.key});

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
  String get _storefrontId => FoodMerchantAccess.storefrontId;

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
      final response = await http.get(
        _uri('/api/marketplace/seller/products').replace(queryParameters: {'storefrontId': _storefrontId}),
        headers: {'Authorization': 'Bearer ${await _token()}', 'Accept': 'application/json'},
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        throw Exception(body is Map ? body['message'] ?? 'Unable to load products' : 'Unable to load products');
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

  Future<void> _showSellerOrders() async {
    List<Map<String, dynamic>> orders = [];
    bool loading = true;
    String? error;
    Future<void> load(StateSetter update) async {
      try {
        final response = await http.get(_uri('/api/marketplace/seller/orders').replace(queryParameters: {'storefrontId': _storefrontId}), headers: {'Authorization': 'Bearer ${await _token()}', 'Accept': 'application/json'});
        final body = jsonDecode(response.body);
        if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) throw Exception(body is Map ? body['message'] ?? 'Unable to load orders' : 'Unable to load orders');
        orders = body['orders'] is List ? (body['orders'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : [];
        error = null;
      } catch (e) { error = e.toString().replaceFirst('Exception: ', ''); }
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
            ListTile(contentPadding: EdgeInsets.zero, title: Text('Order ${order['id']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)), subtitle: Text('${order['items'] is List ? (order['items'] as List).length : 0} item(s) • ₦${order['total'] ?? order['subtotal']} • ${order['status']} • payment: ${order['paymentStatus'] ?? 'unknown'}', style: const TextStyle(color: _muted)), trailing: PopupMenuButton<String>(onSelected: (status) async {
              if (status == 'cancelled') {
                final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                  backgroundColor: _navy,
                  title: const Text('Cancel this order?', style: TextStyle(color: Colors.white)),
                  content: const Text('The customer’s reserved GiftPay wallet amount will be refunded.', style: TextStyle(color: _muted)),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep order')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cancel order and refund')),
                  ],
                ));
                if (confirmed != true) return;
              }
              try {
                final tracking = TextEditingController(text: '${order['trackingNumber'] ?? ''}'); final courier = TextEditingController(text: '${order['courierName'] ?? ''}'); final note = TextEditingController(text: '${order['deliveryNote'] ?? ''}');
              if (status == 'shipped') { final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(backgroundColor: _navy, title: const Text('Delivery details', style: TextStyle(color: Colors.white)), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: courier, decoration: const InputDecoration(labelText: 'Courier / delivery service')), TextField(controller: tracking, decoration: const InputDecoration(labelText: 'Tracking number')), TextField(controller: note, decoration: const InputDecoration(labelText: 'Delivery note'))]), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dispatch'))])); if (ok != true) { tracking.dispose(); courier.dispose(); note.dispose(); return; } }
              final response = await http.patch(_uri('/api/marketplace/seller/orders/${order['id']}'), headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'}, body: jsonEncode({'status': status, 'trackingNumber': tracking.text.trim(), 'courierName': courier.text.trim(), 'deliveryNote': note.text.trim(), 'storefrontId': _storefrontId})); tracking.dispose(); courier.dispose(); note.dispose();
                final body = jsonDecode(response.body);
                if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) throw Exception(body is Map ? body['message'] ?? 'Unable to update order' : 'Unable to update order');
                await load(update);
              } catch (e) { if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')))); }
            }, itemBuilder: (_) => [
              if (['pending', 'placed', 'processing', 'ready_for_pickup'].contains('${order['status']}')) const PopupMenuItem(value: 'cancelled', child: Text('Cancel order and refund customer')),
              if (['pending', 'placed'].contains('${order['status']}')) const PopupMenuItem(value: 'processing', child: Text('Accept / Processing')),
              if ('${order['status']}' == 'processing') const PopupMenuItem(value: 'ready_for_pickup', child: Text('Ready for pickup')),
              if (['processing', 'ready_for_pickup'].contains('${order['status']}')) const PopupMenuItem(value: 'shipped', child: Text('Shipped / Out for delivery')),
              if ('${order['status']}' == 'shipped') const PopupMenuItem(value: 'delivered_pending_confirmation', child: Text('Mark delivered (customer confirmation required)')),
            ], child: const Icon(Icons.more_vert, color: _cyan))),
            const Divider(color: Colors.white12),
          ],
        ])),
        actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
      );
    }));
  }

  Future<void> _showStoreSettings() async {
    final storeName = TextEditingController(text: _storeName);
    final description = TextEditingController(text: '${FoodMerchantAccess.sellerProfile['description'] ?? ''}');
    final address = TextEditingController(text: '${FoodMerchantAccess.sellerProfile['address'] ?? ''}');
    final phone = TextEditingController(text: '${FoodMerchantAccess.sellerProfile['phone'] ?? ''}');
    final logoUrl = TextEditingController();
    final coverUrl = TextEditingController();
    bool saving = false;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Store profile'),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(controller: storeName, decoration: const InputDecoration(labelText: 'Store name *')),
                  TextField(controller: description, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Store description')),
                  TextField(controller: address, decoration: const InputDecoration(labelText: 'Store address')),
                  TextField(controller: phone, decoration: const InputDecoration(labelText: 'Contact phone')),
                  TextField(controller: logoUrl, decoration: const InputDecoration(labelText: 'Logo image URL (HTTPS)')),
                  TextField(controller: coverUrl, decoration: const InputDecoration(labelText: 'Cover image URL (HTTPS)')),
                ]),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(
                onPressed: saving ? null : () async {
                  if (storeName.text.trim().length < 2) return;
                  setDialogState(() => saving = true);
                  try {
                    final response = await http.put(
                      _uri('/api/marketplace/seller/store'),
                      headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
                      body: jsonEncode({
                        'storefrontId': _storefrontId, 'storeName': storeName.text.trim(), 'description': description.text.trim(),
                        'address': address.text.trim(), 'phone': phone.text.trim(),
                        'logoUrl': logoUrl.text.trim(), 'coverUrl': coverUrl.text.trim(),
                      }),
                    );
                    final body = jsonDecode(response.body);
                    if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
                      throw Exception(body is Map ? body['message'] ?? 'Unable to save store' : 'Unable to save store');
                    }
                    FoodMerchantAccess.sellerProfile['storeName'] = storeName.text.trim();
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

  Future<void> _showAddProduct() async {
    final name = TextEditingController();
    final description = TextEditingController();
    final price = TextEditingController();
    final stock = TextEditingController();
    final make = TextEditingController();
    final model = TextEditingController();
    final year = TextEditingController();
    final mileage = TextEditingController();
    final transmission = TextEditingController();
    final fuel = TextEditingController();
    final condition = TextEditingController(text: 'used');
    final bodyStyle = TextEditingController();
    final exteriorColor = TextEditingController();
    final engineCapacity = TextEditingController();
    final registrationStatus = TextEditingController();
    final sizes = TextEditingController();
    final brand = TextEditingController();
    final subcategory = TextEditingController();
    final imageUrls = <String>[];
    bool busy = false;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: !busy,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            final isAuto = _category == 'automobiles';
            return AlertDialog(
              backgroundColor: Colors.black,
              surfaceTintColor: Colors.black,
              title: Text(isAuto ? 'List a vehicle' : 'Add a product'),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Align(alignment: Alignment.centerLeft, child: Chip(label: Text(_categoryNames[_category] ?? 'Marketplace'))),
                      TextField(controller: name, decoration: const InputDecoration(labelText: 'Product / listing title *')),
                      TextField(controller: description, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Description')),
                      TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Price (NGN) *')),
                      TextField(controller: subcategory, decoration: InputDecoration(labelText: isAuto ? 'Vehicle type (e.g. SUV, Sedan)' : 'Subcategory')),
                      TextField(controller: brand, decoration: const InputDecoration(labelText: 'Brand (optional)')),
                      if (isAuto) ...[
                        const Divider(height: 24),
                        const Align(alignment: Alignment.centerLeft, child: Text('Vehicle details', style: TextStyle(fontWeight: FontWeight.bold))),
                        TextField(controller: make, decoration: const InputDecoration(labelText: 'Make * (e.g. Toyota)')),
                        TextField(controller: model, decoration: const InputDecoration(labelText: 'Model * (e.g. Camry)')),
                        TextField(controller: year, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Year')),
                        TextField(controller: mileage, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Mileage (km)')),
                        TextField(controller: transmission, decoration: const InputDecoration(labelText: 'Transmission (Automatic / Manual)')),
                        TextField(controller: fuel, decoration: const InputDecoration(labelText: 'Fuel type')),
                        TextField(controller: bodyStyle, decoration: const InputDecoration(labelText: 'Body style (e.g. SUV, Sedan)')),
                        TextField(controller: exteriorColor, decoration: const InputDecoration(labelText: 'Exterior colour')),
                        TextField(controller: engineCapacity, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Engine capacity (cc)')),
                        TextField(controller: registrationStatus, decoration: const InputDecoration(labelText: 'Registration status')),
                        DropdownButtonFormField<String>(
                          value: condition.text,
                          decoration: const InputDecoration(labelText: 'Condition'),
                          items: const [
                            DropdownMenuItem(value: 'new', child: Text('New')),
                            DropdownMenuItem(value: 'used', child: Text('Used')),
                            DropdownMenuItem(value: 'foreign_used', child: Text('Foreign used')),
                          ],
                          onChanged: (v) => condition.text = v ?? 'used',
                        ),
                      ] else if (_category == 'fashion') ...[
                        TextField(controller: sizes, decoration: const InputDecoration(labelText: 'Sizes (comma separated)')),
                      ],
                      TextField(controller: stock, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Stock quantity (optional)')),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: busy ? null : () async {
                              final image = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 82, maxWidth: 1800);
                              if (image == null) return;
                              setDialogState(() => busy = true);
                              try {
                                imageUrls.add(await _uploadImage(image));
                              } catch (e) {
                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                              } finally {
                                setDialogState(() => busy = false);
                              }
                            },
                            icon: const Icon(Icons.add_photo_alternate_outlined),
                            label: const Text('Add image'),
                          ),
                          const SizedBox(width: 8),
                          Text('${imageUrls.length} image(s) added'),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text('Use clear product photographs. Images are uploaded to GiftPay marketplace storage.', style: TextStyle(fontSize: 12, color: Colors.grey)),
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
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a product name and valid price.')));
                      return;
                    }
                    if (isAuto && (make.text.trim().isEmpty || model.text.trim().isEmpty)) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vehicle make and model are required.')));
                      return;
                    }
                    setDialogState(() => busy = true);
                    try {
                      final attributes = <String, dynamic>{};
                      if (brand.text.trim().isNotEmpty) attributes['brand'] = brand.text.trim();
                      if (isAuto) {
                        attributes.addAll({
                          'make': make.text.trim(), 'model': model.text.trim(),
                          if (year.text.trim().isNotEmpty) 'year': int.tryParse(year.text.trim()),
                          if (mileage.text.trim().isNotEmpty) 'mileage': int.tryParse(mileage.text.trim()),
                          if (transmission.text.trim().isNotEmpty) 'transmission': transmission.text.trim(),
                          if (fuel.text.trim().isNotEmpty) 'fuelType': fuel.text.trim(),
                          'condition': condition.text,
                        });
                      }
                      if (_category == 'fashion' && sizes.text.trim().isNotEmpty) {
                        attributes['sizes'] = sizes.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
                      }
                      final body = <String, dynamic>{
                        'name': name.text.trim(), 'description': description.text.trim(),
                        'storefrontId': _storefrontId, 'category': _category, 'subcategory': subcategory.text.trim(),
                        'price': parsedPrice, 'currency': 'NGN', 'images': imageUrls,
                        'attributes': attributes,
                        if (stock.text.trim().isNotEmpty) 'stockQuantity': int.tryParse(stock.text.trim()),
                      };
                      final response = await http.post(
                        _uri('/api/marketplace/seller/products'),
                        headers: {'Authorization': 'Bearer ${await _token()}', 'Content-Type': 'application/json'},
                        body: jsonEncode(body),
                      );
                      final result = jsonDecode(response.body);
                      if (response.statusCode < 200 || response.statusCode >= 300 || result is! Map || result['status'] != true) {
                        throw Exception(result is Map ? result['message'] ?? 'Unable to publish product' : 'Unable to publish product');
                      }
                      if (!mounted) return;
                      Navigator.pop(dialogContext);
                      await _loadProducts();
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Product published to GiftPay Marketplace.')));
                    } catch (e) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                      setDialogState(() => busy = false);
                    }
                  },
                  child: Text(busy ? 'Saving…' : 'Publish listing'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      for (final c in [name, description, price, stock, make, model, year, mileage, transmission, fuel, condition, bodyStyle, exteriorColor, engineCapacity, registrationStatus, sizes, brand, subcategory]) {
        c.dispose();
      }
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
    final details = vehicle
        ? '${attributes['make'] ?? ''} ${attributes['model'] ?? ''} ${attributes['year'] ?? ''} • ${attributes['mileage'] ?? 'Mileage not specified'} km'
        : '${product['subcategory'] ?? product['categoryName'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white.withOpacity(.06), borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.white12)),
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
          Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _muted, fontSize: 11)),
          const SizedBox(height: 5),
          Text('₦${product['price'] ?? 0}', style: const TextStyle(color: _cyan, fontWeight: FontWeight.w900)),
        ])),
        Switch(value: product['active'] == true, onChanged: (v) => _toggleProduct(product, v)),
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
