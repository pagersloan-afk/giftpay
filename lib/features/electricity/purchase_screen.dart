import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/widgets/app_responsive_layout.dart';
import 'package:utilityhub/features/wallet/transfer/wigets/pin_entry_dialog.dart';

import 'electricity_processing_screen.dart';

class PurchaseElectricityScreen extends StatefulWidget {
  final String meterNumber;
  final String customerName;
  final String customerAddress;
  final String discoCode;
  final String meterType;
  final String productCode;
  final String validationReference;

  const PurchaseElectricityScreen({
    super.key,
    required this.meterNumber,
    required this.customerName,
    this.customerAddress = '',
    required this.discoCode,
    required this.meterType,
    required this.productCode,
    this.validationReference = '',
  });

  @override
  State<PurchaseElectricityScreen> createState() => _PurchaseElectricityScreenState();
}

class _PurchaseElectricityScreenState extends State<PurchaseElectricityScreen> {
  final _formKey = GlobalKey<FormState>();
  String amount = '';
  String phone = '';
  bool loading = false;

  Future<Map<String, String>> _authHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Your session has expired. Please sign in again.');
    final token = await user.getIdToken();
    if (token == null || token.isEmpty) {
      throw Exception('Unable to authenticate your session. Please sign in again.');
    }
    return {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };
  }

  Future<PinVerificationResult> _verifyTransactionPin(String pin) async {
    try {
      final response = await http
          .post(
            Uri.parse(ApiConfig.apiRoute('/transaction-pin/verify')),
            headers: await _authHeaders(),
            body: jsonEncode({'transactionPin': pin}),
          )
          .timeout(const Duration(seconds: 20));

      final data = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      if (response.statusCode >= 200 && response.statusCode < 300 && data['status'] == true) {
        return const PinVerificationResult(status: PinVerificationStatus.success);
      }

      final code = (data['code'] ?? '').toString();
      final message = (data['message'] ?? 'PIN verification failed.').toString();
      if (code == 'PIN_LOCKED') {
        final rawLockedUntil = data['lockedUntil'];
        DateTime? lockedUntil;
        if (rawLockedUntil is num) {
          lockedUntil = DateTime.fromMillisecondsSinceEpoch(rawLockedUntil.toInt());
        } else if (rawLockedUntil is String) {
          lockedUntil = DateTime.tryParse(rawLockedUntil);
        }
        return PinVerificationResult(
          status: PinVerificationStatus.locked,
          message: message,
          lockedUntil: lockedUntil,
        );
      }
      if (code == 'PIN_NOT_SET') {
        return PinVerificationResult(
          status: PinVerificationStatus.pinNotSet,
          message: 'You have not set a transaction PIN. Please create one before buying electricity.',
        );
      }
      if (code == 'AUTH_REQUIRED') {
        return PinVerificationResult(
          status: PinVerificationStatus.authRequired,
          message: message,
        );
      }
      return PinVerificationResult(
        status: PinVerificationStatus.invalid,
        message: message,
      );
    } catch (_) {
      return PinVerificationResult(
        status: PinVerificationStatus.error,
        message: 'Unable to verify your PIN. Check your connection and try again.',
      );
    }
  }

  Future<void> _submitPurchase(String transactionPin) async {
    if (loading) return;
    setState(() => loading = true);

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('Your session has expired. Please sign in again.');
      final response = await http
          .post(
            Uri.parse(ApiConfig.api('/api/electricity/wallet/pay-electricity')),
            headers: await _authHeaders(),
            body: jsonEncode({
              'meterNumber': widget.meterNumber,
              'billerCode': widget.discoCode,
              'amount': amount,
              'phone': phone,
              'customerName': widget.customerName,
              'giftpayCustomerName': (user.displayName?.trim().isNotEmpty == true)
                  ? user.displayName!.trim()
                  : (user.email ?? 'GiftPay Customer'),
              'customerAddress': widget.customerAddress,
              'meterType': widget.meterType,
              'productCode': widget.productCode,
              'transactionPin': transactionPin,
              if (widget.validationReference.isNotEmpty)
                'validationReference': widget.validationReference,
            }),
          )
          .timeout(const Duration(seconds: 45));

      final data = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      if (!mounted) return;

      if (response.statusCode >= 200 && response.statusCode < 300 && data['status'] == true) {
        final requestId = data['requestId'] ?? data['reference'];
        if (requestId == null || requestId.toString().isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('We received the payment response but no transaction reference was returned. Please check transaction history before retrying.')),
          );
          return;
        }

        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ElectricityProcessingScreen(
              requestId: requestId.toString(),
              userId: user.uid,
              meterNumber: widget.meterNumber,
              amount: amount,
              customerName: widget.customerName,
              customerAddress: widget.customerAddress,
            ),
          ),
        );
        return;
      }

      final message = (data['message'] ?? 'Electricity payment failed.').toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _openPinAndPay() async {
    if (loading || !_formKey.currentState!.validate()) return;

    String enteredPin = '';
    final result = await showDialog<PinVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PinEntryDialog(
        onCompleted: (pin) async {
          enteredPin = pin;
          return _verifyTransactionPin(pin);
        },
        onChangeMethod: () {},
      ),
    );

    if (!mounted || result == null || !result.isSuccess || !RegExp(r'^\d{4}$').hasMatch(enteredPin)) {
      return;
    }

    await _submitPurchase(enteredPin);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Purchase Electricity')),
      body: AppResponsiveLayout(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.06),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.15), width: 1.2),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.customerName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white)),
                      const SizedBox(height: 6),
                      Text('Meter: ${widget.meterNumber}', style: const TextStyle(fontSize: 14, color: Colors.white70)),
                      const SizedBox(height: 4),
                      Text('Provider: ${widget.discoCode}', style: const TextStyle(fontSize: 14, color: Colors.white70)),
                      const SizedBox(height: 4),
                      Text('Product: ${widget.productCode}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                TextFormField(
                  decoration: const InputDecoration(
                    labelText: 'Amount (₦)',
                    helperText: 'GiftPay minimum: ₦200. ClubKonnect does not publish a universal maximum in its API guide.',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.number,
                  onChanged: (value) => amount = value.trim(),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) return 'Enter amount';
                    final parsed = double.tryParse(value.trim()) ?? 0;
                    if (parsed < 200) return 'Minimum purchase is ₦200';
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  decoration: const InputDecoration(labelText: 'Phone Number', border: OutlineInputBorder()),
                  keyboardType: TextInputType.phone,
                  onChanged: (value) => phone = value.trim(),
                  validator: (value) => value == null || value.trim().isEmpty ? 'Enter phone number' : null,
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: loading ? null : _openPinAndPay,
                    child: loading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Text('Pay with Wallet'),
                  ),
                ),
                const SizedBox(height: 12),
                const Center(
                  child: Text(
                    'Your 4-digit transaction PIN is required to authorize this purchase.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
