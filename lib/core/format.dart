import 'package:intl/intl.dart';

final _inr = NumberFormat.decimalPattern('en_IN');

String formatPrice(num? n) {
  final v = n ?? 0;
  return '₹${_inr.format(v == v.roundToDouble() ? v.round() : v)}';
}

int discountPct(double price, double mrp) => mrp > price ? (((mrp - price) / mrp) * 100).round() : 0;

/// Product images are full Supabase Storage URLs.
String imageUrl(String? path) => (path != null && path.startsWith('http')) ? path : '';

String formatDate(DateTime d) => DateFormat('d MMM y').format(d.toLocal());
String formatDateTime(DateTime d) => DateFormat('d MMM, h:mm a').format(d.toLocal());

String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String shortId(String id) => '#${id.length > 8 ? id.substring(id.length - 8).toUpperCase() : id.toUpperCase()}';
