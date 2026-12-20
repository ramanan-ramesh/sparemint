import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../features/accounts/presentation/accounts_cubit.dart';
import '../features/accounts/presentation/accounts_screen.dart';
import '../features/goals/presentation/goals_cubit.dart';
import '../features/goals/presentation/goals_screen.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/ingestion/presentation/review_cubit.dart';
import '../features/ingestion/presentation/review_screen.dart';
import '../features/insights/presentation/insights_screen.dart';
import '../features/profile/presentation/profile_screen.dart';
import 'app_services.dart';

/// Root widget. Services and the read models of the five destinations live
/// above the navigator, so pushed detail screens share them.
class SparemintApp extends StatelessWidget {
  const SparemintApp({super.key, required this.services});

  final AppServices services;

  static const Color _seed = Color(0xFF1FA67A);

  static ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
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
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => RepositoryProvider.value(
    value: services,
    child: MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => HomeCubit(services)),
        BlocProvider(create: (_) => ReviewCubit(services)),
        BlocProvider(create: (_) => GoalsCubit(services)),
        BlocProvider(create: (_) => InsightsCubit(services)),
        BlocProvider(create: (_) => AccountsCubit(services)),
      ],
      child: MaterialApp(
        title: 'Sparemint',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const AppShell(),
      ),
    ),
  );
}

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// The five primary destinations: Home, Review, Goals, Insights, Accounts.
/// A bottom bar on phones, a rail on wide windows.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  static const List<_Destination> _destinations = [
    _Destination('Home', Icons.home_outlined, Icons.home_rounded),
    _Destination('Review', Icons.inbox_outlined, Icons.inbox_rounded),
    _Destination('Goals', Icons.flag_outlined, Icons.flag_rounded),
    _Destination('Insights', Icons.insights_outlined, Icons.insights_rounded),
    _Destination(
      'Accounts',
      Icons.account_balance_wallet_outlined,
      Icons.account_balance_wallet_rounded,
    ),
  ];

  int _index = 0;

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
        const GoalsScreen(),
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
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: body,
                    ),
                  ),
                ),
              ],
            )
          : body,
      floatingActionButton: _index == 2
          ? FloatingActionButton.extended(
              onPressed: () => FundingActions.editGoal(context),
              icon: const Icon(Icons.add),
              label: const Text('New goal'),
            )
          : null,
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
