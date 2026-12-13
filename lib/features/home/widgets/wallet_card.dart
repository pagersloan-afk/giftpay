import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:utilityhub/features/wallet/services/wallet_service.dart';
import 'package:utilityhub/features/wallet/services/virtual_account_service.dart';
import 'package:utilityhub/features/wallet/models/virtual_account.dart';

class WalletCard extends StatefulWidget {
  const WalletCard({super.key});

  @override
  State<WalletCard> createState() => _WalletCardState();
}

class _WalletCardState extends State<WalletCard>
    with SingleTickerProviderStateMixin {
  final WalletService wallet = WalletService();

  late AnimationController _controller;
  late Animation<double> _balanceAnimation;

  double _oldBalance = 0;
  double _newBalance = 0;

  bool _isHidden = false;

  StreamSubscription<double>? _balanceSub;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _balanceAnimation = Tween<double>(begin: 0, end: 0).animate(_controller);

    _balanceSub = wallet.balanceStream().listen((value) {
      if (!mounted) return;

      setState(() {
        _oldBalance = _newBalance;
        _newBalance = value;

        _balanceAnimation = Tween<double>(begin: _oldBalance, end: _newBalance)
            .animate(
              CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
            );

        _controller.forward(from: 0);
      });
    });
  }

  @override
  void dispose() {
    _balanceSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleDeposit(BuildContext context) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final service = VirtualAccountService();

    // ⭐ Only FETCH existing virtual account (no creation here)
    final VirtualAccount? va = await service.getVirtualAccount(user.uid);

    if (va == null) {
      // Virtual account missing – handle gracefully
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Virtual account not found. Please contact support."),
        ),
      );
      return;
    }

    // ⭐ Route to Add Money screen with the existing virtual account
    Navigator.pushNamed(context, "/add-money", arguments: va);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [const Color(0x334FC3F7), Colors.transparent],
                radius: 1.2,
                center: Alignment.topCenter,
              ),
            ),
          ),
        ),

        AnimatedContainer(
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOut,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),

          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withOpacity(0.12),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF4FC3F7).withOpacity(0.10),
                blurRadius: 22,
                offset: const Offset(0, 6),
              ),
            ],
          ),

          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // HEADER
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: const [
                      Icon(
                        Icons.account_balance_wallet_outlined,
                        color: Colors.white70,
                        size: 20,
                      ),
                      SizedBox(width: 6),
                      Text(
                        "Available Wallet Balance",
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),

                  GestureDetector(
                    onTap: () {
                      setState(() => _isHidden = !_isHidden);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withOpacity(0.15),
                        ),
                      ),
                      child: Icon(
                        _isHidden ? Icons.visibility_off : Icons.visibility,
                        size: 18,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // BALANCE
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                child: _isHidden
                    ? const Text(
                        "•••••••",
                        key: ValueKey("hidden"),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      )
                    : AnimatedBuilder(
                        key: const ValueKey("visible"),
                        animation: _controller,
                        builder: (context, child) {
                          final formatted = NumberFormat(
                            "#,##0",
                          ).format(_balanceAnimation.value);

                          return Text(
                            "₦$formatted",
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          );
                        },
                      ),
              ),

              const SizedBox(height: 3),

              // Reserved food funds are already recorded in the user's wallet
              // transaction list. Read the same wallet document used by the
              // balance/history UI so this does not depend on client access to
              // the private foodOrders collection.
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: FirebaseAuth.instance.currentUser == null
                    ? null
                    : FirebaseFirestore.instance
                          .collection("wallets")
                          .doc(FirebaseAuth.instance.currentUser!.uid)
                          .snapshots(),
                builder: (context, snapshot) {
                  final rawTransactions = snapshot.data
                      ?.data()?['transactions'];
                  final txList = rawTransactions is List
                      ? rawTransactions.whereType<Map>().toList()
                      : <Map>[];
                  final seenOrders = <String>{};
                  var reserved = 0.0;

                  for (final raw in txList) {
                    final tx = Map<String, dynamic>.from(raw);
                    final category = (tx['category'] ?? tx['type'] ?? '')
                        .toString()
                        .toLowerCase();
                    if (category != 'food_order' && category != 'marketplace_order') continue;

                    final status = (tx['status'] ?? '')
                        .toString()
                        .toLowerCase();
                    final paymentStatus = (tx['paymentStatus'] ?? '')
                        .toString()
                        .toLowerCase();
                    final orderStatus =
                        (tx['orderStatus'] ?? tx['foodOrderStatus'] ?? '')
                            .toString()
                            .toLowerCase();
                    final isReserved =
                        status == 'reserved' || paymentStatus == 'reserved';
                    // Only funds that are still genuinely reserved count.
                    // Cancelled orders must never remain in the locked total,
                    // even if an old transaction has a stale paymentStatus.
                    if (!isReserved ||
                        status == 'completed' ||
                        status == 'cancelled' ||
                        status == 'refunded' ||
                        status == 'failed' ||
                        orderStatus == 'cancelled' ||
                        orderStatus == 'delivered' ||
                        paymentStatus == 'captured' ||
                        paymentStatus == 'refunded' ||
                        paymentStatus == 'cancelled' ||
                        paymentStatus == 'failed') {
                      continue;
                    }

                    final orderKey =
                        (tx['reference'] ?? tx['orderId'] ?? tx['id'] ?? '')
                            .toString();
                    if (orderKey.isNotEmpty && !seenOrders.add(orderKey)) {
                      continue;
                    }
                    final value = tx['amount'];
                    final amount = value is num
                        ? value.toDouble()
                        : double.tryParse(value?.toString() ?? '') ?? 0;
                    if (amount > 0) reserved += amount;
                  }

                  if (reserved <= 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.lock_rounded,
                          color: Colors.white.withOpacity(0.58),
                          size: 13,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          ' ${_isHidden ? "••••••" : "₦${NumberFormat("#,##0.00").format(reserved)}"}',
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.62),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),

              const SizedBox(height: 16),

              // BUTTONS
              Row(
                children: [
                  _walletButton(
                    label: "Deposit",
                    icon: Icons.add,
                    color: const Color(0xFF4FC3F7),
                    onTap: () => _handleDeposit(context),
                  ),
                  const SizedBox(width: 12),
                  _walletButton(
                    label: "Withdraw",
                    icon: Icons.arrow_upward,
                    color: Colors.white70,
                    onTap: () => Navigator.pushNamed(context, "/transfer"),
                  ),
                  const SizedBox(width: 12),
                  _walletButton(
                    label: "History",
                    icon: Icons.receipt_long,
                    color: Colors.white70,
                    onTap: () => Navigator.pushNamed(context, "/transactions"),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ⭐ UPDATED BUTTON: uses onTap instead of route
  Widget _walletButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    final isMobile = MediaQuery.of(context).size.width < 600;

    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withOpacity(0.12)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!isMobile) ...[
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
