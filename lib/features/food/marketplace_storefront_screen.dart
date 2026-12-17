import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/features/food/food_ordering_screen.dart';
import 'package:utilityhub/features/food/marketplace_product_detail_screen.dart';
import 'package:utilityhub/features/food/marketplace_formatters.dart';

/// Public customer-facing storefront for an approved GiftPay marketplace seller.
/// The [storeId] may be a merchantStorefronts document ID or a legacy food
/// merchant UID, matching GET /api/marketplace/store/:uid.
class MarketplaceStorefrontScreen extends StatefulWidget {
  final String storeId;
  final void Function(Map<String, dynamic> product, int quantity) onAddToCart;
  final VoidCallback onOpenCart;

  const MarketplaceStorefrontScreen({
    super.key,
    required this.storeId,
    required this.onAddToCart,
    required this.onOpenCart,
  });

  @override
  State<MarketplaceStorefrontScreen> createState() =>
      _MarketplaceStorefrontScreenState();
}

class _MarketplaceStorefrontScreenState
    extends State<MarketplaceStorefrontScreen> {
  static const _bg = Color(0xFF080C14);
  static const _surface = Color(0xFF111B2A);
  static const _cyan = Color(0xFF67E8F9);
  static const _muted = Color(0xFF9CA8B8);

  final TextEditingController _search = TextEditingController();
  Map<String, dynamic> _store = {};
  List<Map<String, dynamic>> _products = [];
  bool _loading = true;
  String? _error;

  Uri _uri() => Uri.parse(
        ApiConfig.api('/api/marketplace/store/${Uri.encodeComponent(widget.storeId)}'),
      );

  @override
  void initState() {
    super.initState();
    _loadStore();
    _search.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadStore() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await http.get(
        _uri(),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 25));
      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        throw Exception('The store returned an invalid response.');
      }
      if (response.statusCode < 200 || response.statusCode >= 300 ||
          decoded is! Map || decoded['status'] != true) {
        throw Exception(decoded is Map
            ? '${decoded['message'] ?? 'Unable to load this store.'}'
            : 'Unable to load this store.');
      }
      final rawStore = decoded['store'];
      final rawProducts = decoded['products'];
      if (!mounted) return;
      setState(() {
        _store = rawStore is Map
            ? Map<String, dynamic>.from(rawStore)
            : <String, dynamic>{};
        _products = rawProducts is List
            ? rawProducts.whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item)).toList()
            : <Map<String, dynamic>>[];
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _visibleProducts {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return _products;
    return _products.where((product) {
      final attributes = product['attributes'] is Map
          ? (product['attributes'] as Map).values.join(' ')
          : '';
      final haystack = '${product['name'] ?? ''} ${product['description'] ?? ''} '
          '${product['subcategory'] ?? ''} $attributes'.toLowerCase();
      return haystack.contains(query);
    }).toList();
  }

  String _categoryLabel(String raw) {
    const labels = {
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
    return labels[raw] ?? 'GiftPay Marketplace';
  }

  String _imageFor(Map<String, dynamic> product) {
    final images = product['images'];
    if (images is List) {
      for (final value in images) {
        final url = '$value'.trim();
        if (url.startsWith('https://')) return url;
      }
    }
    final image = '${product['imageUrl'] ?? ''}'.trim();
    return image.startsWith('https://') ? image : '';
  }

  Future<void> _openProduct(Map<String, dynamic> product) async {
    final isFood = product['isFoodMenuItem'] == true || product['source'] == 'food';
    if (isFood) {
      final id = '${product['id'] ?? product['foodMenuItemId'] ?? ''}'.trim();
      if (id.isEmpty) return;
      final quantity = await Navigator.of(context).push<int>(
        MaterialPageRoute<int>(
          builder: (_) => FoodItemDetailScreen(
            item: product,
            initialQuantity: 1,
          ),
        ),
      );
      if (!mounted || quantity == null || quantity < 1) return;
      widget.onAddToCart(
        {...product, 'source': 'food', 'isFoodMenuItem': true},
        quantity.clamp(1, 50).toInt(),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Food item added to your shopping cart.')),
      );
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MarketplaceProductDetailScreen(
          product: product,
          onAddToCart: widget.onAddToCart,
          onOpenCart: widget.onOpenCart,
        ),
      ),
    );
  }

  Widget _storeHeader() {
    final name = '${_store['storeName'] ?? 'GiftPay Store'}';
    final cover = '${_store['coverUrl'] ?? ''}'.trim();
    final logo = '${_store['logoUrl'] ?? ''}'.trim();
    final category = '${_store['category'] ?? ''}';
    final description = '${_store['description'] ?? ''}'.trim();
    final address = '${_store['address'] ?? ''}'.trim();
    final phone = '${_store['phone'] ?? ''}'.trim();

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 14, 14, 8),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white10),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          height: 150,
          width: double.infinity,
          child: Stack(fit: StackFit.expand, children: [
            if (cover.startsWith('https://'))
              Image.network(cover, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(color: const Color(0xFF17243A))),
            if (!cover.startsWith('https://'))
              Container(color: const Color(0xFF17243A)),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withOpacity(.08), Colors.black.withOpacity(.62)],
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 23,
                  fontWeight: FontWeight.w900, shadows: [Shadow(color: Colors.black54, blurRadius: 8)])),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Transform.translate(
              offset: const Offset(0, -24),
              child: Container(
                width: 68,
                height: 68,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(color: _surface, borderRadius: BorderRadius.circular(16)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: logo.startsWith('https://')
                      ? Image.network(logo, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.storefront, color: _cyan, size: 34))
                      : const Icon(Icons.storefront, color: _cyan, size: 34),
                ),
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_categoryLabel(category), style: const TextStyle(color: _cyan, fontWeight: FontWeight.w800, fontSize: 12)),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(description, style: const TextStyle(color: Colors.white70, height: 1.45)),
                ],
                if (address.isNotEmpty || phone.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  if (address.isNotEmpty)
                    _infoRow(Icons.location_on_outlined, address),
                  if (phone.isNotEmpty)
                    _infoRow(Icons.phone_outlined, phone),
                ],
                const SizedBox(height: 12),
                Row(children: [
                  const Icon(Icons.inventory_2_outlined, size: 16, color: _muted),
                  const SizedBox(width: 7),
                  Text('${_products.length} active listing${_products.length == 1 ? '' : 's'}',
                    style: const TextStyle(color: _muted, fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _infoRow(IconData icon, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 16, color: _muted),
      const SizedBox(width: 8),
      Expanded(child: Text(value, style: const TextStyle(color: _muted, fontSize: 12))),
    ]),
  );

  Widget _productCard(Map<String, dynamic> product) {
    final image = _imageFor(product);
    final price = num.tryParse('${product['price'] ?? 0}')?.toDouble() ?? 0;
    final name = '${product['name'] ?? 'Marketplace item'}';
    final subtitle = '${product['subcategory'] ?? product['categoryName'] ?? ''}';
    final isFood = product['isFoodMenuItem'] == true || product['source'] == 'food';
    final stock = int.tryParse('${product['stockQuantity'] ?? ''}');
    final unavailable = product['inStock'] == false || (stock != null && stock <= 0);

    return InkWell(
      onTap: () => _openProduct(product),
      borderRadius: BorderRadius.circular(15),
      child: Container(
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: Colors.white10),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: SizedBox(width: double.infinity, child: image.isEmpty
                ? const ColoredBox(color: Color(0xFF1E293B), child: Center(child: Icon(Icons.inventory_2_outlined, color: _muted, size: 38)))
                : Image.network(image, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF1E293B), child: Center(child: Icon(Icons.broken_image_outlined, color: _muted, size: 38)))),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 10)),
              ],
              const SizedBox(height: 6),
              Text(formatMarketplaceNgn(price),
                style: const TextStyle(color: _cyan, fontWeight: FontWeight.w900, fontSize: 14)),
              const SizedBox(height: 7),
              SizedBox(width: double.infinity, height: 32,
                child: OutlinedButton(
                  onPressed: unavailable ? null : () => _openProduct(product),
                  style: OutlinedButton.styleFrom(foregroundColor: _cyan,
                    side: const BorderSide(color: _cyan), padding: EdgeInsets.zero),
                  child: Text(unavailable ? 'Unavailable' : (isFood ? 'View & order' : 'View product'),
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final products = _visibleProducts;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: const Text('Storefront', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          IconButton(onPressed: widget.onOpenCart, tooltip: 'Open cart', icon: const Icon(Icons.shopping_cart_outlined)),
          IconButton(onPressed: _loadStore, tooltip: 'Refresh store', icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _cyan))
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.store_mall_directory_outlined, color: _muted, size: 48),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 14),
                    FilledButton.icon(onPressed: _loadStore, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                  ]),
                ))
              : RefreshIndicator(
                  onRefresh: _loadStore,
                  color: _cyan,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(child: _storeHeader()),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                          child: TextField(
                            controller: _search,
                            style: const TextStyle(color: Colors.white),
                            decoration: InputDecoration(
                              hintText: 'Search this store',
                              hintStyle: const TextStyle(color: _muted),
                              prefixIcon: const Icon(Icons.search, color: _muted),
                              filled: true,
                              fillColor: _surface,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                              contentPadding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                          child: Row(children: [
                            const Expanded(child: Text('Available products', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900))),
                            Text('${products.length} found', style: const TextStyle(color: _muted, fontSize: 12)),
                          ]),
                        ),
                      ),
                      if (products.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Text(_search.text.trim().isEmpty
                                ? 'This store has no active listings yet.'
                                : 'No products match your search.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: _muted)),
                          )),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                          sliver: SliverGrid(
                            delegate: SliverChildBuilderDelegate(
                              (_, index) => _productCard(products[index]),
                              childCount: products.length,
                            ),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: MediaQuery.sizeOf(context).width >= 1100
                                  ? 5
                                  : MediaQuery.sizeOf(context).width >= 800
                                      ? 4
                                      : MediaQuery.sizeOf(context).width >= 560
                                          ? 3 : 2,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                              childAspectRatio: .68,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }
}
