import 'dart:async';

import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfwebcheckoutpayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpaymentgateway/cfpaymentgatewayservice.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfsession/cfsession.dart';
import 'package:flutter_cashfree_pg_sdk/api/cftheme/cftheme.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfenums.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfexceptions.dart';

import 'api_client.dart';

/// [refunded]: the order had already been cancelled (e.g. it expired) when the payment came in, so it is refunded.
enum PaymentOutcome { paid, cancelled, refunded }

/// Pays one of our orders online with Cashfree:
/// cashfree-create-order (Edge Function) -> Cashfree checkout (UPI, cards, netbanking) -> cashfree-verify.
/// The server-side verification is the source of truth; whatever the checkout screen reports, we ask Cashfree.
Future<PaymentOutcome> payForOrder(String orderId) async {
  final data = await api.fn('cashfree-create-order', {'orderId': orderId});
  if (data['paid'] == true) return PaymentOutcome.paid;

  final closed = Completer<void>();
  final gateway = CFPaymentGatewayService();
  gateway.setCallback((_) => closed.isCompleted ? null : closed.complete(), (_, _) => closed.isCompleted ? null : closed.complete());

  try {
    final session = CFSessionBuilder()
        .setEnvironment(data['environment'] == 'production' ? CFEnvironment.PRODUCTION : CFEnvironment.SANDBOX)
        .setOrderId(data['cfOrderId'] as String)
        .setPaymentSessionId(data['paymentSessionId'] as String)
        .build();
    final theme = CFThemeBuilder()
        .setNavigationBarBackgroundColorColor('#008A45')
        .setNavigationBarTextColor('#FFFFFF')
        .setButtonBackgroundColor('#111814')
        .setButtonTextColor('#FFFFFF')
        .setPrimaryTextColor('#111814')
        .setSecondaryTextColor('#6B7B6B')
        .setBackgroundColor('#FFFFFF')
        .build();
    gateway.doPayment(CFWebCheckoutPaymentBuilder().setSession(session).setTheme(theme).build());
  } on CFException catch (e) {
    throw ApiException('Could not open payment: ${e.message}');
  }

  await closed.future;
  final result = await api.fn('cashfree-verify', {'orderId': orderId});
  if (result['paid'] == true) return PaymentOutcome.paid;
  return result['refunded'] == true ? PaymentOutcome.refunded : PaymentOutcome.cancelled;
}
