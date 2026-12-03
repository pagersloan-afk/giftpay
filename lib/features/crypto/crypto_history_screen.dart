import 'package:flutter/material.dart';
import 'package:utilityhub/core/widgets/crypto_responsive_content.dart';
import 'package:utilityhub/features/crypto/crypto_receipt_screen.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoHistoryScreen extends StatefulWidget {
  const CryptoHistoryScreen({super.key});

  @override
  State<CryptoHistoryScreen> createState() => _CryptoHistoryScreenState();
}

class _CryptoHistoryScreenState extends State<CryptoHistoryScreen> {
  late Future<dynamic> _history;

  @override
  void initState() {
    super.initState();
    _history = CryptoApiService.getTradeHistory();
  }

  void _refresh() {
    setState(() {
      _history = CryptoApiService.getTradeHistory();
    });
  }

  List<dynamic> _list(dynamic data) {
    if (data is List) return data;

    if (data is Map && data['data'] is List) {
      return data['data'] as List;
    }

    return const [];
  }

  String _str(dynamic value) {
    return value == null ? '' : value.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        backgroundColor: const Color(0xFF111820),
        title: const Text('Crypto trade history'),
        actions: [
          IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: CryptoResponsiveContent(padding: EdgeInsets.zero, child: FutureBuilder<dynamic>(
        future: _history,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      snap.error.toString().replaceFirst('Exception: ', ''),
                      style: const TextStyle(color: Colors.white70),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _refresh,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }

          final entries = _list(snap.data);

          if (entries.isEmpty) {
            return const Center(
              child: Text(
                'No crypto trades yet.',
                style: TextStyle(color: Colors.white60),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              _refresh();
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final m = entries[i] is Map
                    ? Map<String, dynamic>.from(entries[i])
                    : <String, dynamic>{};

                final direction = _str(m['direction']).toUpperCase();
                final asset = _str(m['asset']);
                final status = _str(m['status']).toUpperCase();

                final color = status == 'SUCCESS'
                    ? const Color(0xFF20C997)
                    : status == 'FAILED'
                    ? Colors.redAccent
                    : Colors.orangeAccent;

                return Card(
                  color: const Color(0xFF111820),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: color.withValues(alpha: 0.15),
                      child: Icon(
                        direction == 'BUY'
                            ? Icons.south_west
                            : Icons.north_east,
                        color: color,
                      ),
                    ),
                    title: Text(
                      '${direction.isEmpty ? 'Trade' : direction} $asset',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      '${_str(m['inputAmount'])} '
                      '${_str(m['inputCurrency'])}  •  $status',
                      style: const TextStyle(color: Colors.white60),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      color: Colors.white54,
                    ),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CryptoReceiptScreen(trade: m),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          );
        },
      )),
    );
  }
}
