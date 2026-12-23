import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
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

void main() {
  testWidgets('an empty app shows the five destinations and a welcome', (
    tester,
  ) async {
    await tester.pumpWidget(SparemintApp(services: await newServices()));
    await tester.pumpAndSettle();

    for (final label in ['Home', 'Review', 'Goals', 'Insights', 'Accounts']) {
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    expect(find.text('Welcome to Sparemint'), findsOneWidget);
    expect(find.byTooltip('Income and settings'), findsOneWidget);

    await openTab(tester, 'Review');
    expect(find.text('All caught up'), findsOneWidget);
    await openTab(tester, 'Goals');
    expect(find.text('No goals yet'), findsOneWidget);
  });

  testWidgets('every destination renders the sample data', (tester) async {
    final services = await newServices();
    await tester.runAsync(() => SampleData.load(services));
    await tester.pumpWidget(SparemintApp(services: services));
    await tester.pumpAndSettle();

    expect(find.text('Spent in December 2026'), findsOneWidget);
    expect(find.text('5 items are waiting for your review'), findsOneWidget);

    await openTab(tester, 'Review');
    expect(find.text('To review (4)'), findsOneWidget);
    expect(find.text('Someone'), findsOneWidget);
    await scrollReviewTo(tester, find.text('Green Leaf Organics'));

    await openTab(tester, 'Goals');
    expect(find.text('Funded towards goals'), findsOneWidget);
    expect(find.text('Japan trip'), findsWidgets);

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
    expect(find.text('Net position'), findsOneWidget);
    expect(find.text('HDFC Bank'), findsOneWidget);
    expect(find.text('XXXXXX1234'), findsOneWidget);
  });

  testWidgets('categorising a pending item removes it from the inbox', (
    tester,
  ) async {
    final services = await newServices();
    await tester.runAsync(() => SampleData.load(services));
    await tester.pumpWidget(SparemintApp(services: services));
    await tester.pumpAndSettle();
    await openTab(tester, 'Review');
    expect(find.text('To review (4)'), findsOneWidget);

    await scrollReviewTo(tester, find.text('Priya S'));
    final card = find.ancestor(
      of: find.text('Priya S'),
      matching: find.byType(AppCard),
    );
    final picker = find.descendant(
      of: card,
      matching: find.byType(CategorySearchField),
    );
    final field = find.descendant(
      of: picker,
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: card, matching: find.byType(ActionChip)),
      findsNothing,
    );
    expect(
      find.descendant(of: card, matching: find.text('Split across categories')),
      findsOneWidget,
    );
    await tester.enterText(field, 'groc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();

    final inbox = await tester.runAsync(services.review.inbox);
    expect(inbox!.pending, hasLength(3));
    expect(
      inbox.recent.where(
        (activity) =>
            !activity.autoApplied && activity.categoryId == 'groceries',
      ),
      hasLength(1),
    );
  });

  testWidgets('profile shows salary history and privacy principles', (
    tester,
  ) async {
    final services = await newServices();
    await tester.runAsync(() => SampleData.load(services));
    await tester.pumpWidget(SparemintApp(services: services));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Income and settings'));
    await tester.pumpAndSettle();
    expect(find.text('Salary history'), findsOneWidget);
    expect(find.textContaining('+11.8% vs previous'), findsOneWidget);
    expect(find.text('Sources'), findsOneWidget);
  });
  testWidgets('a goal can be created and funded through the forms', (
    tester,
  ) async {
    final services = await newServices();
    await tester.pumpWidget(SparemintApp(services: services));
    await tester.pumpAndSettle();
    await openTab(tester, 'Goals');

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Bike');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Target budget'),
      '50,000',
    );
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Bike'), findsOneWidget);
    expect(find.text('Planning'), findsOneWidget);

    await tester.tap(find.text('Bike'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Contribute'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount'),
      '5000',
    );
    await tester.ensureVisible(find.text('Add'));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(find.text('10%'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    final goal = (await tester.runAsync(services.goals.overview))!.goals.single;
    expect(goal.goal.targetMinor, 5000000);
    expect(goal.funding.fundingValueMinor, 500000);
    final month = await tester.runAsync(
      () => services.aggregates.month('2026-12', 'INR'),
    );
    expect(month!.expense, 0, reason: 'a contribution is not spending');
  });
}
