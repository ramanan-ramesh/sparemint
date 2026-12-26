import '../../../shared/widgets/store_cubit.dart';
import '../../investments/application/investment_service.dart';
import '../../investments/domain/investment_holding.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';

/// Currencies offered when creating accounts, cards and holdings.
const Map<String, String> supportedCurrencies = {
  'INR': 'Indian rupee (₹)',
  'USD': r'US dollar ($)',
  'EUR': 'Euro (€)',
  'GBP': 'Pound sterling (£)',
};

class AccountsData {
  const AccountsData({
    required this.accounts,
    required this.cards,
    required this.portfolio,
  });

  final List<BankAccount> accounts;
  final List<CreditCard> cards;
  final PortfolioSummary portfolio;
}

class AccountsCubit extends StoreCubit<AccountsData> {
  AccountsCubit(super.services);

  @override
  Future<AccountsData> load() async => AccountsData(
    accounts: await services.accounts.accounts(),
    cards: await services.accounts.cards(),
    portfolio: await services.investments.portfolio(),
  );
}

class HoldingData {
  const HoldingData({
    required this.holding,
    required this.valuations,
    required this.dividends,
  });

  final InvestmentHolding? holding;
  final List<InvestmentValuation> valuations;
  final List<InvestmentDividend> dividends;
}

class HoldingCubit extends StoreCubit<HoldingData> {
  HoldingCubit(super.services, this.holdingId);

  final String holdingId;

  @override
  Future<HoldingData> load() async => HoldingData(
    holding: await services.investmentRepository.holding(holdingId),
    valuations: await services.investmentRepository.valuations(
      holdingId: holdingId,
    ),
    dividends: await services.investmentRepository.dividends(
      holdingId: holdingId,
    ),
  );
}
