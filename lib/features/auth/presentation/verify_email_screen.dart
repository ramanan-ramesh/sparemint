import 'package:flutter/material.dart';

import '../../../shared/widgets/components.dart';
import '../domain/auth_service.dart';
import 'auth_layout.dart';
import 'auth_screen.dart';

/// Shown to a signed-in user whose email is not verified yet. Nothing else
/// opens until it is.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key, required this.auth, required this.user});

  final AuthService auth;
  final AuthUser user;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  bool _busy = false;
  String? _message;
  bool _isError = false;

  Future<void> _run(
    Future<String?> Function() action, {
    bool isError = false,
  }) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final message = await action();
      if (mounted) {
        setState(() {
          _message = message;
          _isError = isError;
        });
      }
    } on AuthFailure catch (failure) {
      if (mounted) {
        setState(() {
          _message = failure.message;
          _isError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _check() => _run(() async {
    final verified = await widget.auth.refreshVerification();
    return verified
        ? null
        : 'Your email is not verified yet. Open the link we sent, then try '
              'again.';
  }, isError: true);

  void _resend() => _run(() async {
    await widget.auth.sendVerificationEmail();
    return 'Sent. Check your inbox and spam folder.';
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AuthLayout(
      subtitle: 'Confirm your email to continue',
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.mark_email_unread_outlined,
                size: 40,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                'Verify your email',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'We sent a verification link to ${widget.user.email}. Open '
                'it, then come back here. Your data stays locked until the '
                'address is confirmed.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              if (_message != null) AuthMessage(_message!, isError: _isError),
              const SizedBox(height: 16),
              BusyButton(
                key: AuthKeys.verifiedCheck,
                label: 'I have verified my email',
                busy: _busy,
                onPressed: _check,
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: AuthKeys.resendVerification,
                onPressed: _busy ? null : _resend,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Resend verification email'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: AuthKeys.useAnotherAccount,
          onPressed: _busy ? null : widget.auth.signOut,
          child: const Text('Use a different account'),
        ),
      ],
    );
  }
}
