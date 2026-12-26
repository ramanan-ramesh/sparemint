import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/features/events/domain/financial_aggregate.dart';
import 'package:sparemint/features/ingestion/presentation/category_picker.dart';
import 'package:sparemint/features/ingestion/presentation/review_screen.dart';
import 'package:sparemint/shared/widgets/components.dart';

import '../support/test_store.dart';

Future<AppServices> newServices() async => AppServices(
  store: await openTestStore(),
  clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
  localOffset: Duration.zero,
);

Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// Scrolls the review inbox until [target] is built and visible.
Future<void> scrollReviewTo(WidgetTester tester, Finder target) =>
    tester.scrollUntilVisible(
      target,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ReviewScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );

/// The inbox card of the waiting transaction titled [title].
Finder pendingCard(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(AppCard));

Future<AppServices> pumpSample(WidgetTester tester) async {
  final services = await newServices();
  await tester.runAsync(() => SampleData.load(services));
  await tester.pumpWidget(SparemintApp(services: services));
  await tester.pumpAndSettle();
  return services;
}

void main() {
  testWidgets('an empty app shows the four destinations and a welcome', (
    tester,
  ) async {
    await tester.pumpWidget(SparemintApp(services: await newServices()));
    await tester.pumpAndSettle();

    for (final label in ['Home', 'Review', 'Insights', 'Accounts']) {
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.text('Welcome to Sparemint'), findsOneWidget);
    expect(find.byTooltip('Income and settings'), findsOneWidget);

    await openTab(tester, 'Review');
    expect(find.text('Nothing to categorise'), findsOneWidget);
    await openTab(tester, 'Accounts');
    expect(find.text('Add bank account'), findsOneWidget);
  });

  testWidgets('every destination renders the sample data', (tester) async {
    await pumpSample(tester);

    expect(find.text('Spent in December 2026'), findsOneWidget);
    expect(find.text('3 transactions to categorise'), findsOneWidget);
    expect(find.text('Where it went this month'), findsOneWidget);
    for (final gone in ['Income', 'Savings rate', 'Where you stand', 'Goals']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }

    await openTab(tester, 'Review');
    expect(find.text('To categorise (3)'), findsOneWidget);
    expect(find.text('Priya S'), findsOneWidget);
    await scrollReviewTo(tester, find.text('Cash withdrawal'));
    expect(find.text('Count as Cash spending'), findsOneWidget);

    await openTab(tester, 'Insights');
    expect(find.text('Monthly'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Where it went'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .last,
    );

    await openTab(tester, 'Accounts');
    expect(find.text('HDFC Bank'), findsOneWidget);
    expect(find.text('XXXXXX1234'), findsOneWidget);
    for (final gone in ['Net position', 'Owed on cards', 'BALANCE', 'OWED']) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
  });

  testWidgets('choosing a category counts a waiting item and clears it', (
    tester,
  ) async {
    final services = await pumpSample(tester);
    await openTab(tester, 'Review');

    final card = pendingCard('Priya S');
    final field = find.descendant(
      of: find.descendant(of: card, matching: find.byType(CategorySearchField)),
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: card, matching: find.text('Split across categories')),
      findsOneWidget,
    );
    await tester.enterText(field, 'groc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();

    expect(find.text('Priya S'), findsNothing);
    final inbox = await tester.runAsync(services.review.inbox);
    expect(inbox!.pending, hasLength(2));
    expect(
      inbox.recent.where(
        (activity) =>
            !activity.autoApplied && activity.categoryId == 'groceries',
      ),
      hasLength(1),
    );
  });

  testWidgets('a waiting item can be tagged along with a category', (
    tester,
  ) async {
    final services = await pumpSample(tester);
    await openTab(tester, 'Review');

    final card = pendingCard('Priya S');
    final tile = find.descendant(
      of: card,
      matching: find.text('Tag along with a category'),
    );
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('Main category'), findsOneWidget);

    // Tapping the open tile closes it again.
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('Main category'), findsNothing);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add tags'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Tags'), 'Europe,');
    await tester.pumpAndSettle();
    expect(find.text('Europe'), findsOneWidget);

    final main = find.descendant(
      of: find.descendant(of: card, matching: find.byType(CategorySearchField)),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(main, 'groc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries').last);
    await tester.pumpAndSettle();
    final count = find.textContaining('Count with 1 tag');
    await tester.ensureVisible(count);
    await tester.pumpAndSettle();
    await tester.tap(count);
    await tester.pumpAndSettle();

    final inbox = await tester.runAsync(services.review.inbox);
    expect(
      inbox!.recent.where(
        (activity) =>
            activity.categoryId == 'groceries' &&
            activity.tags.contains('Europe'),
      ),
      hasLength(1),
    );
  });

  testWidgets('a waiting item can be skipped, once or for good', (
    tester,
  ) async {
    final services = await pumpSample(tester);
    final before = await tester.runAsync(
      () => services.aggregates.month('2026-12', 'INR'),
    );
    await openTab(tester, 'Review');

    final skip = find.descendant(
      of: pendingCard('Priya S'),
      matching: find.text('Skip'),
    );
    await tester.ensureVisible(skip);
    await tester.pumpAndSettle();
    await tester.tap(skip);
    await tester.pumpAndSettle();

    expect(find.text('Priya S'), findsNothing);
    expect(find.text('Skipped Priya S'), findsOneWidget);
    await tester.tap(find.text('Always skip'));
    await tester.pumpAndSettle();

    final rules = await tester.runAsync(services.ingestion.ruleBook);
    expect(rules!.rules.where((rule) => rule.skip), hasLength(1));
    final after = await tester.runAsync(
      () => services.aggregates.month('2026-12', 'INR'),
    );
    expect(after!.metrics, before!.metrics, reason: 'nothing was counted');
  });

  testWidgets('the edit form corrects an item before counting it', (
    tester,
  ) async {
    final services = await pumpSample(tester);
    await openTab(tester, 'Review');

    final edit = find.descendant(
      of: pendingCard('Priya S'),
      matching: find.text('Edit'),
    );
    await tester.ensureVisible(edit);
    await tester.pumpAndSettle();
    await tester.tap(edit);
    await tester.pumpAndSettle();

    expect(find.text('Remember for Priya S'), findsOneWidget);
    expect(find.text('What was this?'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount'),
      '12000',
    );
    await tester.drag(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a category'),
      findsOneWidget,
      reason: 'the category is what counts it',
    );

    final category = find.descendant(
      of: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(CategorySearchField),
      ),
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(category);
    await tester.pumpAndSettle();
    await tester.enterText(category, 'rent');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rent & housing').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    final remember = find.text('Remember for Priya S');
    await tester.ensureVisible(remember);
    await tester.tap(remember);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final month = await tester.runAsync(
      () => services.aggregates.month('2026-12', 'INR'),
    );
    expect(
      month!.metric('${Metrics.expenseCategoryPrefix}rent'),
      2200000 + 1200000,
      reason: 'the corrected amount, on top of the rent already counted',
    );
    final rules = await tester.runAsync(services.ingestion.ruleBook);
    expect(
      rules!.rules.where((rule) => rule.pattern == 'PRIYAS').single.categoryId,
      'rent',
    );
  });

  testWidgets('an expense is added by hand and can be taken out again', (
    tester,
  ) async {
    final services = await newServices();
    await tester.pumpWidget(SparemintApp(services: services));
    await tester.pumpAndSettle();
    await openTab(tester, 'Review');

    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Amount'), '250');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Where'),
      'Tea stall',
    );
    await tester.ensureVisible(find.text('Add'));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    Future<int> spent() async => (await tester.runAsync(
      () => services.aggregates.month('2026-12', 'INR'),
    ))!.expense;
    expect(find.text('Recently categorised'), findsOneWidget);
    expect(find.text('Nothing is waiting for a category.'), findsOneWidget);
    expect(await spent(), 25000);

    await tester.tap(find.text('Tea stall'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Do not count this'));
    await tester.tap(find.text('Do not count this'));
    await tester.pumpAndSettle();

    expect(find.text('Recently categorised'), findsNothing);
    expect(await spent(), 0);
  });

  testWidgets('profile shows salary history and privacy principles', (
    tester,
  ) async {
    await pumpSample(tester);

    await tester.tap(find.byTooltip('Income and settings'));
    await tester.pumpAndSettle();
    expect(find.text('Salary history'), findsOneWidget);
    expect(find.textContaining('+11.8% vs previous'), findsOneWidget);
    expect(find.text('Sources'), findsOneWidget);
  });
}
