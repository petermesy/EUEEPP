import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_theme.dart';
import '../../models/payment_info.dart';

class PaymentPendingScreen extends StatefulWidget {
  const PaymentPendingScreen({
    super.key,
    required this.payment,
    required this.onReturnToLogin,
    required this.onRefreshStatus,
  });

  final PaymentInfo payment;
  final VoidCallback onReturnToLogin;
  final Future<PaymentInfo> Function() onRefreshStatus;

  @override
  State<PaymentPendingScreen> createState() => _PaymentPendingScreenState();
}

class _PaymentPendingScreenState extends State<PaymentPendingScreen> {
  late PaymentInfo _payment = widget.payment;
  String? _error;
  bool _refreshing = false;

  @override
  void didUpdateWidget(covariant PaymentPendingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.payment, widget.payment)) {
      _payment = widget.payment;
    }
  }

  Future<void> _openTelegram(BuildContext context) async {
    final reference = _payment.reference;
    if (reference == null) return;
    final uri = Uri.https(
      't.me',
      '/${_payment.botUsername}',
      {'start': reference},
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not open Telegram. Search for @${_payment.botUsername}.',
          ),
        ),
      );
    }
  }

  Future<void> _copyAccount(BuildContext context, String account) async {
    await Clipboard.setData(ClipboardData(text: account));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Account number copied.')),
    );
  }

  Future<void> _refreshStatus() async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _error = null;
    });
    try {
      final payment = await widget.onRefreshStatus();
      if (mounted) setState(() => _payment = payment);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error.toString().replaceFirst(RegExp(r'^Exception: '), ''),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final waitingForReview = _payment.receiptPendingReview;
    final verifying = _payment.verificationInProgress;
    final approved = _payment.approved;
    final canSubmit = _payment.status == 'AWAITING_RECEIPT';
    final title = approved
        ? 'Payment confirmed'
        : verifying
            ? 'Verifying your payment'
            : waitingForReview
                ? 'Payment submitted'
                : 'Upgrade to Full Access';
    final explanation = approved
        ? 'Your payment is confirmed. Your full access is now active.'
        : verifying
            ? 'Verify.et is checking your payment. Your account will unlock if the payment is confirmed.'
            : waitingForReview
                ? 'Your screenshot is with our admin team. We will verify it with Verify.et and approve your access manually. Your free account remains available while you wait.'
                : 'Pay ${_payment.amountEtb} ETB to unlock the full question and textbook libraries and extended AI Tutor access. Then send a clear payment screenshot to our Telegram bot. Our team will check the transaction reference with Verify.et.';

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        color: AppTheme.green.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        approved
                            ? Icons.check_circle_outline_rounded
                            : verifying || waitingForReview
                                ? Icons.hourglass_top_rounded
                                : Icons.account_balance_wallet_outlined,
                        color: AppTheme.green,
                        size: 38,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          color: AppTheme.ink,
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    explanation,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: AppTheme.muted,
                          height: 1.5,
                        ),
                  ),
                  if (canSubmit) ...[
                    const SizedBox(height: 24),
                    _PaymentAccountCard(
                      label: 'Commercial Bank of Ethiopia',
                      account: '1000351603977',
                      onCopy: () => _copyAccount(context, '1000351603977'),
                    ),
                    const SizedBox(height: 12),
                    _PaymentAccountCard(
                      label: 'Telebirr',
                      account: '0974268517',
                      onCopy: () => _copyAccount(context, '0974268517'),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'Send your payment screenshot',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _openTelegram(context),
                      icon: const Icon(Icons.send_rounded),
                      label:
                          Text('Send screenshot to @${_payment.botUsername}'),
                    ),
                    Text(
                      'This opens a private chat linked to your account. Send a clear screenshot there. Our admins will receive it and check its transaction reference with Verify.et.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppTheme.muted,
                            height: 1.4,
                          ),
                    ),
                  ],
                  if (verifying || waitingForReview) ...[
                    const SizedBox(height: 18),
                    Center(
                      child: Chip(
                        avatar: const Icon(Icons.pending_outlined, size: 18),
                        label: Text(
                          verifying
                              ? 'Automatic verification is in progress'
                              : 'Waiting for administrator review',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _refreshing ? null : _refreshStatus,
                      icon: _refreshing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                      label: const Text('Check payment status'),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: const Color(0xFF9B3D25),
                            height: 1.4,
                          ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  OutlinedButton(
                    onPressed: widget.onReturnToLogin,
                    child: const Text('Return to learning'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaymentAccountCard extends StatelessWidget {
  const _PaymentAccountCard({
    required this.label,
    required this.account,
    required this.onCopy,
  });

  final String label;
  final String account;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        title: Text(label),
        subtitle: Text(
          account,
          style: const TextStyle(
            color: AppTheme.ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
        trailing: IconButton(
          tooltip: 'Copy account number',
          onPressed: onCopy,
          icon: const Icon(Icons.copy_rounded),
        ),
      ),
    );
  }
}
