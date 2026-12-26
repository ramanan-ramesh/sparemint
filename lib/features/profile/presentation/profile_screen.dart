import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/app_services.dart';
import '../../../app/sample_data.dart';
import '../../../core/money.dart';
import '../../../shared/widgets/components.dart';
import '../../../shared/widgets/form_sheet.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../../shared/widgets/visuals.dart';
import '../../accounts/presentation/accounts_cubit.dart';
import '../../auth/domain/auth_service.dart';
import '../../auth/presentation/account_section.dart';
import '../../ingestion/domain/categories.dart';
import '../../ingestion/domain/merchant_rules.dart';
import '../../ingestion/domain/source_checkpoint.dart';
import '../../insights/domain/salary.dart';

class ProfileData {
  const ProfileData({
    required this.salary,
    required this.checkpoints,
    required this.rules,
    required this.canLoadSample,
  });

  final List<SalaryStep> salary;
  final List<SourceCheckpoint> checkpoints;
  final List<CategoryRule> rules;
  final bool canLoadSample;
}

class ProfileCubit extends StoreCubit<ProfileData> {
  ProfileCubit(super.services);

  @override
  Future<ProfileData> load() async => ProfileData(
    salary: await services.salary.history(),
    checkpoints: await services.ingestion.checkpoints(),
    rules: (await services.ingestion.ruleBook()).rules,
    canLoadSample: (await services.accounts.accounts()).isEmpty,
  );
}

/// Income and settings, reachable from every destination without taking
/// a place in the primary navigation.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (context) => ProfileCubit(context.read<AppServices>()),
    child: Scaffold(
      appBar: AppBar(title: const Text('Income and settings')),
      body: LoadView<ProfileCubit, ProfileData>(
        builder: (context, data) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          final services = context.read<AppServices>();
          final auth = context.read<AuthService?>();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (auth != null) AccountSection(auth: auth),
              SectionHeader(
                'Salary history',
                trailing: TextButton.icon(
                  onPressed: () => _addRevision(context),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add revision'),
                ),
              ),
              if (data.salary.isEmpty)
                Text(
                  'Record your salary and each revision to see how it '
                  'develops next to your spending.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else
                AppCard(
                  child: Column(
                    children: [
                      for (final step in data.salary.reversed)
                        DetailRow(
                          formatDate(
                            step.revision.effectiveFrom,
                            Duration.zero,
                          ),
                          Money.format(
                            step.revision.monthlyAmountMinor,
                            step.revision.currency,
                          ),
                          hint: [
                            if (step.revision.employer.isNotEmpty)
                              step.revision.employer,
                            if (step.changePercent != null)
                              '${step.changePercent! >= 0 ? '+' : ''}'
                                  '${step.changePercent!.toStringAsFixed(1)}% '
                                  'vs previous',
                            if (step.revision.note.isNotEmpty)
                              step.revision.note,
                          ].join(' · '),
                        ),
                      const Divider(),
                      Text(
                        'Revisions are a permanent record. A change is added '
                        'as a new revision; earlier ones are never edited.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              const SectionHeader('Sources'),
              if (data.checkpoints.isEmpty)
                Text(
                  'Nothing has been imported yet. Paste messages or import a '
                  'statement from the Review tab.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              for (final checkpoint in data.checkpoints)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _sourceLabel(checkpoint),
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            StatusChip(
                              switch (checkpoint.syncStatus) {
                                SyncStatus.succeeded => 'Up to date',
                                SyncStatus.failed => 'Failed',
                                SyncStatus.syncing => 'Syncing',
                                SyncStatus.idle => 'Idle',
                              },
                              checkpoint.syncStatus == SyncStatus.failed
                                  ? scheme.error
                                  : const Color(0xFF2E7D32),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (checkpoint.lastSuccessfulSyncAt != null)
                              'Last import '
                                  '${formatDate(checkpoint.lastSuccessfulSyncAt!, services.localOffset)}',
                            'resumes by ${_cursorLabel(checkpoint.cursorType)}',
                          ].join(' · '),
                          style: theme.textTheme.bodySmall,
                        ),
                        if (checkpoint.lastError != null)
                          Text(
                            checkpoint.lastError!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              const SectionHeader('Your categorisation rules'),
              if (data.rules.isEmpty)
                Text(
                  'When you categorise an item in Review with "Remember" '
                  'on, or always skip a payee, the rule appears here.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else
                AppCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: [
                      for (final rule in data.rules.reversed)
                        ListTile(
                          dense: true,
                          title: Text(rule.description),
                          subtitle: Text(
                            rule.skip
                                ? 'Always skipped'
                                : Categories.label(rule.categoryId),
                          ),
                          trailing: IconButton(
                            tooltip: 'Delete rule',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => runAction(
                              context,
                              () => services.ingestion.deleteRule(rule.id),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              const SectionHeader('How your data is handled'),
              const AppCard(
                child: Column(
                  children: [
                    _Principle(
                      Icons.sell_rounded,
                      'Only spending that has a category is counted. Nothing '
                      'tracks what your accounts hold or what your cards owe.',
                    ),
                    _Principle(
                      Icons.rule_rounded,
                      'Every category and insight comes from explicit rules '
                      'and arithmetic. No AI is involved.',
                    ),
                    _Principle(
                      Icons.visibility_off_rounded,
                      'Messages are read in memory. Their text, OTPs and full '
                      'descriptions are never stored.',
                    ),
                    _Principle(
                      Icons.summarize_rounded,
                      'There is no transaction list. Sparemint keeps daily and '
                      'monthly totals plus a compact index that prevents '
                      'double counting.',
                    ),
                    _Principle(
                      Icons.cloud_sync_rounded,
                      'Your data is kept in your private Firebase space and '
                      'works offline.',
                    ),
                  ],
                ),
              ),
              const SectionHeader('Consistency check'),
              Text(
                'Recomputes every daily and monthly total from the compact '
                'event index and compares it with the stored totals.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => _checkTotals(context),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Check totals'),
                ),
              ),
              if (data.canLoadSample) ...[
                const SectionHeader('Explore'),
                OutlinedButton.icon(
                  onPressed: () => runAction(
                    context,
                    () => SampleData.load(services),
                    success: 'Sample data loaded',
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Load sample data'),
                ),
              ],
            ],
          );
        },
      ),
    ),
  );

  static String _sourceLabel(SourceCheckpoint checkpoint) =>
      switch (checkpoint.sourceType) {
        SourceType.gmail => 'Gmail · ${checkpoint.providerAccountId}',
        SourceType.imap => 'Mailbox · ${checkpoint.providerAccountId}',
        SourceType.sms => 'SMS',
        SourceType.androidNotification => 'Notifications',
        SourceType.statementImport => 'Statement import',
        SourceType.manual => 'Pasted messages',
      };

  static String _cursorLabel(CursorType type) => switch (type) {
    CursorType.providerHistoryId => 'provider history cursor',
    CursorType.imapUid => 'mailbox UID',
    CursorType.timestampNativeId => 'time and message id',
    CursorType.notificationEventId => 'last notification id',
    CursorType.fileFingerprint => 'file fingerprint',
  };

  static Future<void> _checkTotals(BuildContext context) async {
    final services = context.read<AppServices>();
    final report = await services.auditor.verify();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          report.isConsistent ? 'Totals are consistent' : 'Differences found',
        ),
        content: SingleChildScrollView(
          child: Text(
            report.isConsistent
                ? '${report.eventsChecked} events were recomputed and every '
                      'daily and monthly total matches.'
                : '${report.mismatches.length} totals differ from what the '
                      '${report.eventsChecked} indexed events add up to:\n\n'
                      '${report.mismatches.take(10).join('\n')}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  static Future<void> _addRevision(BuildContext context) async {
    final services = context.read<AppServices>();
    final values = await showFormSheet(
      context,
      title: 'Add salary revision',
      fields: [
        DateSpec(
          'from',
          'Effective from',
          required: true,
          initial: services.localNow,
        ),
        const AmountSpec(
          'amount',
          'Monthly salary',
          currency: Money.defaultCurrency,
          showSymbol: false,
        ),
        const ChoiceSpec<String>(
          'currency',
          'Currency',
          required: true,
          initial: Money.defaultCurrency,
          options: supportedCurrencies,
        ),
        const TextSpec('employer', 'Employer'),
        const TextSpec('note', 'Note'),
      ],
    );
    if (values == null || !context.mounted) return;
    await runAction(
      context,
      () => services.salary.addRevision(
        effectiveFrom: values['from']! as DateTime,
        monthlyAmountMinor: values['amount']! as int,
        currency: values['currency']! as String,
        employer: values['employer'] as String? ?? '',
        note: values['note'] as String? ?? '',
      ),
      success: 'Revision added',
    );
  }
}

class _Principle extends StatelessWidget {
  const _Principle(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
