import 'package:flutter/material.dart';

import '../pages/dashboard_page.dart';
import '../pages/food_merchant_admin_page.dart';
import '../pages/giftcard_trades_page.dart';
import '../pages/kyc_admin_page.dart';
import '../pages/marketplace_admin_page.dart';

class AdminLayout extends StatefulWidget {
  final Widget child;

  const AdminLayout({super.key, required this.child});

  @override
  State<AdminLayout> createState() => _AdminLayoutState();
}

class _AdminLayoutState extends State<AdminLayout> {
  int selectedIndex = 0;

  late final List<Widget> pages = [
    const DashboardPage(),
    const GiftCardTradesPage(),
    const Placeholder(),
    const Placeholder(),
    const Placeholder(),
    const KycAdminPage(),
    const FoodMerchantAdminPage(),
    const MarketplaceAdminPage(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          Container(
            width: 240,
            color: Colors.blue.shade900,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 28, 16, 24),
                    child: Text(
                      'GiftPay Admin',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          _menuItem('Dashboard', Icons.dashboard, 0),
                          _menuItem('Gift Card Trades', Icons.card_giftcard, 1),
                          _menuItem('Rates', Icons.price_change, 2),
                          _menuItem('Users', Icons.people, 3),
                          _menuItem('Transactions', Icons.receipt_long, 4),
                          _menuItem('KYC Verification', Icons.verified_user, 5),
                          _menuItem('Merchant Applications', Icons.storefront, 6),
                          const Divider(color: Colors.white24, height: 24),
                          _menuItem('Marketplace', Icons.store_mall_directory, 7),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Container(
              color: const Color(0xFFF5F7FB),
              child: IndexedStack(
                index: selectedIndex,
                children: pages,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _menuItem(String title, IconData icon, int index) {
    final active = selectedIndex == index;
    return InkWell(
      onTap: () => setState(() => selectedIndex = index),
      child: Container(
        width: double.infinity,
        color: active ? Colors.blue.shade700 : Colors.transparent,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        child: Row(
          children: [
            Icon(icon, color: Colors.white70),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
