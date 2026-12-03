import 'dart:math';
import 'package:flutter/material.dart';
import 'package:utilityhub/core/widgets/crypto_responsive_content.dart';
import 'package:utilityhub/features/crypto/crypto_pin_dialog.dart';
import 'package:utilityhub/features/crypto/data/crypto_api_service.dart';

class CryptoSendScreen extends StatefulWidget {
  final List<Map<String, dynamic>> wallets;
  final String? initialAsset;
  const CryptoSendScreen({super.key, required this.wallets, this.initialAsset});
  @override
  State<CryptoSendScreen> createState() => _CryptoSendScreenState();
}

class _CryptoSendScreenState extends State<CryptoSendScreen> {
  late String _asset;
  final _address = TextEditingController();
  final _memo = TextEditingController();
  final _amount = TextEditingController();
  List<Map<String, dynamic>> _networks = [];
  String? _network;
  bool _loadingNetworks = false;
  bool _busy = false;
  Map<String, dynamic>? _quote;
  Map<String, dynamic>? _send;
  String? _error;

  @override
  void initState() {
    super.initState();
    _asset = widget.initialAsset ?? (widget.wallets.isNotEmpty ? widget.wallets.first['asset'].toString() : 'BTC');
    _loadNetworks();
  }
  @override
  void dispose() { _address.dispose(); _memo.dispose(); _amount.dispose(); super.dispose(); }
  String _newRequestId() { final r = Random.secure(); return 'GP${DateTime.now().microsecondsSinceEpoch}${r.nextInt(999999).toString().padLeft(6, '0')}'; }
  String _available() => widget.wallets.firstWhere((w) => w['asset'] == _asset, orElse: () => {})['available']?.toString() ?? '0';
  Map<String, dynamic> _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
  String _str(dynamic v, [String fallback = '—']) => v == null || v.toString().trim().isEmpty ? fallback : v.toString();
  Future<void> _loadNetworks() async {
    setState(() { _loadingNetworks = true; _networks = []; _network = null; _quote = null; _send = null; _error = null; });
    try {
      final raw = await CryptoApiService.getWithdrawalNetworks(_asset);
      final data = _map(raw);
      final list = data['networks'] is List ? (data['networks'] as List).map(_map).toList() : <Map<String,dynamic>>[];
      if (mounted) setState(() { _networks = list; if (list.isNotEmpty) _network = _networkCode(list.first); });
    } catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _loadingNetworks = false); }
  }
  String _networkCode(Map<String,dynamic> n) => _str(n['network'] ?? n['id'],'').toUpperCase();
  Future<void> _getQuote() async {
    if (_network == null || _address.text.trim().isEmpty || _amount.text.trim().isEmpty) { setState(() => _error = 'Select a supported withdrawal network and enter the destination address and amount.'); return; }
    setState(() { _busy = true; _error = null; _send = null; });
    try {
      final id = _newRequestId();
      final raw = await CryptoApiService.createSendQuote(asset: _asset, amount: _amount.text.trim(), network: _network!, address: _address.text.trim(), memo: _memo.text.trim(), requestId: id);
      final data = _map(raw);
      if (data['quoteId'] == null) throw Exception('Provider quote is missing an ID.');
      data['requestId'] = id;
      if (mounted) setState(() => _quote = data);
    } catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _confirmSend() async {
    final q = _quote; if (q == null) return;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Confirm crypto withdrawal'), content: Text('Send ${q['amount'] ?? _amount.text} $_asset to the address on ${_network!}? Verify the address and network carefully. This transfer may not be reversible.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue'))]));
    if (ok != true || !mounted) return;
    final pin = await showDialog<String>(context: context, builder: (_) => const CryptoPinDialog());
    if (pin == null || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try { final raw = await CryptoApiService.submitSend(quoteId: q['quoteId'].toString(), requestId: q['requestId'].toString(), transactionPin: pin); if (mounted) setState(() => _send = _map(raw)); }
    catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }
  Future<void> _requery() async {
    final op = _send; if (op == null || op['requestId'] == null) return;
    setState(() => _busy = true);
    try { final raw = await CryptoApiService.requerySend(op['requestId'].toString()); if (mounted) setState(() => _send = _map(raw)); }
    catch (e) { if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', '')); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(backgroundColor: const Color(0xFF0D1117), appBar: AppBar(title: const Text('Send crypto'), backgroundColor: const Color(0xFF111820)), body: CryptoResponsiveContent(child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
    const Text('Asset', style: TextStyle(color: Colors.white70)), const SizedBox(height: 8),
    DropdownButtonFormField<String>(value: _asset, dropdownColor: const Color(0xFF17212C), decoration: const InputDecoration(border: OutlineInputBorder()), items: widget.wallets.map((w) => DropdownMenuItem(value: w['asset'].toString(), child: Text('${w['asset']} • Available ${w['available'] ?? 0}', style: const TextStyle(color: Colors.white)))).toList(), onChanged: _send == null ? (v) { if (v != null) { setState(() => _asset = v); _loadNetworks(); } } : null),
    const SizedBox(height: 14), const Text('Withdrawal network', style: TextStyle(color: Colors.white70)), const SizedBox(height: 8),
    if (_loadingNetworks) const LinearProgressIndicator(),
    if (!_loadingNetworks && _networks.isEmpty) const Text('No active withdrawal networks are available for this asset from Busha.', style: TextStyle(color: Colors.orangeAccent)),
    if (_networks.isNotEmpty) DropdownButtonFormField<String>(value: _network, dropdownColor: const Color(0xFF17212C), decoration: const InputDecoration(border: OutlineInputBorder()), items: _networks.map((n) => DropdownMenuItem(value: _networkCode(n), child: Text('${n['name'] ?? _networkCode(n)} (${_networkCode(n)})', style: const TextStyle(color: Colors.white)))).toList(), onChanged: _send == null ? (v) => setState(() => _network = v) : null),
    if (_network != null) ..._selectedNetworkDetails(),
    const SizedBox(height: 12), _field(_address, 'Recipient address', 'Paste destination wallet address', maxLines: 3), const SizedBox(height: 12), _field(_memo, 'Memo / tag (if required)', 'Leave blank if the network does not require it'), const SizedBox(height: 12), _field(_amount, 'Amount ($_asset)', 'Available balance: ${_available()}', keyboard: TextInputType.number),
    const SizedBox(height: 12), Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.orange.withOpacity(.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.orangeAccent.withOpacity(.3))), child: const Text('Verify recipient address, asset and network. GiftPay reserves the amount after you submit. A withdrawal with an uncertain provider response stays reserved for reconciliation—do not submit it again.', style: TextStyle(color: Colors.orangeAccent, height: 1.35))),
    const SizedBox(height: 14), FilledButton.icon(onPressed: _busy || _loadingNetworks || _networks.isEmpty || _send != null ? null : _getQuote, icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.price_check), label: Text(_busy ? 'Please wait…' : 'Review withdrawal quote')),
    if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
    if (_quote != null && _send == null) ...[_quoteCard(), const SizedBox(height: 12), FilledButton(onPressed: _busy ? null : _confirmSend, child: Text(_busy ? 'Submitting…' : 'Confirm and authorize with PIN'))],
    if (_send != null) ...[_statusCard(), const SizedBox(height: 12), OutlinedButton.icon(onPressed: _busy ? null : _requery, icon: const Icon(Icons.sync), label: const Text('Check provider status'))],
  ])));

  List<Widget> _selectedNetworkDetails() { final n = _networks.firstWhere((x) => _networkCode(x) == _network, orElse: () => {}); final details = <String>[]; if (n['min'] != null) details.add('Minimum: ${n['min']} $_asset'); if (n['max'] != null) details.add('Maximum: ${n['max']} $_asset'); if (n['fee'] != null) details.add('Provider network fee: ${n['fee']} $_asset'); if (details.isEmpty) return const []; return [const SizedBox(height:8), Text(details.join('  •  '), style:const TextStyle(color:Colors.white54,fontSize:12))]; }
  Widget _field(TextEditingController c, String label, String hint, {int maxLines = 1, TextInputType keyboard = TextInputType.text}) => TextField(controller: c, maxLines: maxLines, keyboardType: keyboard, style: const TextStyle(color: Colors.white), decoration: InputDecoration(labelText: label, labelStyle: const TextStyle(color: Colors.white70), hintText: hint, hintStyle: const TextStyle(color: Colors.white38), border: const OutlineInputBorder()));
  Widget _quoteCard() { final d = _map(_quote!['quoteData']); final fees = d['fees']; return Card(color: const Color(0xFF15202B), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Review quote', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17)), const SizedBox(height: 8), _line('Asset', _asset), _line('Amount', '${_amount.text} $_asset'), _line('Network', _network!), _line('Destination', _address.text.trim()), if (_memo.text.trim().isNotEmpty) _line('Memo / tag', _memo.text.trim()), if (d['rate'] is Map) _line('Rate', _str(_map(d['rate'])['rate'])), if (fees is List) for (final fee in fees) _line('Fee', _feeText(fee)), if (_quote!['expiresAt'] != null) _line('Quote expires', _quote!['expiresAt'].toString()), const SizedBox(height: 6), const Text('Review all details before authorizing. A quote is not a withdrawal until confirmed with your transaction PIN.', style: TextStyle(color: Colors.white60, height: 1.35))]))); }
  String _feeText(dynamic fee) { final m = _map(fee); final a = _map(m['amount']); return '${m['name'] ?? 'Provider fee'}: ${a['amount'] ?? m['amount'] ?? '—'} ${a['currency'] ?? _asset}'; }
  Widget _line(String k, String v) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 115, child: Text(k, style: const TextStyle(color: Colors.white60))), Expanded(child: SelectableText(v, style: const TextStyle(color: Colors.white)))]));
  Widget _statusCard() { final d = _send!; final status = _str(d['status'], 'UNKNOWN'); final color = status == 'SUCCESS' ? Colors.greenAccent : status == 'FAILED' ? Colors.redAccent : Colors.orangeAccent; return Card(color: const Color(0xFF15202B), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Withdrawal status: $status', style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 16)), const SizedBox(height: 8), _line('Request reference', _str(d['requestId'])), _line('Amount', '${_str(d['amount'])} ${_str(d['asset'], _asset)}'), _line('Network', _str(d['network'], _network ?? '—')), if (d['providerStatus'] != null) _line('Provider status', d['providerStatus'].toString()), if (status == 'NEEDS_REVIEW') const Text('Provider submission could not be confirmed. Funds remain reserved. Do not submit another withdrawal; contact GiftPay support for reconciliation.', style: TextStyle(color: Colors.orangeAccent, height: 1.4)), if (status == 'PENDING') const Text('Withdrawal submitted and waiting for provider settlement.', style: TextStyle(color: Colors.white70)), if (status == 'SUCCESS') const Text('Withdrawal confirmed by the provider.', style: TextStyle(color: Colors.greenAccent)), if (status == 'FAILED') const Text('Provider confirmed failure; reserved crypto was released.', style: TextStyle(color: Colors.white70))]))); }
}
