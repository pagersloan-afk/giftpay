import 'package:flutter/material.dart';
import 'notification_center.dart';
import 'package:utilityhub/features/food/marketplace_customer_orders_screen.dart';
import 'package:utilityhub/features/food/marketplace_screen.dart';
import 'package:utilityhub/features/food/marketplace_seller_screen.dart';

Future<void> openAppNotification(BuildContext context, AppNotification notification) async {
  await NotificationCenter.I.markRead(notification.id);
  if (!context.mounted) return;

  final data = notification.data;
  final targetType = (data['targetType'] ?? '').toString();
  final orderId = (data['orderId'] ?? '').toString().trim();
  final checkoutId = (data['checkoutId'] ?? '').toString().trim();

  if (targetType == 'marketplace_seller_order' && orderId.isNotEmpty) {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MarketplaceSellerScreen(
          initialOrderId: orderId,
          initialStorefrontId: (data['storefrontId'] ?? '').toString(),
        ),
      ),
    );
    return;
  }

  if (targetType == 'marketplace_customer_order') {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MarketplaceCustomerOrdersScreen(
          checkoutId: checkoutId.isNotEmpty ? checkoutId : null,
        ),
      ),
    );
    return;
  }

  // Backward compatibility for older marketplace notifications that were
  // created before navigation metadata was added.
  if (notification.category == 'marketplace') {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const MarketplaceScreen()),
    );
    return;
  }

  await Navigator.of(context).pushNamed('/home');
}
