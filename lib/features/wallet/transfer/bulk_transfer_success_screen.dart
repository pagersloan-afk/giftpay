import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:utilityhub/config/api.dart';

class BulkTransferSuccessScreen extends StatefulWidget {
  final String batchReference;
  final Map<String, dynamic> initialBatch;

  const BulkTransferSuccessScreen({
    super.key,
    required this.batchReference,
    required this.initialBatch,
  });

  @override
  State<BulkTransferSuccessScreen> createState() => _BulkTransferSuccessScreenState();
}

class _BulkTransferSuccessScreenState extends State<BulkTransferSuccessScreen> {
  late Map<String, dynamic> _batch;
  bool _refreshing = false;
  String? _error;

  final _money = NumberFormat.currency(locale: 'en_NG', symbol: '₦', decimalDigits: 2);

  @override
  void initState() {
    super.initState();
    _batch = Map<String, dynamic>.from(widget.initialBatch);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pollBatchStatus());
  }

  bool get _hasFinalBatchStatus {
    final items = _batch['items'];
    if (items is List && items.isNotEmpty) {
      final statuses = items.whereType<Map>().map((e) => '${e['status'] ?? ''}'.toLowerCase()).toList();
      return statuses.isNotEmpty && statuses.every((s) => ['success', 'successful', 'completed', 'failed', 'reversed', 'cancelled'].contains(s));
    }
    final status = '${_batch['status'] ?? _batch['providerStatus'] ?? ''}'.toLowerCase();
    return ['success', 'successful', 'completed', 'failed', 'reversed', 'cancelled'].contains(status);
  }

  Future<void> _pollBatchStatus() async {
    // Poll the already-created batch reference only. This never resubmits or
    // repeats a debit. Keep the receipt screen open while settlement completes.
    for (var attempt = 0; attempt < 10; attempt++) {
      await _refreshStatus();
      if (!mounted || _hasFinalBatchStatus) return;
      if (attempt < 9) await Future.delayed(const Duration(seconds: 3));
    }
  }

  Future<void> _refreshStatus() async {
    if (_refreshing) return;
    setState(() { _refreshing = true; _error = null; });
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('Please sign in again.');
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) throw Exception('Authentication token unavailable.');
      final response = await http.get(
        Uri.parse(ApiConfig.api('/api/transfers/bulk-transfer/${Uri.encodeComponent(widget.batchReference)}')),
        headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 30));
      final decoded = jsonDecode(response.body);
      if (response.statusCode < 200 || response.statusCode >= 300 ||
          decoded is! Map || decoded['status'] != true || decoded['batch'] is! Map) {
        throw Exception(decoded is Map ? decoded['message'] ?? 'Unable to refresh transfer status.' : 'Invalid status response.');
      }
      if (!mounted) return;
      setState(() => _batch = Map<String, dynamic>.from(decoded['batch'] as Map));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  List<Map<String, dynamic>> get _items {
    final raw = _batch['items'];
    if (raw is! List) return [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  String get _status {
    final statuses = _items.map((e) => '${e['status'] ?? ''}'.toLowerCase()).toList();
    if (statuses.isNotEmpty && statuses.every((s) => s == 'success' || s == 'completed')) return 'success';
    if (statuses.isNotEmpty && statuses.every((s) => s == 'failed')) return 'failed';
    if (statuses.any((s) => s == 'success' || s == 'completed') &&
        statuses.any((s) => s == 'failed')) return 'partially_completed';
    return '${_batch['status'] ?? _batch['providerStatus'] ?? 'processing'}'.toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final successful = _items.where((e) => ['success', 'completed'].contains('${e['status']}'.toLowerCase())).length;
    final failed = _items.where((e) => '${e['status']}'.toLowerCase() == 'failed').length;
    final pending = _items.length - successful - failed;
    final completed = status == 'success';
    final failedBatch = status == 'failed';

    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F1115),
        foregroundColor: Colors.white,
        title: const Text('Bulk transfer receipt'),
        actions: [
          IconButton(
            tooltip: 'Refresh status',
            onPressed: _refreshing ? null : _refreshStatus,
            icon: _refreshing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF172235),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              children: [
                Icon(
                  completed ? Icons.check_circle_rounded : failedBatch ? Icons.error_rounded : Icons.hourglass_top_rounded,
                  size: 54,
                  color: completed ? Colors.greenAccent : failedBatch ? Colors.redAccent : Colors.amberAccent,
                ),
                const SizedBox(height: 12),
                Text(
                  completed ? 'All transfers successful' : failedBatch ? 'Bulk transfer failed' : 'Bulk transfer submitted',
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  completed
                      ? 'Every beneficiary transfer has been confirmed.'
                      : failedBatch
                          ? 'The batch was not completed. Review the beneficiary results below.'
                          : 'Final settlement is being confirmed. Refresh this receipt to see updated results. Do not submit the batch again.',
                  style: const TextStyle(color: Colors.white70, height: 1.4),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                SelectableText(widget.batchReference, style: const TextStyle(color: Color(0xFF75A1FF), fontWeight: FontWeight.w700)),
                const Divider(color: Colors.white12, height: 28),
                _summary('Transfer amount', _money.format(_batch['totalAmount'] ?? 0)),
                _summary('Fees', _money.format(_batch['totalFees'] ?? 0)),
                _summary('Total debited', _money.format(_batch['totalDebited'] ?? 0)),
                _summary('Beneficiaries', '${_batch['itemCount'] ?? _items.length}'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    _countChip('Successful', successful, Colors.greenAccent),
                    _countChip('Failed', failed, Colors.redAccent),
                    _countChip('Pending', pending, Colors.amberAccent),
                  ],
                ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
          ],
          const SizedBox(height: 20),
          const Text('Beneficiary receipts', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final item in _items)
            Card(
              color: const Color(0xFF172235),
              child: ListTile(
                title: Text('${item['accountName'] ?? 'Beneficiary'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                subtitle: Text('${item['accountNumber'] ?? ''} • ${item['bankName'] ?? item['bankCode'] ?? ''}\n${_money.format(item['amount'] ?? 0)} • ${item['status'] ?? 'pending'}', style: const TextStyle(color: Colors.white70)),
                isThreeLine: true,
                trailing: const Icon(Icons.receipt_long, color: Color(0xFF75A1FF)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => BulkBeneficiaryReceiptScreen(item: item, batchReference: widget.batchReference),
                )),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _refreshing ? null : _refreshStatus,
            icon: const Icon(Icons.sync),
            label: const Text('Check latest status'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pushNamedAndRemoveUntil('/home', (route) => false),
            child: const Text('Return to GiftPay home'),
          ),
        ],
      ),
    );
  }

  Widget _summary(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [
      Expanded(child: Text(label, style: const TextStyle(color: Colors.white70))),
      Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
    ]),
  );

  Widget _countChip(String label, int count, Color color) => Chip(
    label: Text('$label: $count', style: TextStyle(color: color, fontSize: 11)),
    backgroundColor: color.withOpacity(.10),
    side: BorderSide(color: color.withOpacity(.35)),
  );
}

class BulkBeneficiaryReceiptScreen extends StatelessWidget {
  final Map<String, dynamic> item;
  final String batchReference;
  const BulkBeneficiaryReceiptScreen({super.key, required this.item, required this.batchReference});

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(locale: 'en_NG', symbol: '₦', decimalDigits: 2);
    Widget row(String label, dynamic value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(label, style: const TextStyle(color: Colors.white60))),
        const SizedBox(width: 12),
        Flexible(child: Text('${value ?? '—'}', textAlign: TextAlign.right, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
      ]),
    );
    final status = '${item['status'] ?? 'pending'}'.toLowerCase();
    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),
      appBar: AppBar(backgroundColor: const Color(0xFF0F1115), foregroundColor: Colors.white, title: const Text('Beneficiary receipt')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(Icons.receipt_long_rounded, color: Color(0xFF75A1FF), size: 48),
          const SizedBox(height: 12),
          Text('${item['accountName'] ?? 'Beneficiary'}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(status.toUpperCase(), textAlign: TextAlign.center, style: TextStyle(color: status == 'success' ? Colors.greenAccent : status == 'failed' ? Colors.redAccent : Colors.amberAccent, fontWeight: FontWeight.w800)),
          const SizedBox(height: 20),
          Card(
            color: const Color(0xFF172235),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                row('Amount', money.format(item['amount'] ?? 0)),
                row('Fee', money.format(item['fee'] ?? 0)),
                row('Total debited', money.format(item['debitAmount'] ?? ((num.tryParse('${item['amount'] ?? 0}') ?? 0) + (num.tryParse('${item['fee'] ?? 0}') ?? 0)))),
                row('Bank', item['bankName'] ?? item['bankCode']),
                row('Account number', item['accountNumber']),
                row('Account name', item['accountName']),
                row('Transaction reference', item['reference']),
                row('Batch reference', batchReference),
                if (item['failureReason'] != null) row('Failure reason', item['failureReason']),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
