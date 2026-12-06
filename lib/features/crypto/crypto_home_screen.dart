import 'package:flutter/material.dart';
import 'package:utilityhub/features/crypto/crypto_history_screen.dart';
import 'package:utilityhub/features/crypto/crypto_customer_onboarding_screen.dart';
import 'package:utilityhub/features/crypto/crypto_trade_screen.dart';
import 'package:utilityhub/features/crypto/crypto_receive_screen.dart';
import 'package:utilityhub/features/crypto/crypto_send_screen.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

/// GiftPay Crypto home dashboard.
///
/// The app-level AppResponsiveLayout already constrains this screen to
/// ResponsiveContentWidth on desktop. This screen intentionally fills that
/// available width instead of introducing a second, conflicting max width.
class CryptoHomeScreen extends StatefulWidget {
  const CryptoHomeScreen({super.key});

  @override
  State<CryptoHomeScreen> createState() => _CryptoHomeScreenState();
}

class _CryptoHomeScreenState extends State<CryptoHomeScreen> {
  static const _bg = Color(0xFF0D1117);
  static const _surface = Color(0xFF111820);
  static const _surface2 = Color(0xFF19232E);
  static const _green = Color(0xFF20C997);
  static const _blue = Color(0xFF3C8DFF);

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

  String _str(dynamic value, [String fallback = '—']) =>
      value == null || value.toString().trim().isEmpty
      ? fallback
      : value.toString();

  String _asset(dynamic value) {
    final map = value is Map ? value : const {};
    return _str(
      map['asset'] ?? map['code'] ?? map['currency'] ?? map['symbol'] ?? value,
      'ASSET',
    ).toUpperCase();
  }

  double _number(dynamic value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: const Color(0xFF111820),
        elevation: 0,
        titleSpacing: 18,
        title: const Text(
          'GiftPay Crypto',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Transaction history',
            onPressed: _openHistory,
            icon: const Icon(Icons.history_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: FutureBuilder<List<dynamic>>(
        future: _load,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(color: _green),
            );
          }
          if (snapshot.hasError) {
            return _errorState(snapshot.error.toString());
          }

          final wallets = _items(snapshot.data![0]);
          final currencies = _items(snapshot.data![1]);
          final pairs = _items(snapshot.data![2]);
          final customer = _map(snapshot.data![3]);
          final linked = customer['linked'] == true;
          final funded = wallets
              .where((wallet) => _number(_map(wallet)['total']) > 0)
              .toList();
          final totalAssets = funded.length;

          return RefreshIndicator(
            color: _green,
            backgroundColor: _surface,
            onRefresh: () async => _refresh(),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 28),
              children: [
                _portfolioCard(totalAssets),
                const SizedBox(height: 18),
                _quickActions(wallets, linked, currencies),
                if (!linked) ...[
                  const SizedBox(height: 16),
                  _customerSetupCard(),
                ],
                const SizedBox(height: 26),
                _sectionHeading(
                  'My crypto assets',
                  trailing: '${wallets.length} wallets',
                ),
                const SizedBox(height: 10),
                if (wallets.isEmpty)
                  _emptyWallets()
                else
                  ...wallets.map((wallet) => _walletTile(_map(wallet))),
                const SizedBox(height: 26),
                _sectionHeading(
                  'Market overview',
                  trailing: 'Live data when supplied',
                ),
                const SizedBox(height: 10),
                _marketOverview(currencies, pairs),
                const SizedBox(height: 26),
                _sectionHeading(
                  'Explore supported assets',
                  trailing: '${currencies.length} assets',
                ),
                const SizedBox(height: 10),
                _assetGrid(currencies),
                const SizedBox(height: 24),
                _sectionHeading('Markets', trailing: '${pairs.length} pairs'),
                const SizedBox(height: 10),
                _marketsPanel(pairs),
                const SizedBox(height: 18),
                const Text(
                  'Crypto balances are maintained in GiftPay’s internal ledger. '
                  'Deposits and trades should only be credited after provider '
                  'settlement has been verified.',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _portfolioCard(int fundedAssets) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF123B35), Color(0xFF172B3A)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(.035)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'DIGITAL ASSETS',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 11,
              letterSpacing: 1.15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 9),
          const Text(
            'Your crypto portfolio',
            style: TextStyle(
              color: Colors.white,
              fontSize: 23,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Manage, receive and trade supported digital assets.',
            style: TextStyle(color: Colors.white70, height: 1.4),
          ),
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Assets with balance',
                      style: TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$fundedAssets',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.account_balance_wallet_outlined,
                color: Color(0xFF8CCFC1),
                size: 38,
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Fiat portfolio valuation will appear when live asset pricing is available.',
            style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _quickActions(
    List<dynamic> wallets,
    bool linked,
    List<dynamic> currencies,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= 440;
        final actions = [
          _ActionData(
            'Buy',
            Icons.add_circle_outline_rounded,
            _green,
            () => _openTrade(true, wallets, linked),
            linked,
          ),
          _ActionData(
            'Sell',
            Icons.swap_horiz_rounded,
            _blue,
            () => _openTrade(false, wallets, linked),
            linked,
          ),
          _ActionData(
            'Deposit',
            Icons.south_west_rounded,
            _green,
            () => _openReceive(wallets, currencies),
            linked,
          ),
          _ActionData(
            'Send',
            Icons.north_east_rounded,
            _blue,
            () => _openSend(wallets),
            linked,
          ),
        ];
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: actions.map((action) {
            final width = twoColumns
                ? (constraints.maxWidth - 10) / 2
                : (constraints.maxWidth - 30) / 4;
            return SizedBox(width: width, child: _actionButton(action));
          }).toList(),
        );
      },
    );
  }

  Widget _actionButton(_ActionData action) {
    return Material(
      color: action.enabled ? action.color : Colors.white10,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: action.enabled ? action.onTap : null,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 8),
          child: Column(
            children: [
              Icon(
                action.icon,
                color: action.enabled ? Colors.black : Colors.white38,
                size: 25,
              ),
              const SizedBox(height: 7),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: action.enabled ? Colors.black : Colors.white38,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _customerSetupCard() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.orange.withOpacity(.09),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.orangeAccent.withOpacity(.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.info_outline, color: Colors.orangeAccent),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Complete your crypto profile',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Link your Busha customer profile before using crypto services.',
            style: TextStyle(color: Colors.white70, height: 1.4),
          ),
          const SizedBox(height: 11),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: _openCustomerSetup,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.orangeAccent,
              ),
              child: const Text('Complete setup'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeading(String title, {required String trailing}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        Text(
          trailing,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  Widget _emptyWallets() {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(15),
      ),
      child: const Row(
        children: [
          Icon(Icons.account_balance_wallet_outlined, color: Colors.white38),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'No crypto balances yet. Purchased assets and confirmed deposits will appear here.',
              style: TextStyle(color: Colors.white60, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _walletTile(Map<String, dynamic> wallet) {
    final code = _asset(wallet);
    final available = _str(wallet['available'], '0');
    final reserved = _str(wallet['reserved'], '0');
    final total = _str(wallet['total'], '0');
    final color = _assetColor(code);

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withOpacity(.035)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: color.withOpacity(.15),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              code.length > 4 ? code.substring(0, 3) : code,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _assetName(code),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$code  ·  Available $available',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
                if (_number(reserved) > 0)
                  Text(
                    'Reserved $reserved',
                    style: const TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 10,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                total,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                'Total',
                style: TextStyle(color: Colors.white38, fontSize: 10),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _marketOverview(List<dynamic> currencies, List<dynamic> pairs) {
    if (currencies.isEmpty) {
      return _marketUnavailable(
        'Market asset information is temporarily unavailable.',
      );
    }
    final unique = <String>{};
    final entries = currencies
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) {
          final code = _asset(e);
          return code != 'ASSET' && unique.add(code);
        })
        .take(8)
        .toList();
    if (entries.isEmpty)
      return _marketUnavailable('No market assets are available.');
    return Column(
      children: entries.map((asset) {
        final code = _asset(asset);
        final pair = pairs
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .firstWhere(
              (e) =>
                  _asset(e) == code ||
                  _str(
                        e['base_currency'] ?? e['base'] ?? e['base_asset'],
                        '',
                      ).toUpperCase() ==
                      code,
              orElse: () => <String, dynamic>{},
            );
        return _marketTile(asset, pair, code);
      }).toList(),
    );
  }

  Widget _marketUnavailable(String message) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: _surface,
      borderRadius: BorderRadius.circular(15),
    ),
    child: Text(message, style: const TextStyle(color: Colors.white60)),
  );

  Widget _marketTile(
    Map<String, dynamic> asset,
    Map<String, dynamic> pair,
    String code,
  ) {
    final price =
        asset['current_price'] ??
        asset['price'] ??
        asset['last_price'] ??
        pair['current_price'] ??
        pair['price'] ??
        pair['last_price'];
    final change =
        asset['change_24h'] ??
        asset['price_change_24h'] ??
        asset['change_percent_24h'] ??
        pair['change_24h'] ??
        pair['price_change_24h'] ??
        pair['change_percent_24h'];
    final rawSeries =
        asset['sparkline'] ??
        asset['price_history'] ??
        asset['history'] ??
        pair['sparkline'] ??
        pair['price_history'] ??
        pair['history'];
    final series = rawSeries is List
        ? rawSeries
              .map((v) => _number(v is Map ? (v['price'] ?? v['value']) : v))
              .where((v) => v > 0)
              .toList()
        : <double>[];
    final changeValue = _number(change);
    final hasChange = change != null;
    final logo =
        (asset['logo_url'] ?? asset['image'] ?? asset['icon_url'] ?? '')
            .toString();
    final color = _assetColor(code);
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.white.withOpacity(.035)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withOpacity(.15),
              shape: BoxShape.circle,
            ),
            clipBehavior: Clip.antiAlias,
            child: logo.startsWith('http')
                ? Image.network(
                    logo,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(
                      child: Text(
                        code.length > 3 ? code.substring(0, 3) : code,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  )
                : Center(
                    child: Text(
                      code.length > 3 ? code.substring(0, 3) : code,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _assetName(code),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  code,
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 68,
            height: 32,
            child: series.length >= 2
                ? CustomPaint(painter: _SparklinePainter(series, color))
                : const Center(
                    child: Text('—', style: TextStyle(color: Colors.white30)),
                  ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                price == null ? 'Price unavailable' : _str(price),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
              Text(
                !hasChange
                    ? '24h —'
                    : '${changeValue >= 0 ? '+' : ''}${change.toString()}%',
                style: TextStyle(
                  color: !hasChange
                      ? Colors.white38
                      : changeValue >= 0
                      ? _green
                      : Colors.redAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _assetGrid(List<dynamic> currencies) {
    if (currencies.isEmpty) {
      return const Text(
        'Supported assets are temporarily unavailable.',
        style: TextStyle(color: Colors.white54),
      );
    }
    final unique = <String>{};
    final assets = currencies
        .map(_asset)
        .where((code) => code != 'ASSET' && unique.add(code))
        .toList();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: assets.take(70).map((code) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: _surface2,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: Colors.white.withOpacity(.07)),
          ),
          child: Text(
            code,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _marketsPanel(List<dynamic> pairs) {
    final labels = pairs.map((item) {
      final map = item is Map ? item : const {};
      final base = map['base_currency'] ?? map['base'] ?? map['base_asset'];
      final quote = map['quote_currency'] ?? map['quote'] ?? map['quote_asset'];
      final symbol = map['symbol'] ?? map['code'] ?? map['id'];
      if (base != null && quote != null) return '$base / $quote';
      return _str(symbol, 'Market pair');
    }).toList();

    return Container(
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(15),
      ),
      child: ExpansionTile(
        collapsedIconColor: Colors.white60,
        iconColor: _green,
        title: const Text(
          'Browse trading pairs',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${pairs.length} provider pairs',
          style: const TextStyle(color: Colors.white54, fontSize: 11),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(13, 0, 13, 14),
        children: [
          if (labels.isEmpty)
            const Text(
              'No market pairs available.',
              style: TextStyle(color: Colors.white54),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: labels.take(60).map((label) {
                return Chip(
                  label: Text(label),
                  backgroundColor: _surface2,
                  side: BorderSide(color: Colors.white.withOpacity(.07)),
                  labelStyle: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _errorState(String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, color: Colors.white54, size: 42),
            const SizedBox(height: 10),
            Text(
              error.replaceFirst('Exception: ', ''),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: _refresh, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }

  Color _assetColor(String code) {
    switch (code) {
      case 'BTC':
        return const Color(0xFFF7931A);
      case 'ETH':
        return const Color(0xFF8297F8);
      case 'USDT':
      case 'USDC':
        return const Color(0xFF26A17B);
      case 'BNB':
        return const Color(0xFFF3BA2F);
      case 'SOL':
        return const Color(0xFF9A7BFF);
      default:
        return _green;
    }
  }

  String _assetName(String code) {
    const names = {
      'BTC': 'Bitcoin',
      'ETH': 'Ethereum',
      'USDT': 'Tether',
      'USDC': 'USD Coin',
      'BNB': 'BNB',
      'SOL': 'Solana',
      'XRP': 'XRP',
      'ADA': 'Cardano',
      'DOGE': 'Dogecoin',
      'LTC': 'Litecoin',
      'TRX': 'TRON',
    };
    return names[code] ?? code;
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
          content: Text('Complete your crypto customer setup first.'),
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
          .where((wallet) => _number(_map(wallet)['available']) > 0)
          .map(_asset)
          .where((asset) => asset != 'ASSET')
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
        backgroundColor: _surface,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.all(17),
                child: Text(
                  'Choose an asset to sell',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
              ),
              ...assets.map(
                (asset) => ListTile(
                  title: Text(
                    asset,
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: Colors.white54,
                  ),
                  onTap: () => Navigator.pop(sheetContext, asset),
                ),
              ),
            ],
          ),
        ),
      );

      if (selected != null && mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                CryptoTradeScreen(isBuy: false, initialAsset: selected),
          ),
        );
      }
    }
    if (mounted) _refresh();
  }

  void _openHistory() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const CryptoHistoryScreen()),
    );
  }

  Future<void> _openReceive(
    List<dynamic> wallets,
    List<dynamic> currencies,
  ) async {
    final assets = <String>{};
    for (final item in currencies) {
      final value = _map(item);
      final code = _str(
        value['code'] ?? value['currency'] ?? value['asset'] ?? value['symbol'],
        '',
      ).toUpperCase();
      if (code.isNotEmpty && code != 'NGN') assets.add(code);
    }
    for (final item in wallets) {
      final code = _asset(item);
      if (code.isNotEmpty && code != 'ASSET' && code != 'NGN') {
        assets.add(code);
      }
    }
    if (assets.isEmpty) assets.addAll(['BTC', 'ETH', 'USDC', 'USDT']);

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CryptoReceiveScreen(assets: assets.toList()..sort()),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _openSend(List<dynamic> wallets) async {
    final sendWallets = wallets
        .where((item) => item is Map)
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CryptoSendScreen(wallets: sendWallets)),
    );
    if (mounted) _refresh();
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color color;
  const _SparklinePainter(this.values, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final minValue = values.reduce((a, b) => a < b ? a : b);
    final maxValue = values.reduce((a, b) => a > b ? a : b);
    final range = maxValue - minValue;
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final y = range == 0
          ? size.height / 2
          : size.height -
                ((values[i] - minValue) / range * (size.height - 4)) -
                2;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.color != color;
}

class _ActionData {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final bool enabled;

  const _ActionData(
    this.label,
    this.icon,
    this.color,
    this.onTap,
    this.enabled,
  );
}
