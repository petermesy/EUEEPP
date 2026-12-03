import 'package:flutter/material.dart';

import '../../config/app_theme.dart';

class ApprovalPendingScreen extends StatelessWidget {
  const ApprovalPendingScreen({
    super.key,
    required this.onReturnToLogin,
  });

  final VoidCallback onReturnToLogin;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: AppTheme.green.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.pending_actions_rounded,
                    color: AppTheme.green,
                    size: 38,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Account awaiting approval',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Your email is verified. An administrator will review your account before you can sign in.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 28),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: onReturnToLogin,
                    child: const Text('Return to sign in'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
