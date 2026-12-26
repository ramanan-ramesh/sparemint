import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/widgets/components.dart';
import '../domain/auth_service.dart';
import 'auth_layout.dart';

/// Keys tests use to drive the sign-in screens.
abstract final class AuthKeys {
  static const signInTab = Key('auth_sign_in_tab');
  static const registerTab = Key('auth_register_tab');
  static const emailField = Key('auth_email_field');
  static const passwordField = Key('auth_password_field');
  static const submit = Key('auth_submit_button');
  static const forgotPassword = Key('auth_forgot_password_button');
  static const google = Key('auth_google_button');
  static const verifiedCheck = Key('auth_verified_check_button');
  static const resendVerification = Key('auth_resend_verification_button');
  static const useAnotherAccount = Key('auth_use_another_account_button');
}

/// Sign in or register with email and password, or continue with Google.
/// Shown whenever nobody is signed in.
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.auth});

  final AuthService auth;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(_onTabChanged);
  bool _hidePassword = true;
  bool _busy = false;
  String? _emailError;
  String? _passwordError;
  String? _error;
  String? _notice;

  bool get _registering => _tabs.index == 1;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_tabs.indexIsChanging) return;
    setState(_clearMessages);
    _formKey.currentState?.reset();
  }

  void _clearMessages() {
    _emailError = null;
    _passwordError = null;
    _error = null;
    _notice = null;
  }

  Future<void> _run(Future<void> Function() action, {String? notice}) async {
    setState(() {
      _busy = true;
      _clearMessages();
    });
    try {
      await action();
      if (mounted) setState(() => _notice = notice);
    } on AuthFailure catch (failure) {
      if (!mounted || failure.kind == AuthFailureKind.cancelled) return;
      setState(() {
        switch (failure.field) {
          case AuthField.email:
            _emailError = failure.message;
          case AuthField.password:
            _passwordError = failure.message;
          case null:
            _error = failure.message;
        }
        if (failure.kind == AuthFailureKind.linkRequired) {
          _tabs.index = 0;
          _email.text = widget.auth.pendingLinkEmail ?? _email.text;
          _password.clear();
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final email = _email.text;
    final password = _password.text;
    unawaited(
      _run(
        () => _registering
            ? widget.auth.register(email, password)
            : widget.auth.signInWithEmail(email, password),
      ),
    );
  }

  void _resetPassword() {
    final email = _email.text.trim();
    if (checkEmail(email) != null) {
      setState(() {
        _clearMessages();
        _emailError = 'Enter your email to receive a reset link';
      });
      return;
    }
    unawaited(
      _run(
        () => widget.auth.sendPasswordReset(email),
        notice: 'If an account exists for $email, a reset link is on its way.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AuthLayout(
      subtitle: 'Your private money companion',
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TabBar(
                controller: _tabs,
                tabs: const [
                  Tab(key: AuthKeys.signInTab, text: 'Sign in'),
                  Tab(key: AuthKeys.registerTab, text: 'Register'),
                ],
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          key: AuthKeys.emailField,
                          controller: _email,
                          readOnly: _busy,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          textInputAction: TextInputAction.next,
                          onChanged: (_) {
                            if (_emailError != null) {
                              setState(() => _emailError = null);
                            }
                          },
                          decoration: InputDecoration(
                            labelText: 'Email',
                            prefixIcon: const Icon(Icons.mail_outline_rounded),
                            errorText: _emailError,
                            errorMaxLines: 3,
                          ),
                          validator: (value) => checkEmail(value ?? ''),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          key: AuthKeys.passwordField,
                          controller: _password,
                          readOnly: _busy,
                          obscureText: _hidePassword,
                          autofillHints: [
                            _registering
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _submit(),
                          onChanged: (_) {
                            if (_passwordError != null) {
                              setState(() => _passwordError = null);
                            }
                          },
                          decoration: InputDecoration(
                            labelText: 'Password',
                            prefixIcon: const Icon(Icons.lock_outline),
                            helperText: _registering
                                ? PasswordPolicy.description
                                : null,
                            helperMaxLines: 2,
                            errorText: _passwordError,
                            errorMaxLines: 3,
                            suffixIcon: IconButton(
                              tooltip: _hidePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              icon: Icon(
                                _hidePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                              onPressed: () => setState(
                                () => _hidePassword = !_hidePassword,
                              ),
                            ),
                          ),
                          validator: (value) => _registering
                              ? PasswordPolicy.check(value ?? '')
                              : (value ?? '').isEmpty
                              ? 'Enter your password'
                              : null,
                        ),
                        if (_error != null) AuthMessage(_error!, isError: true),
                        if (_notice != null) AuthMessage(_notice!),
                        const SizedBox(height: 16),
                        BusyButton(
                          key: AuthKeys.submit,
                          label: _registering ? 'Create account' : 'Sign in',
                          busy: _busy,
                          onPressed: _submit,
                        ),
                        if (_registering)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              'We will email you a link to confirm the '
                              'address before you start.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          TextButton(
                            key: AuthKeys.forgotPassword,
                            onPressed: _busy ? null : _resetPassword,
                            child: const Text('Forgot password?'),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (widget.auth.googleAvailable) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              const Expanded(child: Divider()),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'or',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            key: AuthKeys.google,
            onPressed: _busy ? null : () => _run(widget.auth.signInWithGoogle),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            icon: const Icon(Icons.g_mobiledata_rounded, size: 28),
            label: const Text('Continue with Google'),
          ),
        ],
      ],
    );
  }
}
