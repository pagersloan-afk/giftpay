import 'package:flutter/material.dart';
import 'package:utilityhub/core/widgets/responsive/responsive_content_width.dart';

/// Centers crypto-module content and uses the same desktop width curve as GiftPay.
/// On small screens the content stays full-width with modest side gutters.
class CryptoResponsiveContent extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const CryptoResponsiveContent({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
  });

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final targetWidth = screenWidth >= 750
        ? ResponsiveContentWidth.widthFor(screenWidth)
        : screenWidth;

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: targetWidth),
        child: SizedBox(
          width: targetWidth,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
