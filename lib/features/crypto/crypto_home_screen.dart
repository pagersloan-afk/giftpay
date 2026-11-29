import 'package:flutter/material.dart';
import 'package:utilityhub/features/crypto/crypto_history_screen.dart';
import 'package:utilityhub/features/crypto/crypto_customer_onboarding_screen.dart';
import 'package:utilityhub/features/crypto/crypto_trade_screen.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoHomeScreen extends StatefulWidget {
  const CryptoHomeScreen({super.key});
  @override
  State<CryptoHomeScreen> createState() => _CryptoHomeScreenState();
}

class _CryptoHomeScreenState extends State<CryptoHomeScreen> {
  late Future<List<dynamic>> _load;
  @override
  void initState() {
    super.initState();
    _load = _loadData();
  }

  Future<List<dynamic>> _loadData() => Future.wait([
    CryptoApiService.getWallets(),
    CryptoApiService.getCurrencies(),
    CryptoApiService.getPairs(),
    CryptoApiService.getCustomerStatus(),
  ]);
  void _refresh() => setState(() => _load = _loadData());
  List<dynamic> _items(dynamic value) => value is List
      ? value
      : value is Map && value['data'] is List
      ? value['data'] as List
      : const [];
  Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
  String _str(dynamic v, [String fallback = '—']) =>
      v == null || v.toString().isEmpty ? fallback : v.toString();
  String _asset(dynamic m) => _str(
    m is Map ? (m['asset'] ?? m['code'] ?? m['currency'] ?? m['symbol']) : m,
    'Asset',
  ).toUpperCase();
  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF20C997);
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        title: const Text('GiftPay Crypto'),
        backgroundColor: const Color(0xFF111820),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Trade history',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CryptoHistoryScreen()),
            ),
            icon: const Icon(Icons.history),
          ),
        ],
      ),
      body: FutureBuilder<List<dynamic>>(
        future: _load,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting)
            return const Center(child: CircularProgressIndicator());
          if (snap.hasError)
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.cloud_off,
                      color: Colors.white54,
                      size: 42,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      snap.error.toString().replaceFirst('Exception: ', ''),
                      style: const TextStyle(color: Colors.white70),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _refresh,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            );
          final wallets = _items(snap.data![0]);
          final currencies = _items(snap.data![1]);
          final pairs = _items(snap.data![2]);
          final customer = _map(snap.data![3]);
          final linked = customer['linked'] == true;
          return RefreshIndicator(
            onRefresh: () async => _refresh(),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF123B35), Color(0xFF172B3A)],
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Digital assets',
                        style: TextStyle(color: Colors.white70),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Crypto on GiftPay',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Buy and sell supported assets with your GiftPay wallet.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (!linked)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.orangeAccent.withOpacity(.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline,
                              color: Colors.orangeAccent,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Your Busha customer profile is not linked yet. Complete customer profile setup before requesting crypto quotes.',
                                style: TextStyle(
                                  color: Colors.orangeAccent,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _openCustomerSetup,
                            icon: const Icon(Icons.person_add_alt_1),
                            label: const Text('Complete crypto customer setup'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.orangeAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _actionButton(
                        'Buy crypto',
                        Icons.add_circle_outline,
                        accent,
                        () => _openTrade(true, wallets, linked),
                        enabled: linked,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _actionButton(
                        'Sell crypto',
                        Icons.swap_horiz,
                        const Color(0xFF3C8DFF),
                        () => _openTrade(false, wallets, linked),
                        enabled: linked,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const CryptoHistoryScreen(),
                    ),
                  ),
                  icon: const Icon(Icons.receipt_long),
                  label: const Text('View trade history'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
                const SizedBox(height: 24),
                _title('Your crypto wallets', wallets.length),
                if (wallets.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(15),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111820),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Text(
                      'No crypto balances yet. Your purchased assets will appear here after confirmed settlement.',
                      style: TextStyle(color: Colors.white60),
                    ),
                  ),
                ...wallets.map((w) {
                  final m = _map(w);
                  final code = _asset(m);
                  final available = _str(m['available'], '0');
                  final reserved = _str(m['reserved'], '0');
                  final total = _str(m['total'], '0');
                  return Card(
                    color: const Color(0xFF111820),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: accent.withOpacity(.14),
                        child: Text(
                          code.length > 3 ? code.substring(0, 3) : code,
                          style: const TextStyle(color: accent, fontSize: 11),
                        ),
                      ),
                      title: Text(
                        code,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        'Available $available  •  Reserved $reserved',
                        style: const TextStyle(color: Colors.white60),
                      ),
                      trailing: Text(
                        total,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 22),
                _title('Supported assets', currencies.length),
                _chips(currencies, (m) => _asset(m)),
                const SizedBox(height: 22),
                _title('Trading pairs', pairs.length),
                _chips(
                  pairs,
                  (m) => _str(
                    m is Map
                        ? (m['symbol'] ?? m['code'] ?? m['base_currency'])
                        : m,
                    'Pair',
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Crypto balances are maintained in GiftPay’s internal ledger. Trades are credited or debited only after provider settlement is confirmed.',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openCustomerSetup() async {
    final done = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CryptoCustomerOnboardingScreen()),
    );
    if (done == true && mounted) _refresh();
  }

  Future<void> _openTrade(bool buy, List<dynamic> wallets, bool linked) async {
    if (!linked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Busha customer linking is required before trading.'),
        ),
      );
      return;
    }
    if (buy) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const CryptoTradeScreen(isBuy: true)),
      );
    } else {
      final assets = wallets
          .where((w) {
            final m = _map(w);
            return (double.tryParse(_str(m['available'], '0')) ?? 0) > 0;
          })
          .map(_asset)
          .where((a) => a != 'ASSET')
          .toList();
      if (assets.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('You do not have crypto available to sell yet.'),
          ),
        );
        return;
      }
      final selected = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: const Color(0xFF111820),
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Choose asset to sell',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              ...assets.map(
                (a) => ListTile(
                  title: Text(a, style: const TextStyle(color: Colors.white)),
                  onTap: () => Navigator.pop(ctx, a),
                ),
              ),
            ],
          ),
        ),
      );
      if (selected != null && mounted)
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                CryptoTradeScreen(isBuy: false, initialAsset: selected),
          ),
        );
    }
    if (mounted) _refresh();
  }

  Widget _actionButton(
    String label,
    IconData icon,
    Color color,
    VoidCallback action, {
    bool enabled = true,
  }) => FilledButton.icon(
    onPressed: enabled ? action : null,
    style: FilledButton.styleFrom(
      backgroundColor: color,
      foregroundColor: Colors.black,
      disabledBackgroundColor: Colors.white12,
      disabledForegroundColor: Colors.white38,
      padding: const EdgeInsets.symmetric(vertical: 14),
    ),
    icon: Icon(icon),
    label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
  );
  Widget _title(String title, int count) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(width: 8),
        Text('$count', style: const TextStyle(color: Colors.white54)),
      ],
    ),
  );
  Widget _chips(List<dynamic> values, String Function(dynamic) label) =>
      values.isEmpty
      ? const Text(
          'No data available.',
          style: TextStyle(color: Colors.white54),
        )
      : Wrap(
          spacing: 8,
          runSpacing: 8,
          children: values
              .take(40)
              .map(
                (item) => Chip(
                  label: Text(label(item)),
                  backgroundColor: const Color(0xFF19232E),
                  labelStyle: const TextStyle(color: Colors.white),
                ),
              )
              .toList(),
        );
}
