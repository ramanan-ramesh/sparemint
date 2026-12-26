import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/core/money.dart';

/// Everything a user would notice if persisted state were lost or read
/// back differently after a restart.
Future<Map<String, Object?>> fingerprintOf(AppServices services) async {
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
        '${account.label}:${account.kind.name}:${account.isActive}',
    ],
    'cards': [
      for (final card in await services.accounts.cards())
        '${card.label}:${card.isActive}',
    ],
    'months': [
      for (final month in months)
        (month.metrics.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
            .toString(),
    ],
    'holdings': [
      for (final holding in portfolio.holdings)
        '${holding.name}:${holding.units}:${holding.costBasisMinor}:'
            '${holding.currentValueMinor}:${holding.dividendsCashMinor}',
    ],
    'pending': [
      for (final item in inbox.pending)
        '${item.merchantName}:${item.suggestedCategoryId}:${item.amountMinor}',
    ],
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
