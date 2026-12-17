import 'package:flutter/material.dart';
import 'package:utilityhub/features/food/food_customer_messages_screen.dart';
import 'package:utilityhub/features/food/marketplace_storefront_screen.dart';
import 'package:utilityhub/features/food/marketplace_formatters.dart';

/// Shared customer detail page for every non-food marketplace category.
/// It reuses the established GiftPay food-chat Firestore conversation model,
/// tagging each conversation with the selected storefront and category.
class MarketplaceProductDetailScreen extends StatefulWidget {
  final Map<String, dynamic> product;
  final void Function(Map<String, dynamic> product, int quantity) onAddToCart;
  final VoidCallback onOpenCart;

  const MarketplaceProductDetailScreen({
    super.key,
    required this.product,
    required this.onAddToCart,
    required this.onOpenCart,
  });

  @override
  State<MarketplaceProductDetailScreen> createState() =>
      _MarketplaceProductDetailScreenState();
}

class _MarketplaceProductDetailScreenState
    extends State<MarketplaceProductDetailScreen> {
  static const _bg = Color(0xFF080C14);
  static const _surface = Color(0xFF111B2A);
  static const _cyan = Color(0xFF67E8F9);
  static const _muted = Color(0xFF9CA8B8);

  int _quantity = 1;
  int _imageIndex = 0;
  late final PageController _imagePageController;

  @override
  void initState() {
    super.initState();
    _imagePageController = PageController();
  }

  @override
  void dispose() {
    _imagePageController.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _product => widget.product;
  String get _name => '${_product['name'] ?? 'Marketplace item'}';
  String get _category => '${_product['category'] ?? ''}';
  String get _merchantUid => '${_product['merchantUid'] ?? ''}';
  String get _storefrontId => '${_product['storefrontId'] ?? ''}';
  String get _storeName => '${_product['storeName'] ?? 'GiftPay Seller'}';
  double get _price => num.tryParse('${_product['price'] ?? 0}')?.toDouble() ?? 0;
  int? get _stock => _product['stockQuantity'] == null
      ? null
      : int.tryParse('${_product['stockQuantity']}');
  bool get _available => _product['inStock'] != false && (_stock == null || _stock! > 0);

  List<String> get _images {
    final raw = _product['images'];
    final values = raw is List ? raw.map((e) => '$e').toList() : <String>[];
    final main = '${_product['imageUrl'] ?? ''}'.trim();
    if (main.isNotEmpty && !values.contains(main)) values.insert(0, main);
    return values.where((value) => value.startsWith('https://')).toSet().toList();
  }

  String _categoryName() {
    const names = {
      'fashion': 'Fashion & Lifestyle',
      'groceries': 'Groceries & Supermarket',
      'electronics': 'Electronics & Gadgets',
      'health_medical': 'Health & Medical',
      'home_living': 'Home & Living',
      'beauty': 'Beauty & Personal Care',
      'services': 'Services & Professionals',
      'automobiles': 'Automobiles & Vehicles',
    };
    return names[_category] ?? 'GiftPay Marketplace';
  }

  String _label(String key) {
    const labels = {
      'make': 'Make', 'model': 'Model', 'year': 'Year', 'mileage': 'Mileage',
      'fuelType': 'Fuel type', 'engineCapacity': 'Engine capacity',
      'bodyStyle': 'Body style', 'exteriorColor': 'Exterior colour',
      'registrationStatus': 'Registration', 'condition': 'Condition',
      'transmission': 'Transmission', 'warranty': 'Warranty', 'brand': 'Brand',
      'sizes': 'Available sizes', 'color': 'Colour', 'colour': 'Colour',
      'material': 'Material', 'weight': 'Weight', 'dimensions': 'Dimensions',
      'capacity': 'Capacity', 'modelNumber': 'Model number',
      'compatibility': 'Compatibility', 'expiryDate': 'Expiry date',
      'manufacturer': 'Manufacturer', 'serviceType': 'Service type',
      'duration': 'Duration', 'location': 'Service location',
    };
    if (labels.containsKey(key)) return labels[key]!;
    return key.replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m[1]}')
        .replaceAll('_', ' ')
        .split(' ')
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }

  String _value(dynamic value) {
    if (value == null) return '';
    if (value is List) return value.map((e) => '$e').join(', ');
    if (value is Map) return value.entries.map((e) => '${_label('${e.key}')}: ${e.value}').join(' • ');
    if (value is bool) return value ? 'Yes' : 'No';
    return '$value'.trim();
  }

  Map<String, dynamic> get _attributes {
    final raw = _product['attributes'];
    if (raw is! Map) return {};
    final result = Map<String, dynamic>.from(raw);
    result.removeWhere((key, value) => _value(value).isEmpty);
    return result;
  }

  void _addToCart({bool buyNow = false}) {
    if (!_available) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This item is currently out of stock.')),
      );
      return;
    }
    widget.onAddToCart(_product, _quantity);
    if (buyNow) {
      Navigator.of(context).pop();
      Future<void>.delayed(const Duration(milliseconds: 200), widget.onOpenCart);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$_quantity item(s) added to your GiftPay cart.')),
      );
    }
  }

  Future<void> _openStorefront() async {
    final storefrontId = _storefrontId.trim();
    // Legacy storefront IDs are synthetic (`legacy_<category>_<uid>`), not
    // merchantStorefronts document IDs. The public endpoint accepts the
    // merchant UID for these legacy food stores.
    final storeId = storefrontId.isNotEmpty && !storefrontId.startsWith('legacy_')
        ? storefrontId
        : _merchantUid.trim();
    if (storeId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This listing is missing its storefront information.')),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MarketplaceStorefrontScreen(
          storeId: storeId,
          onAddToCart: widget.onAddToCart,
          onOpenCart: widget.onOpenCart,
        ),
      ),
    );
  }

  Future<void> _askSeller() async {
    if (_merchantUid.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Seller messaging is not available for this listing.')),
      );
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => FoodItemChatScreen(
        item: _product,
        merchantUid: _merchantUid,
        merchantName: _storeName,
        merchantLogoUrl: '${_product['storeLogoUrl'] ?? _product['logoUrl'] ?? ''}',
      ),
    ));
  }

  Widget _section(String title, Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white10),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          child,
        ]),
      );

  Widget _gallery() {
    final images = _images;
    return Column(children: [
      AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(fit: StackFit.expand, children: [
            if (images.isEmpty)
              Container(color: const Color(0xFF1E293B), child: const Icon(Icons.inventory_2_outlined, color: _muted, size: 58))
            else
              PageView.builder(
                controller: _imagePageController,
                itemCount: images.length,
                onPageChanged: (index) => setState(() => _imageIndex = index),
                itemBuilder: (_, index) => Image.network(
                  images[index], fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Container(color: const Color(0xFF1E293B), child: const Icon(Icons.broken_image_outlined, color: _muted, size: 48)),
                ),
              ),
            if (images.length > 1)
              Positioned(
                left: 8,
                right: 8,
                top: 0,
                bottom: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _galleryArrow(
                      Icons.chevron_left,
                      onPressed: _imageIndex > 0
                          ? () => _imagePageController.previousPage(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOut,
                              )
                          : null,
                    ),
                    _galleryArrow(
                      Icons.chevron_right,
                      onPressed: _imageIndex < images.length - 1
                          ? () => _imagePageController.nextPage(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOut,
                              )
                          : null,
                    ),
                  ],
                ),
              ),
            Positioned(left: 12, top: 12, child: _pill(_categoryName(), Colors.white)),
            if (_stock != null)
              Positioned(right: 12, top: 12, child: _pill(_stock! > 0 ? '$_stock available' : 'Out of stock', _stock! > 0 ? Colors.greenAccent : Colors.redAccent)),
            if (images.length > 1)
              Positioned(right: 12, bottom: 12, child: _pill('${_imageIndex + 1}/${images.length}', Colors.white)),
          ]),
        ),
      ),
      if (images.length > 1) ...[
        const SizedBox(height: 10),
        SizedBox(height: 66, child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: images.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, index) => GestureDetector(
            onTap: () => _imagePageController.animateToPage(
              index,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            ),
            child: ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.network(images[index], width: 66, height: 66, fit: BoxFit.cover)),
          ),
        )),
      ],
    ]);
  }

  Widget _galleryArrow(IconData icon, {required VoidCallback? onPressed}) {
    return Material(
      color: Colors.black.withOpacity(.62),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: icon == Icons.chevron_left ? 'Previous image' : 'Next image',
        onPressed: onPressed,
        icon: Icon(icon, color: onPressed == null ? Colors.white38 : Colors.white, size: 30),
      ),
    );
  }

  Widget _pill(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: Colors.black.withOpacity(.65), borderRadius: BorderRadius.circular(30), border: Border.all(color: color.withOpacity(.55))),
        child: Text(text, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800)),
      );

  Widget _specifications() {
    final attrs = _attributes;
    if (attrs.isEmpty) return const Text('The seller has not added additional specifications.', style: TextStyle(color: _muted));
    return Column(children: attrs.entries.map((entry) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 4, child: Text(_label(entry.key), style: const TextStyle(color: _muted, fontSize: 13))),
        Expanded(flex: 6, child: Text(_value(entry.value), textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600))),
      ]),
    )).toList());
  }

  Widget _details() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(_categoryName().toUpperCase(), style: const TextStyle(color: _cyan, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1)),
    const SizedBox(height: 8),
    Text(_name, style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w900, height: 1.15)),
    if ('${_product['subcategory'] ?? ''}'.isNotEmpty) ...[
      const SizedBox(height: 6),
      Text('${_product['subcategory']}', style: const TextStyle(color: _muted)),
    ],
    const SizedBox(height: 14),
    Text(formatMarketplaceNgn(_price), style: const TextStyle(color: _cyan, fontSize: 25, fontWeight: FontWeight.w900)),
    const SizedBox(height: 10),
    _pill(_available ? (_stock == null ? 'Available' : '$_stock in stock') : 'Out of stock', _available ? Colors.greenAccent : Colors.redAccent),
    _section('Description', Text('${_product['description'] ?? 'Contact the seller for more information about this listing.'}', style: const TextStyle(color: Colors.white70, height: 1.55))),
    _section('Product specifications', _specifications()),
    _section('Seller / Storefront', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [const Icon(Icons.storefront_outlined, color: _cyan), const SizedBox(width: 10), Expanded(child: Text(_storeName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)))]),
      if ('${_product['storeDescription'] ?? ''}'.trim().isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('${_product['storeDescription']}', style: const TextStyle(color: Colors.white70, height: 1.4)),
      ],
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: FilledButton.icon(
        onPressed: (_storefrontId.trim().isNotEmpty || _merchantUid.trim().isNotEmpty)
            ? _openStorefront : null,
        icon: const Icon(Icons.storefront_outlined),
        label: const Text('Visit this store'),
        style: FilledButton.styleFrom(backgroundColor: const Color(0xFF075985), foregroundColor: Colors.white),
      )),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, child: OutlinedButton.icon(
        onPressed: _askSeller,
        icon: const Icon(Icons.chat_bubble_outline),
        label: const Text('Ask the seller a question'),
        style: OutlinedButton.styleFrom(foregroundColor: _cyan, side: const BorderSide(color: _cyan)),
      )),
    ])),
    _section('Quantity', Row(children: [
      IconButton(onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null, icon: const Icon(Icons.remove_circle_outline, color: Colors.white)),
      Text('$_quantity', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
      IconButton(onPressed: _quantity < 50 && (_stock == null || _quantity < _stock!) ? () => setState(() => _quantity++) : null, icon: const Icon(Icons.add_circle_outline, color: _cyan)),
      const Spacer(),
      Flexible(child: Text('Subtotal: ${formatMarketplaceNgn(_price * _quantity)}', textAlign: TextAlign.end, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
    ])),
    if (_category == 'services')
      _section('Service request', const Text('Add your preferred date, time and service location in the order notes during checkout. The service provider can then contact you to confirm the arrangement.', style: TextStyle(color: Colors.white70, height: 1.45))),
    if (_category == 'automobiles')
      _section('Before you order', const Text('Ask the seller to confirm availability, inspection arrangements, ownership documents and any additional fees before checkout.', style: TextStyle(color: Colors.white70, height: 1.45))),
  ]);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _bg,
    appBar: AppBar(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white, title: const Text('Product details', style: TextStyle(fontWeight: FontWeight.w900))),
    body: LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(wide ? 28 : 16, 18, wide ? 28 : 16, 24),
        child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: wide
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 5, child: _gallery()), const SizedBox(width: 24), Expanded(flex: 5, child: _details())])
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_gallery(), const SizedBox(height: 18), _details()]),
        )),
      );
    }),
    bottomNavigationBar: SafeArea(child: Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(color: Color(0xFF0F172A), border: Border(top: BorderSide(color: Colors.white12))),
      child: Row(children: [
        Expanded(child: OutlinedButton(onPressed: _available ? () => _addToCart() : null, style: OutlinedButton.styleFrom(foregroundColor: _cyan, side: const BorderSide(color: _cyan), padding: const EdgeInsets.symmetric(vertical: 14)), child: const Text('Add to cart'))),
        const SizedBox(width: 10),
        Expanded(child: FilledButton(onPressed: _available ? () => _addToCart(buyNow: true) : null, style: FilledButton.styleFrom(backgroundColor: const Color(0xFF075985), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)), child: const Text('Buy now'))),
      ]),
    )),
  );
}
