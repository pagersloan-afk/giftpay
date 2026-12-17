import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/widgets/giftpay_background.dart';
import 'package:utilityhub/features/food/marketplace_formatters.dart';

class MarketplaceCustomerOrdersScreen extends StatefulWidget {
  final String? checkoutId;

  const MarketplaceCustomerOrdersScreen({super.key, this.checkoutId});

  @override
  State<MarketplaceCustomerOrdersScreen> createState() =>
      _MarketplaceCustomerOrdersScreenState();
}

class _MarketplaceCustomerOrdersScreenState
    extends State<MarketplaceCustomerOrdersScreen> {
  static const _navy = Color(0xFF0F172A);
  static const _cyan = Color(0xFF67E8F9);
  static const _muted = Color(0xFF94A3B8);

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _checkouts = [];
  Timer? _statusRefreshTimer;
  bool _fetching = false;

  Uri _uri(String path) => Uri.parse(ApiConfig.api(path));

  Future<String> _token() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw Exception('Please sign in again.');
    }

    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw Exception('Authentication token unavailable.');
    }
    return token;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _statusRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _statusRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;
    if (mounted && !silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final requestedCheckoutId = widget.checkoutId?.trim();
      final endpoint = requestedCheckoutId != null && requestedCheckoutId.isNotEmpty
          ? '/api/marketplace/orders/checkout/${Uri.encodeComponent(requestedCheckoutId)}'
          : '/api/marketplace/orders';
      final response = await http.get(
        _uri(endpoint),
        headers: {
          'Authorization': 'Bearer ${await _token()}',
          'Accept': 'application/json',
        },
      );

      final body = jsonDecode(response.body);
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          body is! Map ||
          body['status'] != true) {
        throw Exception(
          body is Map
              ? body['message'] ?? 'Unable to load orders'
              : 'Unable to load orders',
        );
      }

      final rows = body['orders'];
      final checkoutRows = body['checkouts'];
      final singleCheckout = body['checkout'];
      if (mounted) {
        setState(() {
          _orders = rows is List
              ? rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : [];
          if (singleCheckout is Map) {
            _checkouts = [Map<String, dynamic>.from(singleCheckout)];
          } else {
            _checkouts = checkoutRows is List
                ? checkoutRows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                : [];
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    } finally {
      _fetching = false;
      if (mounted && !silent) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _cancelOrder(String orderId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: const Text(
          'You can cancel only before the seller accepts the order. The reserved amount will be returned to your GiftPay wallet and tracked stock will be restored.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep order'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final response = await http.post(
        _uri('/api/marketplace/orders/$orderId/cancel'),
        headers: {
          'Authorization': 'Bearer ${await _token()}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'reason': 'Customer requested cancellation'}),
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          body is! Map ||
          body['status'] != true) {
        throw Exception(
          body is Map ? body['message'] ?? 'Unable to cancel order' : 'Unable to cancel order',
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Order cancelled and wallet refund processed.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _showDeliveryCode(String orderId) async {
    try {
      final response = await http.get(
        _uri('/api/marketplace/orders/$orderId/delivery-code'),
        headers: {
          'Authorization': 'Bearer ${await _token()}',
          'Accept': 'application/json',
        },
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 || body is! Map || body['status'] != true) {
        throw Exception(body is Map ? body['message'] ?? 'Unable to retrieve delivery code' : 'Unable to retrieve delivery code');
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Your delivery confirmation code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${body['deliveryCode']}', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 6)),
              const SizedBox(height: 8),
              const Text('Share this code with the seller only after the order is physically delivered. Do not share it before handover.'),
            ],
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _showTracking(Map<String, dynamic> order) async {
    final trackingNumber = '${order['trackingNumber'] ?? ''}'.trim();
    final courierName = '${order['courierName'] ?? ''}'.trim();
    final history = order['statusHistory'] is List
        ? (order['statusHistory'] as List).whereType<Map>().toList()
        : <Map>[];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Track your GiftPay order'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (trackingNumber.isNotEmpty) ...[
                  const Text('GiftPay tracking reference', style: TextStyle(color: _muted, fontSize: 12)),
                  const SizedBox(height: 4),
                  SelectableText(
                    trackingNumber,
                    style: const TextStyle(color: _cyan, fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: 1),
                  ),
                  const SizedBox(height: 10),
                ],
                if (courierName.isNotEmpty)
                  Text('Courier: $courierName', style: const TextStyle(color: _muted)),
                const SizedBox(height: 12),
                const Text('Order progress', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                if (history.isEmpty)
                  const Text('No tracking updates have been added yet.', style: TextStyle(color: _muted))
                else
                  for (final event in history.reversed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 3),
                            child: Icon(Icons.check_circle, color: _cyan, size: 16),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_label('${event['status'] ?? 'Update'}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                                if ('${event['note'] ?? ''}'.trim().isNotEmpty)
                                  Text('${event['note']}', style: const TextStyle(color: _muted, fontSize: 12)),
                                if ('${event['at'] ?? ''}'.trim().isNotEmpty)
                                  Text(
                                    DateTime.tryParse('${event['at']}')?.toLocal().toString() ?? '${event['at']}',
                                    style: const TextStyle(color: _muted, fontSize: 11),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                const SizedBox(height: 4),
                const Text(
                  'This is GiftPay order-status tracking. Live GPS or third-party courier tracking is available only when the courier provides an integration.',
                  style: TextStyle(color: _muted, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ],
      ),
    );
  }

  String _label(String value) => value
      .replaceAll('_', ' ')
      .split(' ')
      .map((s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}')
      .join(' ');

  int _step(String status) =>
      const {
        'pending': 0,
        'placed': 0,
        'processing': 1,
        'ready_for_pickup': 2,
        'shipped': 3,
        'delivered_pending_confirmation': 4,
        'delivered': 4,
      }[status] ??
      0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(widget.checkoutId?.trim().isNotEmpty == true ? 'Marketplace order receipt' : 'My marketplace orders'),
        backgroundColor: _navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: GiftPayBackground(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.white),
                ),
              )
            : _orders.isEmpty && _checkouts.isEmpty
            ? const Center(
                child: Text(
                  'Your marketplace orders will appear here.',
                  style: TextStyle(color: _muted),
                ),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _checkouts.length + _orders.length,
                  itemBuilder: (context, index) {
                    if (index < _checkouts.length) {
                      final checkout = _checkouts[index];
                      final checkoutId = '${checkout['id'] ?? ''}';
                      final checkoutItems = checkout['items'] is List ? checkout['items'] as List : const [];
                      final checkoutStatus = _label('${checkout['status'] ?? 'placed'}');
                      final checkoutPayment = _label('${checkout['paymentStatus'] ?? 'reserved'}');
                      return Card(
                        color: const Color(0xFF14243A),
                        margin: const EdgeInsets.only(bottom: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: _cyan, width: .7)),
                        child: Padding(
                          padding: const EdgeInsets.all(15),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [const Expanded(child: Text('CUSTOMER RECEIPT', style: TextStyle(color: _cyan, fontWeight: FontWeight.w900, letterSpacing: 1))), Text(formatMarketplaceNgn(checkout['total']), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17))]),
                            const SizedBox(height: 6),
                            Text('Checkout ${checkoutId.length > 12 ? checkoutId.substring(0, 12) : checkoutId}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text('Overall status: $checkoutStatus • Payment: $checkoutPayment', style: const TextStyle(color: _muted, fontSize: 12)),
                            const Divider(color: Colors.white24, height: 20),
                            Text('Subtotal: ${formatMarketplaceNgn(checkout['subtotal'])}', style: const TextStyle(color: _muted, fontSize: 12)),
                            Text('Delivery: ${formatMarketplaceNgn(checkout['deliveryFee'])}', style: const TextStyle(color: _muted, fontSize: 12)),
                            const SizedBox(height: 8),
                            for (final raw in checkoutItems.whereType<Map>())
                              Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(children: [Expanded(child: Text('${raw['quantity'] ?? 1} × ${raw['name'] ?? 'Item'}', style: const TextStyle(color: Colors.white70))), Text(formatMarketplaceNgn(raw['lineTotal']), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))])),
                            const SizedBox(height: 6),
                            Text('${checkout['sellerCount'] ?? 0} seller fulfilment order(s) • Reserved payment is released only after delivery confirmation.', style: const TextStyle(color: _muted, fontSize: 11)),
                          ]),
                        ),
                      );
                    }
                    final order = _orders[index - _checkouts.length];
                    final status = '${order['status'] ?? 'pending'}';
                    final paymentStatus =
                        (order['paymentStatus'] ?? 'unknown').toString();
                    final items = order['items'] is List
                        ? order['items'] as List
                        : const [];

                    final orderId = '${order['id'] ?? ''}';
                    final shortOrderId = orderId.substring(
                      0,
                      orderId.length.clamp(0, 10),
                    );

                    final courierName = '${order['courierName'] ?? ''}';
                    final trackingNumber = '${order['trackingNumber'] ?? ''}';
                    final deliveryNote = '${order['deliveryNote'] ?? ''}';

                    return Card(
                      color: _navy.withValues(alpha: 0.94),
                      margin: const EdgeInsets.only(bottom: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: Colors.white12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(15),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${order['storeName'] ?? 'Seller'}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                Text(
                                  formatMarketplaceNgn(order['subtotal']),
                                  style: const TextStyle(
                                    color: _cyan,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Order $shortOrderId • ${_label(status)}',
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              paymentStatus == 'reserved'
                                  ? 'Payment: funds reserved in your GiftPay wallet'
                                  : 'Payment: ${_label(paymentStatus)}',
                              style: const TextStyle(color: _muted, fontSize: 11),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: List.generate(
                                5,
                                (i) => Expanded(
                                  child: Container(
                                    height: 4,
                                    margin: const EdgeInsets.only(right: 3),
                                    decoration: BoxDecoration(
                                      color: i <= _step(status)
                                          ? _cyan
                                          : Colors.white12,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: items.map((item) {
                                final name = item is Map
                                    ? item['name']
                                    : 'Item';
                                final quantity = item is Map
                                    ? item['quantity']
                                    : '';
                                return Chip(
                                  label: Text(
                                    '$name ×$quantity',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  backgroundColor: Colors.white10,
                                  labelStyle: const TextStyle(
                                    color: Colors.white,
                                  ),
                                );
                              }).toList(),
                            ),
                            if (courierName.isNotEmpty ||
                                trackingNumber.isNotEmpty) ...[
                              const Divider(color: Colors.white12),
                              if (courierName.isNotEmpty)
                                Text(
                                  'Courier: $courierName',
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              if (trackingNumber.isNotEmpty)
                                Text(
                                  'GiftPay tracking reference: $trackingNumber',
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              if (trackingNumber.isNotEmpty)
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () => _showTracking(order),
                                    icon: const Icon(Icons.local_shipping_outlined, size: 17),
                                    label: const Text('Track item'),
                                  ),
                                ),
                            ],
                            if (deliveryNote.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  deliveryNote,
                                  style: const TextStyle(color: _muted),
                                ),
                              ),
                            if (order['statusHistory'] is List) ...[
                              const Divider(color: Colors.white12),
                              for (final history
                                  in (order['statusHistory'] as List).reversed
                                      .take(4))
                                if (history is Map)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '${_label('${history['status'] ?? ''}')}${'${history['note'] ?? ''}'.isNotEmpty ? ' — ${history['note']}' : ''}',
                                      style: const TextStyle(
                                        color: _muted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                            ],
                            if (status == 'delivered_pending_confirmation' && paymentStatus == 'reserved') ...[
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    onPressed: orderId.isEmpty ? null : () => _showDeliveryCode(orderId),
                                    icon: const Icon(Icons.password),
                                    label: const Text('Show delivery code to seller'),
                                  ),
                                ),
                              ),
                              const Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text(
                                  'The seller must enter this code in their GiftPay account to verify delivery and release settlement.',
                                  style: TextStyle(color: _muted, fontSize: 11),
                                ),
                              ),
                            ],
                            if (['pending', 'placed'].contains(status) && paymentStatus == 'reserved')
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: TextButton.icon(
                                    onPressed: orderId.isEmpty ? null : () => _cancelOrder(orderId),
                                    icon: const Icon(Icons.cancel_outlined),
                                    label: const Text('Cancel order'),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}
