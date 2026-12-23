import 'package:flutter/material.dart';

import '../../../shared/widgets/components.dart';
import '../domain/auth_service.dart';

/// Who is signed in, which sign-in methods the account has, and the actions
/// that add a method (merging it into this account) or sign out.
class AccountSection extends StatelessWidget {
  const AccountSection({super.key, required this.auth});

  final AuthService auth;

  @override
  Widget build(BuildContext context) => StreamBuilder<AuthUser?>(
    stream: auth.changes,
    initialData: auth.current,
    builder: (context, snapshot) {
      final user = snapshot.data;
      if (user == null) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader('Account'),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                      child: Icon(
                        user.isAnonymous
                            ? Icons.person_outline_rounded
                            : Icons.person_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(user.label, style: theme.textTheme.titleSmall),
                          if (user.email != null && user.email != user.label)
                            Text(
                              user.email!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    if (user.isAnonymous)
                      StatusChip('Not secured', scheme.error),
                    if (user.methods.contains(AuthMethod.password))
                      StatusChip('Email and password', scheme.primary),
                    if (user.methods.contains(AuthMethod.google))
                      StatusChip('Google', scheme.primary),
                  ],
                ),
                if (user.isAnonymous) ...[
                  const SizedBox(height: 8),
                  Text(
                    'This account has no sign-in method. Add one so you can '
                    'get back to your data on another device or after '
                    'signing out.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (!user.methods.contains(AuthMethod.password))
                      OutlinedButton.icon(
                        onPressed: () => _addEmail(context, user),
                        icon: const Icon(Icons.mail_outline_rounded),
                        label: Text(
                          user.email == null
                              ? 'Add email and password'
                              : 'Add a password',
                        ),
                      ),
                    if (!user.methods.contains(AuthMethod.google) &&
                        auth.googleAvailable)
                      OutlinedButton.icon(
                        onPressed: () => _run(
                          context,
                          auth.linkGoogle,
                          success: 'Google added to your account',
                        ),
                        icon: const Icon(Icons.g_mobiledata_rounded, size: 24),
                        label: const Text('Link Google'),
                      ),
                    TextButton.icon(
                      onPressed: () => _signOut(context, user),
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text('Sign out'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  static Future<void> _run(
    BuildContext context,
    Future<void> Function() action, {
    required String success,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(success)));
    } on AuthFailure catch (failure) {
      if (failure.kind != AuthFailureKind.cancelled) {
        messenger.showSnackBar(SnackBar(content: Text(failure.message)));
      }
    }
  }

  Future<void> _addEmail(BuildContext context, AuthUser user) async {
    final credentials = await showDialog<(String, String)>(
      context: context,
      builder: (context) => _EmailDialog(existingEmail: user.email),
    );
    if (credentials == null || !context.mounted) return;
    await _run(
      context,
      () => auth.linkEmail(credentials.$1, credentials.$2),
      success: user.email == null
          ? 'Added. Check your inbox to verify the email.'
          : 'Password added to your account',
    );
  }

  Future<void> _signOut(BuildContext context, AuthUser user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          user.isAnonymous
              ? 'This account has no sign-in method. Signing out means you '
                    'cannot get back to its data. Add email or Google first '
                    'to keep it.'
              : 'Your data stays in your account and is there when you sign '
                    'back in.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    // The profile is a pushed route; leave it before the gate swaps screens.
    Navigator.of(context).popUntil((route) => route.isFirst);
    await auth.signOut();
  }
}

class _EmailDialog extends StatefulWidget {
  const _EmailDialog({this.existingEmail});

  final String? existingEmail;

  @override
  State<_EmailDialog> createState() => _EmailDialogState();
}

class _EmailDialogState extends State<_EmailDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.existingEmail);
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      Navigator.of(context).pop((_email.text, _password.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.existingEmail == null
          ? 'Add email and password'
          : 'Add a password',
    ),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _email,
            readOnly: widget.existingEmail != null,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
            validator: (value) => checkEmail(value ?? ''),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
              helperText: PasswordPolicy.description,
              helperMaxLines: 2,
            ),
            onFieldSubmitted: (_) => _submit(),
            validator: (value) => PasswordPolicy.check(value ?? ''),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}
