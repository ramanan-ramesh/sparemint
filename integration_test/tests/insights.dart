import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/core/storage/document_store.dart';
import 'package:sparemint/features/insights/domain/analytics_filter.dart';
import 'package:sparemint/features/insights/domain/insight_view.dart';

import '../helpers/app_harness.dart';
import '../helpers/firebase_emulator_helper.dart';

/// Insights against Firestore: the analytics are the same after a reload,
/// a correction made on screen moves an expense between scopes, and a saved
/// view comes back from the server.
void insightsTests() {
  group('Insights', () {
    late FirebaseFirestore firestore;
    late Collections collections;

    Future<AppServices> open() async => AppServices(
      store: await DocumentStore.open(
        firestore,
        collections.all,
        marker: collections.commitMarker,
      ),
      userId: collections.userId,
      clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
      localOffset: Duration.zero,
    );

    Future<void> openInsights(WidgetTester tester, AppServices services) async {
      await tester.pumpWidget(SparemintApp(services: services));
      await settle(tester);
      await tester.tap(find.byIcon(Icons.insights_outlined));
      await settle(tester);
    }

    Finder section(String label) => find.descendant(
      of: find.byType(SegmentedButton<InsightsSection>),
      matching: find.text(label),
    );

    setUp(() async {
      firestore = FirebaseEmulatorHelper.firestore;
      final user =
          (await FirebaseEmulatorHelper.auth.signInAnonymously()).user!;
      collections = Collections(user.uid);
    });

    testWidgets('analytics and a saved view survive a reload', (tester) async {
      final first = await open();
      await SampleData.load(first);
      const everyday = AnalyticsFilter();
      final overview = await first.analytics.overview(everyday);
      final trip = await first.analytics.tagAnalytics(everyday, 'tokyo trip');
      expect(trip.totalExpense, 8360000);
      expect(
        overview.categoryBreakdown.any((entry) => entry.categoryId == 'travel'),
        isFalse,
        reason: 'the tagged trip is not part of everyday spending',
      );

      await openInsights(tester, first);
      // A wide window also shows these labels in the filter panel.
      expect(find.text('Untagged spending'), findsWidgets);
      await tester.tap(section('Tags'));
      await settle(tester);
      await tester.tap(find.text('Tokyo trip').last);
      await settle(tester);
      expect(find.text('Tag: Tokyo trip'), findsOneWidget);

      await tester.tap(find.byTooltip('Saved views'));
      await settle(tester);
      await tester.tap(find.text('Save current view'));
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(TextField, 'Name of the view'),
        'Tokyo',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await settle(tester);
      await first.store.flush();

      final second = await open();
      expect(await second.analytics.overview(everyday), overview);
      expect(
        (await second.analytics.tagAnalytics(
          everyday,
          'tokyo trip',
        )).categoryBreakdown,
        trip.categoryBreakdown,
      );
      final saved = (await second.savedViews.views()).single;
      expect(saved.name, 'Tokyo');
      expect(saved.view.section, InsightsSection.tags);
      expect(saved.view.selectedTagId, 'tokyo trip');

      await openInsights(tester, second);
      await tester.tap(find.byTooltip('Saved views'));
      await settle(tester);
      await tester.tap(find.text('Tokyo'));
      await settle(tester);
      expect(find.text('Tag: Tokyo trip'), findsOneWidget);
      expect(find.text('Categories of Tokyo trip'), findsOneWidget);
    });

    testWidgets('retagging on screen moves an expense between scopes', (
      tester,
    ) async {
      final services = await open();
      await SampleData.load(services);
      const everyday = AnalyticsFilter();
      final before = (await services.analytics.overview(everyday)).summary;

      await openInsights(tester, services);
      await tester.tap(section('Tags'));
      await settle(tester);
      await tester.tap(find.text('Tokyo trip').last);
      await settle(tester);

      // Removing the tag from the hotel puts it back into everyday spending.
      await tester.ensureVisible(find.text('Shinjuku Hotel'));
      await tester.tap(find.text('Shinjuku Hotel'));
      await settle(tester);
      final remove = find.byTooltip('Remove tag Tokyo trip').last;
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await settle(tester);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await settle(tester);
      await services.store.flush();

      final reloaded = await open();
      final after = (await reloaded.analytics.overview(everyday)).summary;
      expect(after.netExpense, before.netExpense + 1840000);
      expect(
        (await reloaded.analytics.tagAnalytics(
          everyday,
          'tokyo trip',
        )).totalExpense,
        8360000 - 1840000,
      );
      expect((await reloaded.auditor.verify()).mismatches, isEmpty);
    });
  });
}
