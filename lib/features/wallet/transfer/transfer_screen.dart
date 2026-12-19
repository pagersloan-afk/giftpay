import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

import 'package:utilityhub/config/api.dart';
import 'package:utilityhub/core/theme/giftpay_theme.dart';
import 'package:utilityhub/core/widgets/app_responsive_layout.dart';
import 'transfer_success_screen.dart';

import 'package:utilityhub/features/wallet/transfer/bank_selection_screen.dart';
import 'package:utilityhub/features/wallet/transfer/wigets/transfer_notice_card.dart';

import 'wigets/amount_card.dart';
import 'wigets/auth_method_dialog.dart';
import 'wigets/confirm_dialog.dart';
import 'wigets/description_card.dart';
import 'wigets/pin_entry_dialog.dart';
import 'wigets/transfer_to_card.dart';
import 'wigets/transfer_from_card.dart';

class TransferScreen extends StatefulWidget {
  const TransferScreen({super.key});

  @override
  State<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends State<TransferScreen> {
  final amountCtrl = TextEditingController();
  final accountCtrl = TextEditingController();
  final descriptionCtrl = TextEditingController();

  String? selectedBankCode;
  String? selectedBankName;
  String? resolvedName;

  bool resolving = false;
  bool loadingBanks = true;
  bool submitting = false;
  Timer? _accountResolveTimer;

  List<dynamic> banks = [];
  List<Map<String, dynamic>> recentBeneficiaries = [];
  double? walletBalance;
  String? _pendingOtpReference;
  String? _pendingFlutterwaveReceiptReference;
  Map<String, String>? _pendingTransferSuccessDetails;

  @override
  void initState() {
    super.initState();

    _loadBanks();
    _loadWalletBalance();
    _loadRecentBeneficiaries();
  }

  @override
  void dispose() {
    amountCtrl.dispose();
    accountCtrl.dispose();
    descriptionCtrl.dispose();
    _accountResolveTimer?.cancel();

    super.dispose();
  }

  // ============================================================
  // WALLET BALANCE
  // ============================================================

  Future<void> _loadWalletBalance() async {
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      return;
    }

    final userId = user.uid;

    try {
      final doc = await FirebaseFirestore.instance
          .collection("wallets")
          .doc(userId)
          .get();

      if (!mounted) {
        return;
      }

      if (doc.exists) {
        final rawBalance = doc.data()?["balance"];

        final parsedBalance = rawBalance is num
            ? rawBalance.toDouble()
            : double.tryParse(rawBalance?.toString() ?? "") ?? 0.0;

        setState(() {
          walletBalance = parsedBalance;
        });
      }
    } catch (_) {
      // Keep existing UI behavior.
    }
  }

  // ============================================================
  // BANK LIST
  // ============================================================

  Future<void> _loadBanks() async {
    try {
      final response = await http.get(
        Uri.parse(ApiConfig.api("/api/transfer/banks")),
      );

      final data = jsonDecode(response.body);

      if (!mounted) return;

      if (data["status"] == true) {
        setState(() {
          banks = data["data"] ?? [];
          loadingBanks = false;
        });
      } else {
        setState(() {
          loadingBanks = false;
        });
      }
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        loadingBanks = false;
      });
    }
  }

  Future<void> _loadRecentBeneficiaries() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.get(
        Uri.parse(ApiConfig.api("/api/transfer/recent-beneficiaries")),
        headers: {"Authorization": "Bearer $token"},
      );
      final data = jsonDecode(response.body);
      if (!mounted || response.statusCode < 200 || response.statusCode >= 300 ||
          data is! Map || data["status"] != true) return;
      final rows = data["beneficiaries"];
      setState(() {
        recentBeneficiaries = rows is List
            ? rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : [];
      });
    } catch (_) {
      // Recent recipients are an enhancement; transfer remains usable if unavailable.
    }
  }

  List<Map<String, dynamic>> get _matchingRecentBeneficiaries {
    final typed = accountCtrl.text.replaceAll(RegExp(r"\D"), "");
    final matches = recentBeneficiaries.where((item) {
      final number = (item["accountNumber"] ?? "").toString();
      return typed.isEmpty || number.startsWith(typed);
    }).take(5).toList();
    return matches;
  }

  void _onAccountChanged(String value) {
    _accountResolveTimer?.cancel();
    if (mounted) {
      setState(() {
        if (resolvedName != null) resolvedName = null;
      });
    }
    if (value.trim().length == 10) {
      _accountResolveTimer = Timer(
        const Duration(milliseconds: 450),
        _resolveAccount,
      );
    }
  }

  void _selectRecentBeneficiary(Map<String, dynamic> item) {
    final bankCode = item["bankCode"]?.toString();
    final savedBankName = item["bankName"]?.toString();
    final matchedBank = banks.where((raw) =>
        raw is Map && raw["code"]?.toString() == bankCode).cast<Map>().toList();
    final bankName = matchedBank.isNotEmpty
        ? matchedBank.first["name"]?.toString()
        : savedBankName;
    _accountResolveTimer?.cancel();
    setState(() {
      selectedBankCode = bankCode;
      selectedBankName = (bankName == null || bankName.isEmpty) ? bankCode : bankName;
      accountCtrl.text = item["accountNumber"]?.toString() ?? "";
      resolvedName = null;
    });
    _resolveAccount();
  }

  Widget _recentBeneficiarySuggestions() {
    final matches = _matchingRecentBeneficiaries;
    if (matches.isEmpty || resolvedName != null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Text("Recent beneficiaries", style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
          for (final item in matches)
            ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: const Icon(Icons.history, color: Color(0xFF75A1FF), size: 18),
              title: Text("${item["accountName"] ?? "Beneficiary"}", style: const TextStyle(color: Colors.white, fontSize: 13)),
              subtitle: Text("${item["accountNumber"]} • ${item["bankName"] ?? item["bankCode"]}", style: const TextStyle(color: Colors.white60, fontSize: 11)),
              onTap: () => _selectRecentBeneficiary(item),
            ),
        ],
      ),
    );
  }

  // ============================================================
  // ACCOUNT NAME ENQUIRY
  // ============================================================

  Future<void> _resolveAccount() async {
    final acct = accountCtrl.text.trim();
    final bankCode = selectedBankCode;

    if (acct.length != 10 || bankCode == null) {
      return;
    }

    if (mounted) {
      setState(() {
        resolving = true;
      });
    }

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) return;
      final response = await http.post(
        Uri.parse(ApiConfig.api("/api/transfer/resolve-account")),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode({"bankCode": bankCode, "accountNumber": acct}),
      );

      final data = jsonDecode(response.body);

      // Ignore stale responses if the user changed the account or bank
      // while this account-name enquiry was still in progress.
      if (!mounted ||
          accountCtrl.text.trim() != acct ||
          selectedBankCode != bankCode) {
        return;
      }

      if (data["status"] == true) {
        setState(() {
          resolvedName = data["data"]?["accountName"];
        });
      } else {
        setState(() {
          resolvedName = null;
        });
      }
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        resolvedName = null;
      });
    }

    if (!mounted) {
      return;
    }

    setState(() {
      resolving = false;
    });
  }

  // ============================================================
  // TRANSFER REQUEST
  //
  // The backend is authoritative for PIN verification.
  //
  // Possible PIN responses:
  //
  // PIN_INVALID
  // PIN_LOCKED
  // PIN_NOT_SET
  // AUTH_REQUIRED
  // AUTH_INVALID
  //
  // A successful backend response returns:
  //
  // PinVerificationStatus.success
  // ============================================================

  Future<PinVerificationResult> _submitTransfer(String transactionPin) async {
    if (submitting) {
      return const PinVerificationResult(
        status: PinVerificationStatus.error,
        message: "A transfer is already being processed.",
      );
    }

    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      return const PinVerificationResult(
        status: PinVerificationStatus.authRequired,
        message: "Authentication is required. Please sign in again.",
      );
    }

    if (mounted) {
      setState(() {
        submitting = true;
      });
    }

    try {
      // ========================================================
      // FIREBASE AUTH TOKEN
      // ========================================================

      final idToken = await user.getIdToken(true);

      if (idToken == null || idToken.isEmpty) {
        return const PinVerificationResult(
          status: PinVerificationStatus.authRequired,
          message: "Authentication expired. Please sign in again.",
        );
      }

      // ========================================================
      // TRANSFER REQUEST
      // ========================================================

      final response = await http.post(
        Uri.parse(ApiConfig.api("/api/transfer/transfer-to-bank")),
        headers: {
          "Content-Type": "application/json",

          // Required by the backend auth middleware.
          "Authorization": "Bearer $idToken",
        },
        body: jsonEncode({
          "amount": amountCtrl.text.trim(),

          "bankCode": selectedBankCode,

          "accountNumber": accountCtrl.text.trim(),

          "accountName": resolvedName,

          // The Monnify backend expects this
          // field as `reason`.
          "reason": descriptionCtrl.text.trim().isEmpty
              ? "Wallet Cashout"
              : descriptionCtrl.text.trim(),

          // IMPORTANT:
          // This PIN is sent only over the
          // authenticated HTTPS request.
          //
          // The backend verifies it before
          // creating the debit reservation
          // or calling Monnify.
          "transactionPin": transactionPin,
        }),
      );

      // ========================================================
      // SAFE JSON PARSING
      // ========================================================

      dynamic data;

      try {
        data = jsonDecode(response.body);
      } catch (_) {
        data = null;
      }

      final Map<String, dynamic>? responseData = data is Map
          ? Map<String, dynamic>.from(data)
          : null;

      // ========================================================
      // BACKEND ERROR CODE
      // ========================================================

      final String? code = responseData?["code"]?.toString();

      final String? backendMessage = responseData?["message"]?.toString();

      // ========================================================
      // PIN LOCKED
      //
      // Backend returns:
      //
      // code: PIN_LOCKED
      // lockedUntil: milliseconds
      //
      // The PIN dialog uses this to disable
      // keypad input and display countdown.
      // ========================================================

      if (code == "PIN_LOCKED") {
        final rawLockedUntil = responseData?["lockedUntil"];

        int? lockedUntilMillis;

        if (rawLockedUntil is num) {
          lockedUntilMillis = rawLockedUntil.toInt();
        } else if (rawLockedUntil != null) {
          lockedUntilMillis = int.tryParse(rawLockedUntil.toString());
        }

        DateTime? lockedUntil;

        if (lockedUntilMillis != null && lockedUntilMillis > 0) {
          lockedUntil = DateTime.fromMillisecondsSinceEpoch(lockedUntilMillis);
        }

        return PinVerificationResult(
          status: PinVerificationStatus.locked,
          message:
              backendMessage ??
              "Transaction PIN temporarily locked after too many failed attempts.",
          lockedUntil: lockedUntil,
        );
      }

      // ========================================================
      // INVALID PIN
      // ========================================================

      if (code == "PIN_INVALID") {
        return PinVerificationResult(
          status: PinVerificationStatus.invalid,
          message: backendMessage ?? "Incorrect transaction PIN.",
        );
      }

      // ========================================================
      // PIN NOT SET
      // ========================================================

      if (code == "PIN_NOT_SET") {
        return PinVerificationResult(
          status: PinVerificationStatus.pinNotSet,
          message:
              backendMessage ??
              "Transaction PIN has not been set for this account.",
        );
      }

      // ========================================================
      // AUTH REQUIRED / INVALID
      // ========================================================

      if (code == "AUTH_REQUIRED" || code == "AUTH_INVALID") {
        return PinVerificationResult(
          status: PinVerificationStatus.authRequired,
          message:
              backendMessage ??
              "Authentication is required. Please sign in again.",
        );
      }

      // ========================================================
      // HTTP SUCCESS
      // ========================================================

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final transferStatus = (responseData?["transferStatus"] ?? "")
            .toString()
            .toUpperCase();

        // ======================================================
        // SUCCESS / COMPLETED
        // ======================================================

        final provider = (responseData?["provider"] ?? "")
            .toString()
            .toLowerCase();
        final reference =
            (responseData?["requestId"] ??
                    responseData?["providerReference"] ??
                    "")
                .toString()
                .trim();

        if (provider == "flutterwave" && reference.isNotEmpty) {
          var confirmedStatus = transferStatus;
          if (confirmedStatus != "SUCCESS" &&
              confirmedStatus != "COMPLETED" &&
              confirmedStatus != "FAILED") {
            confirmedStatus = await _pollFlutterwaveTransferStatus(reference);
          }

          if (!mounted) {
            return const PinVerificationResult(
              status: PinVerificationStatus.success,
            );
          }

          if (confirmedStatus == "SUCCESS" || confirmedStatus == "COMPLETED") {
            _pendingFlutterwaveReceiptReference = reference;
            return const PinVerificationResult(
              status: PinVerificationStatus.success,
            );
          }

          if (confirmedStatus == "FAILED") {
            const message =
                "Flutterwave could not complete this transfer. Check your transaction history for the final status and refund.";
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text(message)));
            return const PinVerificationResult(
              status: PinVerificationStatus.error,
              message: message,
            );
          }

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "Transfer submitted successfully. Final settlement is still being confirmed. Reference: $reference. Please do not send it again.",
              ),
              duration: const Duration(seconds: 6),
            ),
          );
          return const PinVerificationResult(
            status: PinVerificationStatus.success,
          );
        }

        if (transferStatus == "SUCCESS" || transferStatus == "COMPLETED") {
          final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
          _pendingTransferSuccessDetails = {
            "amount": NumberFormat("#,##0.00").format(amount),
            "name": resolvedName ?? "the beneficiary",
            "bank": selectedBankName ?? "Bank transfer",
            "account": accountCtrl.text.trim(),
            "reference": responseData?["requestId"]?.toString() ?? "",
            "provider": responseData?["provider"]?.toString() ?? "monnify",
          };
          return const PinVerificationResult(
            status: PinVerificationStatus.success,
          );
        }

        if (transferStatus == "PENDING" ||
            transferStatus == "AWAITING_PROCESSING" ||
            transferStatus == "IN_PROGRESS" ||
            transferStatus == "PENDING_RECONCILIATION") {
          if (reference.isNotEmpty) {
            final finalStatus = provider == "flutterwave"
                ? await _pollFlutterwaveTransferStatus(reference)
                : await _pollMonnifyTransferStatus(reference);
            if (!mounted) {
              return const PinVerificationResult(status: PinVerificationStatus.success);
            }
            if (finalStatus == "SUCCESS" || finalStatus == "COMPLETED") {
              final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
              _pendingTransferSuccessDetails = {
                "amount": NumberFormat("#,##0.00").format(amount),
                "name": resolvedName ?? "the beneficiary",
                "bank": selectedBankName ?? "Bank transfer",
                "account": accountCtrl.text.trim(),
                "reference": reference,
                "provider": provider,
              };
              return const PinVerificationResult(status: PinVerificationStatus.success);
            }
            if (finalStatus == "FAILED") {
              const message = "The bank transfer was not completed. Check your transaction history for the final status and any refund.";
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(message)));
              return const PinVerificationResult(status: PinVerificationStatus.error, message: message);
            }
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  "Transfer submitted. Final settlement is still being confirmed. Reference: $reference. Please do not send it again.",
                ),
                duration: const Duration(seconds: 6),
              ),
            );
          }
          return const PinVerificationResult(status: PinVerificationStatus.success);
        }

        // ======================================================
        // MONNIFY PENDING AUTHORIZATION
        // ======================================================

        if (transferStatus == "PENDING_AUTHORIZATION" ||
            transferStatus == "OTP_EMAIL_DISPATCH_FAILED") {
          final reference = responseData?["requestId"]?.toString();
          if (reference != null && reference.isNotEmpty) {
            _pendingOtpReference = reference;
          }
          return const PinVerificationResult(
            status: PinVerificationStatus.success,
          );
        }

        // ======================================================
        // OTHER HTTP 2xx FAILURE
        // ======================================================

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(backendMessage ?? "Transfer failed.")),
          );
        }

        return PinVerificationResult(
          status: PinVerificationStatus.error,
          message: backendMessage ?? "Transfer failed.",
        );
      }

      // ========================================================
      // NON-2xx RESPONSE
      //
      // PIN-specific errors were already handled above.
      // Any remaining error is a transfer/backend error.
      // ========================================================

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(backendMessage ?? "Transfer failed.")),
        );
      }

      return PinVerificationResult(
        status: PinVerificationStatus.error,
        message: backendMessage ?? "Transfer failed.",
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Unable to connect to GiftPay. Please try again."),
          ),
        );
      }

      return const PinVerificationResult(
        status: PinVerificationStatus.error,
        message: "Unable to connect to GiftPay. Please try again.",
      );
    } finally {
      if (mounted) {
        setState(() {
          submitting = false;
        });
      }
    }
  }

  // ============================================================
  // CONFIRM TRANSFER
  // ============================================================

  void _showConfirmDialog() {
    if (resolvedName == null ||
        selectedBankCode == null ||
        amountCtrl.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Complete all fields")));

      return;
    }

    final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;

    const fee = 10.75;

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => ConfirmDialog(
        amount: amount,
        fee: fee,
        onConfirm: _showAuthMethodDialog,
      ),
    );
  }

  // ============================================================
  // AUTHENTICATION METHOD
  // ============================================================

  void _showAuthMethodDialog() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => AuthMethodDialog(
        onPinSelected: _showPinDialog,
        onSecurePassSelected: () {},
        onSaveOptionChanged: (_) {},
      ),
    );
  }

  // ============================================================
  // PIN DIALOG
  // ============================================================

  Future<void> _showPinDialog() async {
    final result = await showDialog<PinVerificationResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PinEntryDialog(
        onCompleted: _submitTransfer,
        onChangeMethod: _showAuthMethodDialog,
      ),
    );

    if (!mounted) return;

    final flutterwaveReference = _pendingFlutterwaveReceiptReference;
    if (flutterwaveReference != null && flutterwaveReference.isNotEmpty) {
      _pendingFlutterwaveReceiptReference = null;
      await _showFlutterwaveTransferSuccess(flutterwaveReference);
      return;
    }

    final successDetails = _pendingTransferSuccessDetails;
    if (result?.isSuccess == true && successDetails != null) {
      _pendingTransferSuccessDetails = null;
      await _openTransferSuccess(
        amount: successDetails["amount"]!,
        name: successDetails["name"]!,
        bank: successDetails["bank"]!,
        account: successDetails["account"]!,
        reference: successDetails["reference"],
        isFlutterwave: successDetails["provider"]?.toLowerCase() == "flutterwave",
      );
      return;
    }

    final reference = _pendingOtpReference;
    if (reference != null && reference.isNotEmpty) {
      _pendingOtpReference = null;
      await _showTransferOtpDialog(reference);
    }
  }

  // ============================================================
  // MONNIFY TRANSFER OTP
  // ============================================================

  Future<void> _showTransferOtpDialog(String reference) async {
    final otpController = TextEditingController();
    bool busy = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF171A21),
          title: const Text(
            'Authorize bank transfer',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Enter the transfer authorization code sent to your registered business contact to approve this transfer.',
                  style: TextStyle(color: Color(0xFFCBD5E1)),
                ),
                const SizedBox(height: 12),
                Text(
                  'Reference: $reference',
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: otpController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  autofocus: true,
                  style: const TextStyle(
                    color: Colors.white,
                    letterSpacing: 8,
                    fontSize: 22,
                  ),
                  decoration: InputDecoration(
                    labelText: '6-digit OTP',
                    labelStyle: const TextStyle(color: Color(0xFFCBD5E1)),
                    counterText: '',
                    errorText: errorText,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFF475569)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFF4FC3F7)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      setDialogState(() {
                        busy = true;
                        errorText = null;
                      });
                      try {
                        final user = FirebaseAuth.instance.currentUser;
                        if (user == null)
                          throw Exception('Please sign in again.');
                        final token = await user.getIdToken(true);
                        final response = await http.post(
                          Uri.parse(
                            ApiConfig.api('/api/transfer/transfer-resend-otp'),
                          ),
                          headers: {
                            'Content-Type': 'application/json',
                            'Authorization': 'Bearer $token',
                          },
                          body: jsonEncode({'reference': reference}),
                        );
                        final body = jsonDecode(response.body);
                        if (response.statusCode < 200 ||
                            response.statusCode >= 300 ||
                            body['status'] != true) {
                          throw Exception(
                            body['message'] ?? 'Could not resend OTP.',
                          );
                        }
                        setDialogState(() {
                          errorText = null;
                        });
                        if (mounted)
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Transfer authorization code resend requested.',
                              ),
                            ),
                          );
                      } catch (e) {
                        setDialogState(() {
                          errorText = e.toString().replaceFirst(
                            'Exception: ',
                            '',
                          );
                        });
                      } finally {
                        setDialogState(() {
                          busy = false;
                        });
                      }
                    },
              child: const Text('Resend OTP'),
            ),
            ElevatedButton(
              onPressed: busy
                  ? null
                  : () async {
                      final otp = otpController.text.trim();
                      if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
                        setDialogState(() {
                          errorText = 'Enter the six-digit OTP.';
                        });
                        return;
                      }
                      setDialogState(() {
                        busy = true;
                        errorText = null;
                      });
                      try {
                        final user = FirebaseAuth.instance.currentUser;
                        if (user == null)
                          throw Exception('Please sign in again.');
                        final token = await user.getIdToken(true);
                        final response = await http.post(
                          Uri.parse(
                            ApiConfig.api('/api/transfer/transfer-authorize'),
                          ),
                          headers: {
                            'Content-Type': 'application/json',
                            'Authorization': 'Bearer $token',
                          },
                          body: jsonEncode({
                            'reference': reference,
                            'authorizationCode': otp,
                          }),
                        );
                        dynamic decoded;
                        try {
                          decoded = jsonDecode(response.body);
                        } catch (_) {
                          decoded = null;
                        }
                        final body = decoded is Map
                            ? Map<String, dynamic>.from(decoded)
                            : <String, dynamic>{};
                        if (response.statusCode < 200 ||
                            response.statusCode >= 300 ||
                            body['status'] != true) {
                          throw Exception(
                            body['message'] ?? 'OTP authorization failed.',
                          );
                        }
                        if (dialogContext.mounted)
                          Navigator.of(dialogContext).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'OTP submitted. Checking transfer status…',
                              ),
                            ),
                          );
                          await _checkTransferStatus(reference);
                        }
                      } catch (e) {
                        setDialogState(() {
                          errorText = e.toString().replaceFirst(
                            'Exception: ',
                            '',
                          );
                        });
                      } finally {
                        if (dialogContext.mounted)
                          setDialogState(() {
                            busy = false;
                          });
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF4FC3F7),
                foregroundColor: Colors.black,
              ),
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Authorize transfer'),
            ),
          ],
        ),
      ),
    );
    otpController.dispose();
  }

  Future<String> _pollFlutterwaveTransferStatus(String reference) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return "PENDING";

    // A create-transfer response may be NEW/PENDING. Poll the provider-backed
    // endpoint briefly and show success only after Flutterwave confirms it.
    for (var attempt = 0; attempt < 15; attempt++) {
      if (attempt > 0) await Future.delayed(const Duration(seconds: 2));
      if (!mounted) return "PENDING";

      try {
        final token = await user.getIdToken(true);
        if (token == null || token.isEmpty) continue;
        final response = await http
            .get(
              Uri.parse(
                ApiConfig.api(
                  '/api/transfer/flutterwave-transfer-status/${Uri.encodeComponent(reference)}',
                ),
              ),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 7));

        dynamic decoded;
        try {
          decoded = jsonDecode(response.body);
        } catch (_) {
          decoded = null;
        }
        if (decoded is! Map) continue;
        final body = Map<String, dynamic>.from(decoded);
        final data = body['data'] is Map
            ? Map<String, dynamic>.from(body['data'] as Map)
            : <String, dynamic>{};
        final status = (body['transferStatus'] ?? data['status'] ?? '')
            .toString()
            .toUpperCase();
        if (status == 'SUCCESS' ||
            status == 'COMPLETED' ||
            status == 'FAILED') {
          return status;
        }
      } catch (_) {
        // A network error is never treated as a successful transfer.
      }
    }
    return "PENDING";
  }

  Future<String> _pollMonnifyTransferStatus(String reference) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return "PENDING";

    // The transfer request may be accepted before Monnify reports its final
    // settlement. Re-query the existing reference; never create another transfer.
    for (var attempt = 0; attempt < 15; attempt++) {
      if (attempt > 0) await Future.delayed(const Duration(seconds: 2));
      if (!mounted) return "PENDING";
      try {
        final token = await user.getIdToken(true);
        if (token == null || token.isEmpty) continue;
        final response = await http.get(
          Uri.parse(ApiConfig.api(
            '/api/transfer/transfer-status/${Uri.encodeComponent(reference)}',
          )),
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(const Duration(seconds: 7));
        if (response.statusCode < 200 || response.statusCode >= 300) continue;
        final decoded = jsonDecode(response.body);
        if (decoded is! Map) continue;
        final rawData = decoded['data'];
        final data = rawData is Map ? Map<String, dynamic>.from(rawData) : <String, dynamic>{};
        final status = (decoded['transferStatus'] ?? data['status'] ?? data['transactionStatus'] ?? '')
            .toString().toUpperCase();
        if (['SUCCESS', 'SUCCESSFUL', 'COMPLETED'].contains(status)) return 'SUCCESS';
        if (['FAILED', 'REVERSED', 'CANCELLED', 'CANCELED', 'EXPIRED'].contains(status)) return 'FAILED';
      } catch (_) {
        // A status lookup failure is not evidence of success or failure.
      }
    }
    return 'PENDING';
  }

  Future<void> _showFlutterwaveTransferSuccess(String reference) async {
    if (!mounted) return;
    final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
    await _openTransferSuccess(
      amount: NumberFormat("#,##0.00").format(amount),
      name: resolvedName ?? "the beneficiary",
      bank: selectedBankName ?? "Bank transfer",
      account: accountCtrl.text.trim(),
      reference: reference,
      isFlutterwave: true,
    );
  }

  Future<void> _openTransferSuccess({
    required String amount,
    required String name,
    required String bank,
    required String account,
    String? reference,
    bool isFlutterwave = false,
  }) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TransferSuccessScreen(
          amount: amount,
          name: name,
          bank: bank,
          account: account,
          reference: reference,
          isFlutterwave: isFlutterwave,
        ),
      ),
    );
  }

  Future<void> _checkTransferStatus(String reference) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final token = await user.getIdToken(true);
      final response = await http.get(
        Uri.parse(
          ApiConfig.api(
            '/api/transfer/flutterwave-transfer-status/${Uri.encodeComponent(reference)}',
          ),
        ),
        headers: {'Authorization': 'Bearer $token'},
      );
      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        decoded = null;
      }
      final body = decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      final data = body['data'] is Map
          ? Map<String, dynamic>.from(body['data'])
          : <String, dynamic>{};
      final status = (data['status'] ?? '').toString().toUpperCase();
      if (!mounted) return;
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          (status == 'SUCCESS' || status == 'COMPLETED')) {
        final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
        await _openTransferSuccess(
          amount: NumberFormat('#,##0.00').format(amount),
          name: resolvedName ?? "the beneficiary",
          bank: selectedBankName ?? "Bank transfer",
          account: accountCtrl.text.trim(),
          reference: reference,
          isFlutterwave: true,
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Current transfer status: ${status.isEmpty ? 'not confirmed yet' : status}. Check status before retrying.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'OTP was submitted, but status could not be refreshed. Do not retry the transfer yet.',
            ),
          ),
        );
    }
  }

  // ============================================================
  // BANK SELECTOR
  // ============================================================

  Future<void> _openBankSelector() async {
    if (loadingBanks || banks.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Bank list not loaded yet")));

      return;
    }

    final selected = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => BankSelectionScreen(banks: banks)),
    );

    if (selected != null) {
      setState(() {
        selectedBankCode = selected["code"];

        selectedBankName = selected["name"];

        resolvedName = null;
      });

      _resolveAccount();
    }
  }

  // ============================================================
  // BUILD
  // ============================================================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),

      appBar: const AppHeaderr(title: "Transfer to Bank"),

      body: Stack(
        children: [
          // ======================================================
          // BACKGROUND
          // ======================================================
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  colors: [Color(0x334FC3F7), Colors.transparent],
                  radius: 1.2,
                  center: Alignment.topCenter,
                ),
              ),
            ),
          ),

          // ======================================================
          // MAIN CONTENT
          // ======================================================
          AppResponsiveLayout(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),

              child: Column(
                children: [
                  // ==================================================
                  // NOTICE
                  // ==================================================
                  const TransferNoticeCard(),

                  const SizedBox(height: 18),

                  // ==================================================
                  // PAYING FROM
                  // ==================================================
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      "Paying from",
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFFE5E7EB),
                      ),
                    ),
                  ),

                  const SizedBox(height: 6),

                  // ==================================================
                  // TRANSFER FROM
                  // ==================================================
                  const TransferFromCard(),

                  const SizedBox(height: 6),

                  // ==================================================
                  // TRANSFER TO
                  // ==================================================
                  TransferToCard(
                    selectedBankName: selectedBankName,
                    resolvedName: resolvedName,
                    resolving: resolving,
                    onSelectBank: _openBankSelector,
                    onAccountChanged: _onAccountChanged,
                    accountController: accountCtrl,
                  ),
                  _recentBeneficiarySuggestions(),

                  // ==================================================
                  // AMOUNT
                  // ==================================================
                  AmountCard(controller: amountCtrl),

                  // ==================================================
                  // DESCRIPTION
                  // ==================================================
                  DescriptionCard(controller: descriptionCtrl),

                  const SizedBox(height: 32),

                  // ==================================================
                  // CONTINUE
                  // ==================================================
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: submitting ? null : _showConfirmDialog,

                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4FC3F7),

                        padding: const EdgeInsets.symmetric(vertical: 16),

                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),

                        elevation: 8,

                        shadowColor: const Color(0xFF4FC3F7).withOpacity(0.45),
                      ),

                      child: const Text(
                        "Continue",
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),

          // ======================================================
          // TRANSFER LOADING OVERLAY
          // ======================================================
          if (submitting)
            Positioned.fill(
              child: Container(
                color: Colors.black.withOpacity(0.45),

                child: const Center(
                  child: CircularProgressIndicator(color: Color(0xFF4FC3F7)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
