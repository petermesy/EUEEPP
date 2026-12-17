import 'package:campus_eats/models/payment_info.dart';
import 'package:campus_eats/screens/auth/payment_pending_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows payment accounts and Telegram receipt action', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PaymentPendingScreen(
          payment: PaymentInfo(
            status: 'AWAITING_RECEIPT',
            amountEtb: 200,
            botUsername: 'EUEEPP_bot',
            reference: 'payment-reference',
          ),
          onReturnToLogin: _noop,
          onRefreshStatus: _refreshStatus,
        ),
      ),
    );

    expect(find.textContaining('200 ETB'), findsOneWidget);
    expect(find.text('1000351603977'), findsOneWidget);
    expect(find.text('0974268517'), findsOneWidget);
    expect(find.text('Send screenshot to @EUEEPP_bot'), findsOneWidget);
    expect(find.text('Verify payment'), findsNothing);
    expect(find.text('CBE receipt ID'), findsNothing);
    expect(find.text('Send your payment screenshot'), findsOneWidget);
  });

  testWidgets('shows approval status without another receipt action', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PaymentPendingScreen(
          payment: PaymentInfo(
            status: 'PENDING_REVIEW',
            amountEtb: 200,
            botUsername: 'EUEEPP_bot',
          ),
          onReturnToLogin: _noop,
          onRefreshStatus: _refreshStatus,
        ),
      ),
    );

    expect(find.text('Payment submitted'), findsOneWidget);
    expect(find.text('Waiting for administrator review'), findsOneWidget);
    expect(find.text('Send screenshot to @EUEEPP_bot'), findsNothing);
    expect(find.text('Return to learning'), findsOneWidget);
  });
}

void _noop() {}

Future<PaymentInfo> _refreshStatus() async => const PaymentInfo(
      status: 'PENDING_REVIEW',
      amountEtb: 200,
      botUsername: 'EUEEPP_bot',
    );
