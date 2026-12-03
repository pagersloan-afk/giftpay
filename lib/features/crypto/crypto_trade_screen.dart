import 'dart:math';
import 'package:flutter/material.dart';
import 'package:utilityhub/core/widgets/crypto_responsive_content.dart';
import 'package:utilityhub/features/crypto/crypto_pin_dialog.dart';
import 'package:utilityhub/features/crypto/crypto_receipt_screen.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoTradeScreen extends StatefulWidget {
  final bool isBuy;
  final String? initialAsset;
  const CryptoTradeScreen({super.key, required this.isBuy, this.initialAsset});
  @override
  State<CryptoTradeScreen> createState() => _CryptoTradeScreenState();
}

class _CryptoTradeScreenState extends State<CryptoTradeScreen> {
  final _amountController = TextEditingController();
  String _asset = 'BTC';
  bool _busy = false;
  dynamic _quote;
  String? _requestId;
  String? _error;
  List<String> _assets = ['BTC', 'ETH', 'USDT'];

  @override
  void initState() {
    super.initState();
    _asset = (widget.initialAsset ?? 'BTC').toUpperCase();
    _loadAssets();
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _loadAssets() async {
    try {
      final raw = await CryptoApiService.getCurrencies();
      final list = raw is List
          ? raw
          : (raw is Map && raw['data'] is List ? raw['data'] : []);
      final codes = list
          .map(
            (e) => e is Map
                ? (e['code'] ?? e['currency'] ?? e['asset'] ?? e['symbol'])
                      ?.toString()
                      .toUpperCase()
                : e.toString().toUpperCase(),
          )
          .where((e) => e != null && e.isNotEmpty && e != 'NGN')
          .cast<String>()
          .toSet()
          .toList();
      if (mounted && codes.isNotEmpty)
        setState(() {
          _assets = codes;
          if (!_assets.contains(_asset)) _asset = _assets.first;
        });
    } catch (_) {
      /* Keep a conservative default list when market data is unavailable. */
    }
  }

  String _newRequestId() =>
      'gp${DateTime.now().millisecondsSinceEpoch}${Random.secure().nextInt(9999).toString().padLeft(4, '0')}';
  Map<String, dynamic> _asMap(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
  String _value(Map<String, dynamic> map, List<String> keys) {
    for (final k in keys) {
      final v = map[k];
      if (v != null && v.toString().isNotEmpty) return v.toString();
    }
    return '—';
  }

  String _nestedAmount(
    Map<String, dynamic> details,
    List<String> keys,
    Map<String, dynamic> quote,
  ) {
    final direct = _value(details, keys);
    if (direct != '—') return direct;
    final amounts = _asMap(details['amounts']);
    final nested = _value(amounts, keys);
    if (nested != '—') return nested;
    final expectedKey = keys.contains('target_amount')
        ? (widget.isBuy ? 'expectedTargetAmount' : 'expectedNgnAmount')
        : 'expectedSourceAmount';
    return _value(quote, [expectedKey]);
  }

  Map<String, dynamic> get _quoteMap => _asMap(_quote);
  String get _quoteId => _value(_quoteMap, ['id', 'quoteId', 'quote_id']);
  String _money(String raw) {
    final n = double.tryParse(raw);
    return n == null ? raw : '₦${n.toStringAsFixed(2)}';
  }

  Future<void> _requestQuote() async {
    final amount = _amountController.text.trim();
    if (amount.isEmpty || (double.tryParse(amount) ?? 0) <= 0) {
      setState(() => _error = 'Enter a valid amount.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _quote = null;
    });
    final requestId = _newRequestId();
    try {
      final q = widget.isBuy
          ? await CryptoApiService.createBuyQuote(
              asset: _asset,
              amount: amount,
              requestId: requestId,
            )
          : await CryptoApiService.createSellQuote(
              asset: _asset,
              amount: amount,
              requestId: requestId,
            );
      if (!mounted) return;
      setState(() {
        _quote = q;
        _requestId = requestId;
        _busy = false;
      });
      await _showQuoteConfirmation();
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
    }
  }

  Future<void> _showQuoteConfirmation() async {
    final q = _quoteMap;
    final details = _asMap(q['quoteData']);
    final amount = _nestedAmount(details, [
      'source_amount',
      'sourceAmount',
      'amount',
    ], q);
    final target = _nestedAmount(details, ['target_amount', 'targetAmount'], q);
    final rate = _value(details, ['rate', 'exchange_rate', 'price']);
    final expiry = _value(q, ['expiresAt', 'expires_at']);
    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF111820),
        title: Text(
          'Review ${widget.isBuy ? 'buy' : 'sell'} quote',
          style: const TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _confirmRow('Asset', _asset),
            _confirmRow(
              'You ${widget.isBuy ? 'pay' : 'sell'}',
              widget.isBuy
                  ? _money(_amountController.text)
                  : '${_amountController.text} $_asset',
            ),
            _confirmRow('Quote source amount', amount),
            _confirmRow('Expected receive', target),
            if (rate != '—') _confirmRow('Rate', rate),
            if (expiry != '—') _confirmRow('Quote expires', expiry),
            const SizedBox(height: 10),
            const Text(
              'The final amount may depend on Busha quote details. Review before confirming.',
              style: TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirm == true)
      await _authorizeAndExecute();
    else if (mounted)
      setState(() => _quote = null);
  }

  Widget _confirmRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(color: Colors.white70)),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _authorizeAndExecute() async {
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => const CryptoPinDialog(),
    );
    if (pin == null) return;
    setState(() => _busy = true);
    try {
      final response = widget.isBuy
          ? await CryptoApiService.executeBuy(
              quoteId: _quoteId,
              requestId: _requestId!,
              transactionPin: pin,
            )
          : await CryptoApiService.executeSell(
              quoteId: _quoteId,
              requestId: _requestId!,
              transactionPin: pin,
            );
      if (!mounted) return;
      final result = _asMap(response);
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => CryptoReceiptScreen(trade: result)),
      );
      if (mounted) {
        setState(() {
          _busy = false;
          _quote = null;
          _amountController.clear();
        });
      }
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = const Color(0xFF20C997);
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        backgroundColor: const Color(0xFF111820),
        title: Text(widget.isBuy ? 'Buy crypto' : 'Sell crypto'),
      ),
      body: CryptoResponsiveContent(padding: EdgeInsets.zero, child: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF14232D),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.isBuy
                      ? 'Spend NGN to buy an asset'
                      : 'Sell an asset for NGN',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 7),
                const Text(
                  'A fresh quote will be requested from Busha before you confirm.',
                  style: TextStyle(color: Colors.white60),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const Text('Asset', style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            value: _asset,
            dropdownColor: const Color(0xFF19232E),
            style: const TextStyle(color: Colors.white),
            decoration: _decoration('Choose asset'),
            items: _assets
                .map((a) => DropdownMenuItem(value: a, child: Text(a)))
                .toList(),
            onChanged: _busy
                ? null
                : (v) => setState(() {
                    if (v != null) _asset = v;
                  }),
          ),
          const SizedBox(height: 18),
          Text(
            widget.isBuy ? 'Amount in NGN' : 'Amount in $_asset',
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _amountController,
            enabled: !_busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(color: Colors.white, fontSize: 18),
            decoration: _decoration(widget.isBuy ? 'e.g. 5000' : 'e.g. 0.001'),
          ),
          const SizedBox(height: 16),
          if (_error != null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 15),
            ),
            onPressed: _busy ? null : _requestQuote,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.receipt_long),
            label: Text(_busy ? 'Please wait…' : 'Get quote'),
          ),
          const SizedBox(height: 16),
          const Text(
            'Trading and settlement depend on Busha provider status. If a trade is pending, do not submit another trade; use the receipt status/requery feature.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.45),
          ),
        ],
      )),
    );
  }

  InputDecoration _decoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Colors.white38),
    filled: true,
    fillColor: const Color(0xFF19232E),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide.none,
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: Colors.white12),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFF20C997)),
    ),
  );
}
