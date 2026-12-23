import 'package:flutter/material.dart';

import '../../../app/app_services.dart';
import '../domain/auth_service.dart';
import 'auth_screen.dart';
import 'verify_email_screen.dart';

typedef SessionOpener = Future<AppServices> Function(AuthUser user);
typedef SessionBuilder =
    Widget Function(BuildContext context, AppServices services);

/// Shows the sign-in screen until someone is signed in, the verification
/// screen until their email is verified, then opens that user's data and
/// hands it to [builder]. Signing out or switching user tears the session
/// down, so nothing from one account is visible to the next.
/// [frame] wraps the screens the gate shows itself (sign-in, loading, errors)
/// in an app; [builder] supplies its own.
class AuthGate extends StatelessWidget {
  const AuthGate({
    super.key,
    required this.auth,
    required this.openSession,
    required this.builder,
    required this.frame,
  });

  final AuthService auth;
  final SessionOpener openSession;
  final SessionBuilder builder;
  final Widget Function(Widget home) frame;

  @override
  Widget build(BuildContext context) => StreamBuilder<AuthUser?>(
    stream: auth.changes,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) {
        return frame(const _Loading());
      }
      final user = snapshot.data;
      if (user == null) return frame(AuthScreen(auth: auth));
      if (user.needsVerification) {
        return frame(VerifyEmailScreen(auth: auth, user: user));
      }
      return _Session(
        key: ValueKey(user.uid),
        user: user,
        auth: auth,
        openSession: openSession,
        builder: builder,
        frame: frame,
      );
    },
  );
}

class _Session extends StatefulWidget {
  const _Session({
    super.key,
    required this.user,
    required this.auth,
    required this.openSession,
    required this.builder,
    required this.frame,
  });

  final AuthUser user;
  final AuthService auth;
  final SessionOpener openSession;
  final SessionBuilder builder;
  final Widget Function(Widget home) frame;

  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> {
  late Future<AppServices> _services = widget.openSession(widget.user);

  void _retry() => setState(() => _services = widget.openSession(widget.user));

  @override
  Widget build(BuildContext context) => FutureBuilder<AppServices>(
    future: _services,
    builder: (context, snapshot) {
      if (snapshot.hasData) return widget.builder(context, snapshot.data!);
      if (snapshot.hasError) {
        return widget.frame(
          Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Your data could not be opened.'),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _retry, child: const Text('Retry')),
                    TextButton(
                      onPressed: widget.auth.signOut,
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
      return widget.frame(const _Loading());
    },
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
