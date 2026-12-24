import 'package:flutter/material.dart';

/// Shows a route as a bottom-up sheet (used for the product page), while keeping normal URLs
/// like /product/ID so context.push() and deep links work unchanged.
class SheetPage<T> extends Page<T> {
  final Widget child;
  const SheetPage({required this.child, super.key, super.name, super.arguments});

  @override
  Route<T> createRoute(BuildContext context) => ModalBottomSheetRoute<T>(
    settings: this,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    modalBarrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (_) => child,
  );
}
