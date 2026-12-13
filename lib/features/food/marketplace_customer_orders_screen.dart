import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/widgets/giftpay_background.dart';

class MarketplaceCustomerOrdersScreen extends StatefulWidget {
  const MarketplaceCustomerOrdersScreen({super.key});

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
      final response = await http.get(
        _uri('/api/marketplace/orders'),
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
      if (mounted) {
        setState(() {
          _orders = rows is List
              ? rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : [];
          _checkouts = checkoutRows is List
              ? checkoutRows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
              : [];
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

  Future<void> _confirmDelivery(String orderId) async {
    final codeController = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm order delivery'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Enter the six-digit code shown in your order receipt. Only confirm after you have received the order.'),
            const SizedBox(height: 14),
            TextField(
              controller: codeController,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'Six-digit delivery code',
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final value = codeController.text.trim();
              if (RegExp(r'^\d{6}$').hasMatch(value)) Navigator.pop(dialogContext, value);
            },
            child: const Text('Confirm receipt'),
          ),
        ],
      ),
    );
    codeController.dispose();
    if (code == null) return;

    try {
      final response = await http.post(
        _uri('/api/marketplace/orders/$orderId/confirm-delivery'),
        headers: {
          'Authorization': 'Bearer ${await _token()}',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'deliveryCode': code}),
      );
      final body = jsonDecode(response.body);
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          body is! Map ||
          body['status'] != true) {
        throw Exception(
          body is Map
              ? body['message'] ?? 'Unable to confirm delivery'
              : 'Unable to confirm delivery',
        );
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Delivery confirmed. Merchant funds have been released.')),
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
              const Text('Share this code with the merchant only after your order arrives.'),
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
        title: const Text('My marketplace orders'),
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
                            Row(children: [const Expanded(child: Text('CUSTOMER RECEIPT', style: TextStyle(color: _cyan, fontWeight: FontWeight.w900, letterSpacing: 1))), Text('₦${checkout['total'] ?? 0}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17))]),
                            const SizedBox(height: 6),
                            Text('Checkout ${checkoutId.length > 12 ? checkoutId.substring(0, 12) : checkoutId}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text('Overall status: $checkoutStatus • Payment: $checkoutPayment', style: const TextStyle(color: _muted, fontSize: 12)),
                            const Divider(color: Colors.white24, height: 20),
                            Text('Subtotal: ₦${checkout['subtotal'] ?? 0}', style: const TextStyle(color: _muted, fontSize: 12)),
                            Text('Delivery: ₦${checkout['deliveryFee'] ?? 0}', style: const TextStyle(color: _muted, fontSize: 12)),
                            const SizedBox(height: 8),
                            for (final raw in checkoutItems.whereType<Map>())
                              Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(children: [Expanded(child: Text('${raw['quantity'] ?? 1} × ${raw['name'] ?? 'Item'}', style: const TextStyle(color: Colors.white70))), Text('₦${raw['lineTotal'] ?? 0}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))])),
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
                                  '₦${order['subtotal'] ?? 0}',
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
                                  'Tracking: $trackingNumber',
                                  style: const TextStyle(color: Colors.white70),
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
                            if (!['delivered', 'cancelled'].contains(status) && paymentStatus == 'reserved') ...[
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    onPressed: orderId.isEmpty ? null : () => _showDeliveryCode(orderId),
                                    icon: const Icon(Icons.password),
                                    label: const Text('View delivery confirmation code'),
                                  ),
                                ),
                              ),
                            ],
                            if (status == 'delivered_pending_confirmation')
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: orderId.isEmpty ? null : () => _confirmDelivery(orderId),
                                    icon: const Icon(Icons.check_circle_outline),
                                    label: const Text('Confirm I received this order'),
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
