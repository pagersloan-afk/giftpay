import 'package:intl/intl.dart';

/// Formats marketplace amounts with an explicit NGN prefix and grouped digits.
/// Examples: NGN23,489 and NGN23,489.50.
String formatMarketplaceNgn(dynamic value) {
  final amount = value is num
      ? value.toDouble()
      : double.tryParse(value?.toString().replaceAll(',', '').trim() ?? '') ?? 0;
  return 'NGN${NumberFormat('#,##0.##', 'en_NG').format(amount)}';
}
