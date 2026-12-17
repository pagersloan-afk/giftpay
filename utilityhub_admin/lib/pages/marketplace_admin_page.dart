import 'package:flutter/material.dart';

import '../services/marketplace_admin_api.dart';

class MarketplaceAdminPage extends StatelessWidget {
  const MarketplaceAdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: const Color(0xFFF5F7FB),
        appBar: AppBar(
          title: const Text('Marketplace Administration'),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(icon: Icon(Icons.dashboard_outlined), text: 'Overview'),
              Tab(icon: Icon(Icons.inventory_2_outlined), text: 'Products'),
              Tab(icon: Icon(Icons.storefront_outlined), text: 'Stores'),
              Tab(icon: Icon(Icons.receipt_long_outlined), text: 'Orders'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _MarketplaceOverviewTab(),
            _MarketplaceProductsTab(),
            _MarketplaceStoresTab(),
            _MarketplaceOrdersTab(),
          ],
        ),
      ),
    );
  }
}

class _MarketplaceOverviewTab extends StatefulWidget {
  const _MarketplaceOverviewTab();

  @override
  State<_MarketplaceOverviewTab> createState() =>
      _MarketplaceOverviewTabState();
}

class _MarketplaceOverviewTabState extends State<_MarketplaceOverviewTab> {
  late Future<Map<String, dynamic>> _future;

  @override
  void initState() {
    super.initState();
    _future = MarketplaceAdminApi.overview();
  }

  void _refresh() {
    setState(() => _future = MarketplaceAdminApi.overview());
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async => _refresh(),
      child: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _ErrorPanel(
              message: snapshot.error.toString(),
              onRetry: _refresh,
            );
          }
          final counts = snapshot.data?['counts'] is Map
              ? Map<String, dynamic>.from(snapshot.data!['counts'] as Map)
              : <String, dynamic>{};
          final metrics = <(String, String, IconData)>[
            ('Marketplace products', 'marketplaceProducts', Icons.inventory_2),
            ('Active marketplace listings', 'activeMarketplaceProducts', Icons.sell),
            ('Active food menu items', 'activeFoodMenuItems', Icons.restaurant),
            ('Storefronts', 'storefronts', Icons.storefront),
            ('Active storefronts', 'activeStorefronts', Icons.store),
            ('Pending seller applications', 'pendingSellerApplications', Icons.hourglass_top),
            ('Seller orders', 'sellerOrders', Icons.receipt_long),
            ('Open seller orders', 'openSellerOrders', Icons.local_shipping),
            ('Pending settlements', 'pendingSettlements', Icons.account_balance_wallet),
          ];
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Marketplace health',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh overview',
                    onPressed: _refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth > 1050
                      ? 3
                      : constraints.maxWidth > 650
                          ? 2
                          : 1;
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: metrics.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      mainAxisExtent: 104,
                    ),
                    itemBuilder: (context, index) {
                      final metric = metrics[index];
                      final value = counts[metric.$2];
                      return _MetricCard(
                        title: metric.$1,
                        value: value == null ? '—' : value.toString(),
                        icon: metric.$3,
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 18),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'This dashboard is an operational view, not a financial ledger. '
                    'Order and settlement figures are read-only here. Use the existing '
                    'GiftPay financial workflows for wallet adjustments or payouts.',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MarketplaceProductsTab extends StatefulWidget {
  const _MarketplaceProductsTab();

  @override
  State<_MarketplaceProductsTab> createState() =>
      _MarketplaceProductsTabState();
}

class _MarketplaceProductsTabState extends State<_MarketplaceProductsTab> {
  String _filter = 'all';
  late Future<List<Map<String, dynamic>>> _future;
  final Set<String> _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() =>
      MarketplaceAdminApi.products(status: _filter);

  void _refresh() => setState(() => _future = _load());

  Future<void> _moderate(Map<String, dynamic> product) async {
    final suspended = product['moderationStatus'] == 'suspended';
    final action = suspended ? 'restore' : 'suspend';
    final reason = await _askModerationReason(
      context,
      title: suspended ? 'Restore product listing' : 'Suspend product listing',
      requireReason: !suspended,
      explanation: suspended
          ? 'The listing will be restored to its previous active state, provided the seller is still approved and active.'
          : 'The listing will be hidden from the public marketplace. The seller and product record will be preserved.',
    );
    if (reason == null) return;
    final key = '${product['source']}:${product['id']}';
    setState(() => _busy.add(key));
    try {
      final message = await MarketplaceAdminApi.moderateProduct(
        productId: (product['id'] ?? '').toString(),
        source: (product['source'] ?? 'marketplace').toString(),
        action: action,
        reason: reason,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FilterBar(
          value: _filter,
          onChanged: (value) => setState(() {
            _filter = value;
            _future = _load();
          }),
          items: const {
            'all': 'All listings',
            'active': 'Active',
            'suspended': 'Suspended by admin',
            'archived': 'Archived',
            'inactive': 'Inactive',
          },
          onRefresh: _refresh,
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _ErrorPanel(message: snapshot.error.toString(), onRetry: _refresh);
              }
              final rows = snapshot.data ?? const <Map<String, dynamic>>[];
              if (rows.isEmpty) return const _EmptyPanel(message: 'No product listings match this filter.');
              return RefreshIndicator(
                onRefresh: () async => _refresh(),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final key = '${row['source']}:${row['id']}';
                    final isSuspended = row['moderationStatus'] == 'suspended';
                    final busy = _busy.contains(key);
                    return Card(
                      child: ListTile(
                        leading: _NetworkThumb(url: (row['imageUrl'] ?? '').toString()),
                        title: Text((row['name'] ?? 'Unnamed product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${row['categoryName'] ?? row['category'] ?? 'Marketplace'} · ${row['storeName'] ?? 'Seller'}\n'
                            '${row['currency'] ?? 'NGN'} ${row['price'] ?? 0} · ${row['status'] ?? 'unknown'}'
                            '${row['moderationReason'] == null || row['moderationReason'].toString().isEmpty ? '' : '\nReason: ${row['moderationReason']}'}',
                          ),
                        ),
                        isThreeLine: true,
                        trailing: SizedBox(
                          width: 116,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _StatusPill(label: isSuspended ? 'Suspended' : (row['status'] ?? 'Unknown').toString()),
                              const SizedBox(height: 6),
                              SizedBox(
                                height: 32,
                                width: double.infinity,
                                child: OutlinedButton(
                                  onPressed: busy ? null : () => _moderate(row),
                                  child: busy
                                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                      : Text(isSuspended ? 'Restore' : 'Suspend', style: const TextStyle(fontSize: 12)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MarketplaceStoresTab extends StatefulWidget {
  const _MarketplaceStoresTab();

  @override
  State<_MarketplaceStoresTab> createState() => _MarketplaceStoresTabState();
}

class _MarketplaceStoresTabState extends State<_MarketplaceStoresTab> {
  String _filter = 'all';
  late Future<List<Map<String, dynamic>>> _future;
  final Set<String> _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() =>
      MarketplaceAdminApi.stores(status: _filter);

  void _refresh() => setState(() => _future = _load());

  Future<void> _moderate(Map<String, dynamic> store) async {
    final suspended = store['moderationStatus'] == 'suspended';
    final action = suspended ? 'restore' : 'suspend';
    final reason = await _askModerationReason(
      context,
      title: suspended ? 'Restore storefront' : 'Suspend storefront',
      requireReason: !suspended,
      explanation: suspended
          ? 'The storefront will be reactivated only if its underlying seller approval is still valid.'
          : 'This prevents the storefront and its marketplace listings from being shown to customers. Existing orders are not changed.',
    );
    if (reason == null) return;
    final key = '${store['recordType']}:${store['id']}';
    setState(() => _busy.add(key));
    try {
      final message = await MarketplaceAdminApi.moderateStore(
        storeId: (store['id'] ?? '').toString(),
        recordType: (store['recordType'] ?? 'storefront').toString(),
        action: action,
        reason: reason,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FilterBar(
          value: _filter,
          onChanged: (value) => setState(() {
            _filter = value;
            _future = _load();
          }),
          items: const {
            'all': 'All stores',
            'active': 'Active',
            'suspended': 'Suspended / inactive',
            'pending': 'Pending',
            'rejected': 'Rejected',
          },
          onRefresh: _refresh,
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _ErrorPanel(message: snapshot.error.toString(), onRetry: _refresh);
              }
              final rows = snapshot.data ?? const <Map<String, dynamic>>[];
              if (rows.isEmpty) return const _EmptyPanel(message: 'No storefronts match this filter.');
              return RefreshIndicator(
                onRefresh: () async => _refresh(),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final key = '${row['recordType']}:${row['id']}';
                    final isSuspended = row['moderationStatus'] == 'suspended';
                    final busy = _busy.contains(key);
                    return Card(
                      child: ListTile(
                        leading: _NetworkThumb(url: (row['logoUrl'] ?? '').toString(), size: 52),
                        title: Text((row['storeName'] ?? 'Unnamed store').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '${row['category'] ?? 'Marketplace'} · ${row['status'] ?? 'unknown'}'
                            ' · ${row['isActive'] == true ? 'Active' : 'Inactive'}\n'
                            'Merchant: ${row['merchantUid'] ?? 'Unknown'}'
                            '${row['moderationReason'] == null || row['moderationReason'].toString().isEmpty ? '' : '\nReason: ${row['moderationReason']}'}',
                          ),
                        ),
                        isThreeLine: true,
                        trailing: SizedBox(
                          width: 116,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _StatusPill(label: isSuspended ? 'Suspended' : (row['status'] ?? 'Unknown').toString()),
                              const SizedBox(height: 6),
                              SizedBox(
                                height: 32,
                                width: double.infinity,
                                child: OutlinedButton(
                                  onPressed: busy || (!isSuspended && row['status'] != 'approved')
                                      ? null
                                      : () => _moderate(row),
                                  child: busy
                                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                      : Text(isSuspended ? 'Restore' : 'Suspend', style: const TextStyle(fontSize: 12)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MarketplaceOrdersTab extends StatefulWidget {
  const _MarketplaceOrdersTab();

  @override
  State<_MarketplaceOrdersTab> createState() => _MarketplaceOrdersTabState();
}

class _MarketplaceOrdersTabState extends State<_MarketplaceOrdersTab> {
  String _filter = 'all';
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() =>
      MarketplaceAdminApi.orders(status: _filter);

  void _refresh() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _FilterBar(
          value: _filter,
          onChanged: (value) => setState(() {
            _filter = value;
            _future = _load();
          }),
          items: const {
            'all': 'All orders',
            'pending': 'Pending',
            'processing': 'Processing',
            'ready_for_pickup': 'Ready for pickup',
            'shipped': 'Shipped',
            'delivered_pending_confirmation': 'Awaiting confirmation',
            'delivered': 'Delivered',
            'cancelled': 'Cancelled',
          },
          onRefresh: _refresh,
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _ErrorPanel(message: snapshot.error.toString(), onRetry: _refresh);
              }
              final rows = snapshot.data ?? const <Map<String, dynamic>>[];
              if (rows.isEmpty) return const _EmptyPanel(message: 'No marketplace orders match this filter.');
              return RefreshIndicator(
                onRefresh: () async => _refresh(),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final items = row['items'] is List ? (row['items'] as List) : const [];
                    final itemSummary = items.map((item) {
                      if (item is! Map) return '';
                      return '${item['name'] ?? 'Item'} × ${item['quantity'] ?? 0}';
                    }).where((value) => value.isNotEmpty).join(', ');
                    return Card(
                      child: ExpansionTile(
                        title: Text('${row['storeName'] ?? 'Seller'} · ${row['currency'] ?? 'NGN'} ${row['total'] ?? 0}'),
                        subtitle: Text(
                          'Order ${row['id']}\n${row['status']} · Payment: ${row['paymentStatus']} · Settlement: ${row['settlementStatus']}',
                        ),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          _DetailLine(label: 'Checkout', value: (row['checkoutId'] ?? '').toString()),
                          _DetailLine(label: 'Customer UID', value: (row['customerUid'] ?? '').toString()),
                          _DetailLine(label: 'Seller UID', value: (row['sellerUid'] ?? '').toString()),
                          _DetailLine(label: 'Items', value: itemSummary.isEmpty ? 'No item summary' : itemSummary),
                          _DetailLine(label: 'Subtotal', value: '${row['currency'] ?? 'NGN'} ${row['subtotal'] ?? 0}'),
                          _DetailLine(label: 'Delivery fee', value: '${row['currency'] ?? 'NGN'} ${row['deliveryFee'] ?? 0}'),
                          _DetailLine(label: 'Settlement amount', value: '${row['currency'] ?? 'NGN'} ${row['settlementAmount'] ?? 0}'),
                          _DetailLine(label: 'Payout status', value: (row['payoutStatus'] ?? '—').toString()),
                          _DetailLine(label: 'Created', value: _dateLabel(row['createdAt'])),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _FilterBar extends StatelessWidget {
  final String value;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;
  final VoidCallback onRefresh;

  const _FilterBar({
    required this.value,
    required this.items,
    required this.onChanged,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              value: value,
              decoration: const InputDecoration(
                labelText: 'Filter',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: items.entries
                  .map((entry) => DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ))
                  .toList(),
              onChanged: (next) {
                if (next != null) onChanged(next);
              },
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Refresh',
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;

  const _MetricCard({
    required this.title,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: Icon(icon, color: Theme.of(context).colorScheme.onPrimaryContainer),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 3),
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.black54)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  const _StatusPill({required this.label});

  @override
  Widget build(BuildContext context) {
    final value = label.toLowerCase();
    final color = value.contains('suspend') || value == 'rejected' || value == 'cancelled'
        ? Colors.red
        : value == 'approved' || value == 'published' || value == 'delivered'
            ? Colors.green
            : Colors.blueGrey;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(.10),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class _NetworkThumb extends StatelessWidget {
  final String url;
  final double size;
  const _NetworkThumb({required this.url, this.size = 48});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: url.startsWith('https://')
            ? Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }

  Widget _placeholder() => Container(
        color: Colors.blueGrey.shade50,
        child: const Icon(Icons.image_not_supported_outlined, color: Colors.blueGrey),
      );
}

class _ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorPanel({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 42, color: Colors.blueGrey),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyPanel extends StatelessWidget {
  final String message;
  const _EmptyPanel({required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(child: Text(message, textAlign: TextAlign.center));
  }
}

class _DetailLine extends StatelessWidget {
  final String label;
  final String value;
  const _DetailLine({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 130, child: Text('$label:', style: const TextStyle(color: Colors.black54))),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }
}

Future<String?> _askModerationReason(
  BuildContext context, {
  required String title,
  required String explanation,
  required bool requireReason,
}) async {
  final controller = TextEditingController();
  var showReasonError = false;
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(explanation),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              maxLength: 500,
              maxLines: 3,
              onChanged: (_) => setDialogState(() => showReasonError = false),
              decoration: InputDecoration(
                labelText: requireReason ? 'Reason (required)' : 'Note (optional)',
                border: const OutlineInputBorder(),
                errorText: showReasonError
                    ? 'Enter a reason containing at least 5 characters.'
                    : null,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (requireReason && value.length < 5) {
                setDialogState(() => showReasonError = true);
                return;
              }
              Navigator.pop(dialogContext, value);
            },
            child: Text(requireReason ? 'Suspend' : 'Continue'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  return result;
}

String _dateLabel(dynamic value) {
  final text = (value ?? '').toString();
  if (text.isEmpty) return '—';
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return text;
  final local = parsed.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}
