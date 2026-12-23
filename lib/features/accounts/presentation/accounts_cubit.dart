import '../../../core/money.dart';
import '../../../shared/widgets/store_cubit.dart';
import '../../goals/domain/financial_goal.dart';
import '../../goals/domain/goal_funding_records.dart';
import '../../investments/application/investment_service.dart';
import '../../investments/domain/investment_holding.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';

/// Currencies offered when creating accounts, cards, holdings and goals.
const Map<String, String> supportedCurrencies = {
  'INR': 'Indian rupee (₹)',
  'USD': r'US dollar ($)',
  'EUR': 'Euro (€)',
  'GBP': 'Pound sterling (£)',
};

class AccountsData {
  AccountsData({
    required this.accounts,
    required this.cards,
    required this.statements,
    required this.portfolio,
    required this.nowUtc,
  });

  final List<BankAccount> accounts;
  final List<CreditCard> cards;
  final List<CreditCardStatement> statements;
  final PortfolioSummary portfolio;
  final DateTime nowUtc;

  /// The currency most of the user's instruments are in.
  String get primaryCurrency {
    final counts = <String, int>{};
    for (final currency in [
      ...accounts.map((account) => account.currency),
      ...cards.map((card) => card.currency),
      ...portfolio.holdings.map((holding) => holding.currency),
    ]) {
      counts[currency] = (counts[currency] ?? 0) + 1;
    }
    if (counts.isEmpty) return Money.defaultCurrency;
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;
  }

  /// Balances that are unknown, or of inactive accounts, are left out.
  int cashMinor(String currency) => accounts
      .where((account) => account.currency == currency)
      .where((account) => account.countsInTotals)
      .fold(0, (sum, account) => sum + account.balanceMinor);

  int outstandingMinor(String currency) => cards
      .where((card) => card.currency == currency)
      .where((card) => card.countsInTotals)
      .fold(0, (sum, card) => sum + card.outstandingMinor);

  /// Whether a total for [currency] misses an instrument whose balance the
  /// user has not provided yet.
  bool hasUnknownBalance(String currency) =>
      accounts.any(
        (account) =>
            account.currency == currency &&
            account.isActive &&
            !account.hasKnownBalance,
      ) ||
      cards.any(
        (card) =>
            card.currency == currency && card.isActive && !card.hasKnownBalance,
      );

  int investedValueMinor(String currency) =>
      portfolio.byCurrency[currency]?.valueMinor ?? 0;

  /// Cash plus investments minus what is owed on cards.
  int netMinor(String currency) =>
      cashMinor(currency) +
      investedValueMinor(currency) -
      outstandingMinor(currency);

  /// The statement of [cardId] that most needs attention: the oldest
  /// unpaid one, or the latest when all are settled.
  CreditCardStatement? statementOf(String cardId) {
    final own = statements
        .where((statement) => statement.creditCardId == cardId)
        .toList();
    if (own.isEmpty) return null;
    return own.where((statement) => !statement.isSettled).firstOrNull ??
        own.last;
  }
}

class AccountsCubit extends StoreCubit<AccountsData> {
  AccountsCubit(super.services);

  @override
  Future<AccountsData> load() async => AccountsData(
    accounts: await services.accounts.accounts(),
    cards: await services.accounts.cards(),
    statements: await services.accounts.statements(),
    portfolio: await services.investments.portfolio(),
    nowUtc: services.clock.nowUtc(),
  );
}

class HoldingLink {
  const HoldingLink(this.allocation, this.ownerName, this.valueMinor);

  final GoalAllocation allocation;
  final String ownerName;
  final int valueMinor;

  String get share => allocation.basis == AllocationBasis.percentage
      ? '${_trim(allocation.value)}%'
      : '${_trim(allocation.value)} units';

  static String _trim(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(3);
}

class HoldingData {
  const HoldingData({
    required this.holding,
    required this.valuations,
    required this.dividends,
    required this.links,
    required this.accounts,
  });

  final InvestmentHolding? holding;
  final List<InvestmentValuation> valuations;
  final List<InvestmentDividend> dividends;
  final List<HoldingLink> links;
  final List<BankAccount> accounts;
}

class HoldingCubit extends StoreCubit<HoldingData> {
  HoldingCubit(super.services, this.holdingId);

  final String holdingId;

  @override
  Future<HoldingData> load() async {
    final holding = await services.investmentRepository.holding(holdingId);
    final goals = {
      for (final FinancialGoal goal in await services.goalRepository.goals())
        goal.id: goal.name,
    };
    final savings = {
      for (final pot in await services.goalRepository.savings())
        pot.id: pot.name,
    };
    return HoldingData(
      holding: holding,
      valuations: await services.investmentRepository.valuations(
        holdingId: holdingId,
      ),
      dividends: await services.investmentRepository.dividends(
        holdingId: holdingId,
      ),
      links: [
        for (final allocation in await services.goalRepository.allocations(
          holdingId: holdingId,
        ))
          HoldingLink(
            allocation,
            (allocation.owner.type == FundingOwnerType.goal
                    ? goals[allocation.owner.id]
                    : savings[allocation.owner.id]) ??
                'Removed',
            holding == null
                ? 0
                : (holding.currentValueMinor *
                          allocation.fractionOf(holding.units))
                      .round(),
          ),
      ],
      accounts: await services.accounts.accounts(),
    );
  }
}
