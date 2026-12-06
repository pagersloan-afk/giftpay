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
  }

  Future<void> _load() async {
    if (mounted) {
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
      if (mounted) {
        setState(() {
          _orders = rows is List
              ? rows
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList()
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
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _confirmDelivery(String orderId) async {
    try {
      final response = await http.post(
        _uri('/api/marketplace/orders/$orderId/confirm-delivery'),
        headers: {
          'Authorization': 'Bearer ${await _token()}',
          'Content-Type': 'application/json',
        },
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Delivery confirmed.')));
      }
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
            : _orders.isEmpty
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
                  itemCount: _orders.length,
                  itemBuilder: (context, index) {
                    final order = _orders[index];
                    final status = '${order['status'] ?? 'placed'}';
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
                            if (status == 'delivered_pending_confirmation')
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: orderId.isEmpty
                                        ? null
                                        : () => _confirmDelivery(orderId),
                                    icon: const Icon(
                                      Icons.check_circle_outline,
                                    ),
                                    label: const Text(
                                      'Confirm I received this order',
                                    ),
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
