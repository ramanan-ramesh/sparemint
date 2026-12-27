import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../features/accounts/presentation/accounts_cubit.dart';
import '../features/accounts/presentation/accounts_screen.dart';
import '../features/auth/domain/auth_service.dart';
import '../features/auth/presentation/auth_gate.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/ingestion/application/sms_auto_importer.dart';
import '../features/ingestion/presentation/review_cubit.dart';
import '../features/ingestion/presentation/review_screen.dart';
import '../features/insights/presentation/insights_cubit.dart';
import '../features/insights/presentation/insights_screen.dart';
import '../features/profile/presentation/profile_screen.dart';
import 'app_services.dart';

ThemeData _theme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF1FA67A),
    brightness: brightness,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

MaterialApp _materialApp(Widget home) => MaterialApp(
  title: 'Sparemint',
  debugShowCheckedModeBanner: false,
  theme: _theme(Brightness.light),
  darkTheme: _theme(Brightness.dark),
  home: home,
);

/// Root widget of the shipped app: sign-in first, then the signed-in user's
/// own data. [openSession] builds the services for a user.
class SparemintRoot extends StatelessWidget {
  const SparemintRoot({
    super.key,
    required this.auth,
    required this.openSession,
  });

  final AuthService auth;
  final SessionOpener openSession;

  @override
  Widget build(BuildContext context) => AuthGate(
    auth: auth,
    openSession: openSession,
    frame: _materialApp,
    builder: (context, services) =>
        _SessionScope(services: services, auth: auth),
  );
}

/// The signed-in app for already-opened [services]. [auth] is optional; the
/// account section of the profile appears only when it is given.
class SparemintApp extends StatelessWidget {
  const SparemintApp({super.key, required this.services, this.auth});

  final AppServices services;
  final AuthService? auth;

  @override
  Widget build(BuildContext context) =>
      _SessionScope(services: services, auth: auth);
}

/// Services and the read models of the four destinations live above the
/// navigator, so pushed detail screens share them.
class _SessionScope extends StatelessWidget {
  const _SessionScope({required this.services, this.auth});

  final AppServices services;
  final AuthService? auth;

  @override
  Widget build(BuildContext context) => MultiRepositoryProvider(
    providers: [
      RepositoryProvider<AppServices>.value(value: services),
      RepositoryProvider<AuthService?>.value(value: auth),
    ],
    child: MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => HomeCubit(services)),
        BlocProvider(create: (_) => ReviewCubit(services)),
        BlocProvider(create: (_) => InsightsCubit(services)),
        BlocProvider(create: (_) => AccountsCubit(services)),
      ],
      child: _materialApp(const AppShell()),
    ),
  );
}

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// The four primary destinations: Home, Review, Insights, Accounts. A
/// bottom bar on phones, a rail on wide windows.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  static const List<_Destination> _destinations = [
    _Destination('Home', Icons.home_outlined, Icons.home_rounded),
    _Destination('Review', Icons.inbox_outlined, Icons.inbox_rounded),
    _Destination('Insights', Icons.insights_outlined, Icons.insights_rounded),
    _Destination(
      'Accounts',
      Icons.account_balance_wallet_outlined,
      Icons.account_balance_wallet_rounded,
    ),
  ];

  int _index = 0;
  SmsAutoImporter? _sms;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sms = context.read<AppServices>().smsImporter;
    unawaited(_enableSms());
  }

  Future<void> _enableSms() async {
    final sms = _sms;
    if (sms == null) return;
    final services = context.read<AppServices>();
    await sms.enable();
    // What waits may be settled by accounts, cards or rules added since.
    unawaited(services.recheckReview());
    if (!mounted || !await sms.needsHistoryChoice() || !mounted) return;
    final window = await showDialog<Duration>(
      context: context,
      barrierDismissible: false,
      builder: (context) => SimpleDialog(
        title: const Text('Import existing messages?'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text(
              'How far back should Sparemint look for bank and card '
              'messages? New messages are always picked up.',
            ),
          ),
          for (final (label, days) in const [
            ('Last 7 days', 7),
            ('Last 30 days', 30),
            ('Last 90 days', 90),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, Duration(days: days)),
              child: Text(label),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, Duration.zero),
            child: const Text('Only new messages'),
          ),
        ],
      ),
    );
    await sms.chooseHistory(window ?? Duration.zero);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final sms = _sms;
    if (state == AppLifecycleState.resumed && sms != null) {
      unawaited(sms.syncNow());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final sms = _sms;
    if (sms != null) unawaited(sms.dispose());
    super.dispose();
  }

  void _select(int index) => setState(() => _index = index);

  Widget _icon(_Destination destination, int index, int openReviews) {
    final icon = Icon(
      index == _index ? destination.selectedIcon : destination.icon,
    );
    return index == 1 && openReviews > 0
        ? Badge(label: Text('$openReviews'), child: icon)
        : icon;
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final openReviews = context.select<ReviewCubit, int>(
      (cubit) => cubit.state.data?.inbox.openCount ?? 0,
    );
    final body = IndexedStack(
      index: _index,
      children: [
        HomeScreen(onNavigate: _select),
        const ReviewScreen(),
        const InsightsScreen(),
        const AccountsScreen(),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _index == 0 ? 'Sparemint' : _destinations[_index].label,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Income and settings',
            icon: const Icon(Icons.person_outline_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProfileScreen()),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _index,
                  onDestinationSelected: _select,
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final (index, destination) in _destinations.indexed)
                      NavigationRailDestination(
                        icon: _icon(destination, index, openReviews),
                        label: Text(destination.label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      // Insights arranges itself in columns and uses the
                      // width; the other destinations are single columns.
                      constraints: BoxConstraints(
                        maxWidth: _index == 2 ? 1600 : 720,
                      ),
                      child: body,
                    ),
                  ),
                ),
              ],
            )
          : body,

      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _select,
              destinations: [
                for (final (index, destination) in _destinations.indexed)
                  NavigationDestination(
                    icon: _icon(destination, index, openReviews),
                    label: destination.label,
                  ),
              ],
            ),
    );
  }
}
