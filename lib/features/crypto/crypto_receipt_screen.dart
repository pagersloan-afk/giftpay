import 'package:flutter/material.dart';
import 'package:utilityhub/core/widgets/crypto_responsive_content.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoReceiptScreen extends StatefulWidget {
  final Map<String, dynamic> trade;
  const CryptoReceiptScreen({super.key, required this.trade});
  @override
  State<CryptoReceiptScreen> createState() => _CryptoReceiptScreenState();
}

class _CryptoReceiptScreenState extends State<CryptoReceiptScreen> {
  late Map<String, dynamic> _trade;
  bool _checking = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _trade = Map<String, dynamic>.from(widget.trade);
  }

  String _s(dynamic v) =>
      v == null || v.toString().isEmpty ? '—' : v.toString();
  String get _status => _s(_trade['status']).toUpperCase();
  String get _reference => _s(_trade['reference'] ?? _trade['id']);
  bool get _pending =>
      ['PENDING', 'SUBMITTING', 'PENDING_RECONCILIATION'].contains(_status);
  Future<void> _requery() async {
    if (_reference == '—') return;
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final updated = await CryptoApiService.requeryTrade(_reference);
      if (!mounted) return;
      if (updated is Map)
        setState(() {
          _trade = Map<String, dynamic>.from(updated);
          _checking = false;
        });
      else
        setState(() => _checking = false);
    } catch (e) {
      if (mounted)
        setState(() {
          _checking = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final success = _status == 'SUCCESS';
    final failed = _status == 'FAILED';
    final color = success
        ? const Color(0xFF20C997)
        : failed
        ? Colors.redAccent
        : Colors.orangeAccent;
    final title = _s(_trade['title']);
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        backgroundColor: const Color(0xFF111820),
        title: const Text('Crypto receipt'),
      ),
      body: CryptoResponsiveContent(padding: EdgeInsets.zero, child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: const Color(0xFF14232D),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              children: [
                Icon(
                  success
                      ? Icons.check_circle
                      : failed
                      ? Icons.cancel
                      : Icons.hourglass_top,
                  color: color,
                  size: 52,
                ),
                const SizedBox(height: 12),
                Text(
                  success
                      ? 'Trade completed'
                      : failed
                      ? 'Trade failed'
                      : 'Trade processing',
                  style: TextStyle(
                    color: color,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  title == '—'
                      ? '${_s(_trade['direction'])} ${_s(_trade['asset'])}'
                      : title,
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: color.withOpacity(.14),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                    _status,
                    style: TextStyle(
                      color: color,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _detailsCard([
            {'label': 'Reference', 'value': _reference},
            {'label': 'Direction', 'value': _s(_trade['direction'])},
            {'label': 'Asset', 'value': _s(_trade['asset'])},
            {'label': 'Amount', 'value': _s(_trade['inputAmount'])},
            {'label': 'Input currency', 'value': _s(_trade['inputCurrency'])},
            {
              'label': 'Expected crypto',
              'value': _s(_trade['expectedCryptoAmount']),
            },
            {'label': 'Expected NGN', 'value': _s(_trade['expectedNgnAmount'])},
            {'label': 'Provider status', 'value': _s(_trade['providerStatus'])},
            {'label': 'Failure reason', 'value': _s(_trade['failureReason'])},
          ]),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          if (_pending)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: FilledButton.icon(
                onPressed: _checking ? null : _requery,
                icon: _checking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(
                  _checking ? 'Checking status…' : 'Recheck trade status',
                ),
              ),
            ),
          const SizedBox(height: 16),
          const Text(
            'Keep this reference for support. Pending transactions may require provider reconciliation. Do not resubmit the trade while its status is pending.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 20),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      )),
    );
  }

  Widget _detailsCard(List<Map<String, String>> rows) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFF111820),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      children: rows
          .where((r) => r['value'] != '—')
          .map(
            (r) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      r['label'] ?? '',
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      r['value'] ?? '',
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    ),
  );
}
