import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/app/sample_data.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/money.dart';
import 'package:sparemint/core/storage/journaled_document_store.dart';
import 'package:sparemint/core/storage/key_value_backend.dart';

/// Everything a user would notice if persisted state were lost or read
/// back differently after a restart.
Future<Map<String, Object?>> fingerprintOf(AppServices services) async {
  final overview = await services.goals.overview();
  final inbox = await services.review.inbox();
  final portfolio = await services.investments.portfolio();
  final months = await services.aggregates.months([
    '2026-09',
    '2026-10',
    '2026-11',
    '2026-12',
  ], Money.defaultCurrency);
  return {
    'accounts': [
      for (final account in await services.accounts.accounts())
        '${account.label}=${account.balanceMinor}',
    ],
    'cards': [
      for (final card in await services.accounts.cards())
        '${card.label}=${card.outstandingMinor}',
    ],
    'statements': [
      for (final statement in await services.accounts.statements())
        '${statement.id}=${statement.paidMinor}/${statement.totalDueMinor}',
    ],
    'months': [for (final month in months) month.metrics.toString()],
    'goals': [
      for (final goal in overview.goals)
        '${goal.goal.name}:${goal.status.name}:'
            '${goal.funding.fundingValueMinor}:${goal.funding.spentMinor}:'
            '${goal.projection.shortfallMinor}:${goal.budget.plannedMinor}',
    ],
    'savings': [
      for (final pot in overview.savings)
        '${pot.allocation.name}=${pot.balanceMinor}',
    ],
    'holdings': [
      for (final holding in portfolio.holdings)
        '${holding.name}:${holding.units}:${holding.costBasisMinor}:'
            '${holding.currentValueMinor}:${holding.dividendsCashMinor}',
    ],
    'pending': [
      for (final item in inbox.pending)
        '${item.merchantName}:${item.reason.name}:${item.amountMinor}',
    ],
    'failures': [for (final failure in inbox.failures) failure.reason],
    'recent': inbox.recent.length,
    'salary': [
      for (final step in await services.salary.history())
        '${step.revision.monthlyAmountMinor}:${step.changePercent}',
    ],
    'rules': (await services.ingestion.ruleBook()).rules.length,
    'checkpoints': [
      for (final checkpoint in await services.ingestion.checkpoints())
        '${checkpoint.id}:${checkpoint.syncStatus.name}:'
            '${checkpoint.cursorValue}:${checkpoint.lastProcessedNativeId}',
    ],
    'insights': [
      for (final insight in await services.insights.insights('INR'))
        insight.message,
    ],
  };
}

void main() {
  test('the whole app state survives a restart unchanged', () async {
    final backend = MemoryKeyValueBackend();
    AppServices open(JournaledDocumentStore store) => AppServices(
      store: store,
      clock: FixedClock(DateTime.utc(2026, 12, 20, 10)),
      localOffset: Duration.zero,
    );

    final first = open(await JournaledDocumentStore.open(backend));
    await SampleData.load(first);
    final before = await fingerprintOf(first);

    final second = open(await JournaledDocumentStore.open(backend));
    expect(await fingerprintOf(second), before);
    expect(backend.values.containsKey('sparemint/journal'), isFalse);

    final audit = await second.auditor.verify();
    expect(audit.mismatches, isEmpty);
    expect(audit.eventsChecked, greaterThan(60));

    final persisted = backend.values.values.join();
    expect(persisted.contains('482913'), isFalse, reason: 'OTP');
    expect(persisted.contains('Do not share'), isFalse, reason: 'message text');
    expect(persisted.contains('Contact your branch'), isFalse);
  });
}
