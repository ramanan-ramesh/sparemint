import '../features/accounts/domain/bank_account.dart';
import '../features/accounts/domain/credit_card.dart';
import '../features/goals/domain/financial_goal.dart';
import '../features/goals/domain/goal_funding_records.dart';
import '../features/ingestion/data/push_message_source.dart';
import '../features/ingestion/domain/merchant_rules.dart';
import '../features/ingestion/domain/message_source.dart';
import '../features/ingestion/domain/source_checkpoint.dart';
import '../features/investments/domain/investment_holding.dart';
import 'app_services.dart';

/// Fills an empty app with four months of plausible activity so that every
/// screen can be explored. Bank and card activity is fed through the real
/// ingestion pipeline as messages; nothing bypasses the accounting rules.
class SampleData {
  const SampleData._();

  static Future<void> load(AppServices services) async {
    if ((await services.accounts.accounts()).isNotEmpty) {
      throw StateError('Sample data can only be loaded into an empty app.');
    }
    final now = services.clock.nowUtc();
    final today = services.localNow;

    /// The instant of a local calendar day [monthsAgo] months back, or null
    /// when that moment has not happened yet.
    DateTime? at(int monthsAgo, int day, [int hour = 12]) {
      final instant = DateTime.utc(
        today.year,
        today.month - monthsAgo,
        day,
        hour,
      ).subtract(services.localOffset);
      return instant.isAfter(now) ? null : instant;
    }

    final created = at(4, 1)!;
    await services.accounts.saveAccount(
      BankAccount(
        id: 'sample-hdfc',
        name: 'HDFC Savings',
        institution: 'HDFC Bank',
        last4: '1234',
        kind: AccountKind.salary,
        currency: 'INR',
        balanceMinor: 12000000,
        createdAt: created,
      ),
    );
    await services.accounts.saveAccount(
      BankAccount(
        id: 'sample-icici',
        name: 'ICICI Savings',
        institution: 'ICICI Bank',
        last4: '5678',
        currency: 'INR',
        balanceMinor: 6000000,
        createdAt: created.add(const Duration(minutes: 1)),
      ),
    );
    await services.accounts.saveCard(
      CreditCard(
        id: 'sample-axis',
        name: 'Axis Ace',
        issuer: 'AXIS',
        last4: '4321',
        currency: 'INR',
        creditLimitMinor: 20000000,
        createdAt: created,
      ),
    );
    await services.ingestion.saveRule(
      CategoryRule(
        id: CategoryRule.idForMerchantKey('RAMESHKUMAR'),
        kind: RuleKind.merchant,
        pattern: 'RAMESHKUMAR',
        categoryId: 'rent',
        createdAt: created,
      ),
    );

    await services.salary.addRevision(
      effectiveFrom: DateTime.utc(today.year - 1, today.month),
      monthlyAmountMinor: 8500000,
      currency: 'INR',
      employer: 'Acme Corp',
    );
    await services.salary.addRevision(
      effectiveFrom: DateTime.utc(today.year, today.month - 2),
      monthlyAmountMinor: 9500000,
      currency: 'INR',
      employer: 'Acme Corp',
      note: 'Annual revision',
    );

    final fund = await services.investments.createHolding(
      name: 'Nifty 50 Index Fund',
      type: InvestmentType.mutualFund,
      currency: 'INR',
      units: 420,
      investedMinor: 21000000,
      dividendAccountId: 'sample-hdfc',
      asOf: created,
    );
    final shares = await services.investments.createHolding(
      name: 'Bluechip shares',
      type: InvestmentType.stock,
      currency: 'INR',
      units: 50,
      investedMinor: 12000000,
      asOf: created,
    );

    final trip = await services.goals.createGoal(
      name: 'Japan trip',
      description: 'Two weeks in spring',
      category: GoalCategory.trip,
      currency: 'INR',
      targetMinor: 30000000,
      startDate: created,
      targetDate: DateTime.utc(today.year, today.month + 8, 15),
      plannedContributionMinor: 2500000,
    );
    final flights = await services.goals.addBudgetItem(
      trip.id,
      'Flights',
      9000000,
    );
    await services.goals.addBudgetItem(trip.id, 'Accommodation', 8000000);
    await services.goals.addBudgetItem(trip.id, 'Food', 4000000);
    await services.goals.addBudgetItem(trip.id, 'Activities', 4000000);
    final emergency = await services.goals.createGoal(
      name: 'Emergency fund',
      category: GoalCategory.emergencyFund,
      currency: 'INR',
      targetMinor: 50000000,
      startDate: created,
      plannedContributionMinor: 1000000,
    );
    final laptop = await services.goals.createGoal(
      name: 'New laptop',
      category: GoalCategory.gadget,
      currency: 'INR',
      targetMinor: 12000000,
      startDate: at(2, 1)!,
      targetDate: DateTime.utc(today.year, today.month + 3, 1),
      plannedContributionMinor: 1500000,
    );
    final pot = await services.goals.createSavings(
      name: 'Rainy day',
      currency: 'INR',
    );
    await services.goals.linkInvestment(
      FundingOwner.goal(emergency.id),
      fund.id,
      basis: AllocationBasis.percentage,
      value: 40,
    );

    final sms = PushMessageSource(
      sourceId: 'sample-messages',
      sourceType: SourceType.sms,
      clock: services.clock,
    );
    var sequence = 0;
    void message(DateTime? when, String body) {
      if (when == null) return;
      sms.add(
        SourceMessage(
          nativeId: 'sample-${sequence++}',
          receivedAtUtc: when,
          body: body,
        ),
      );
    }

    var cycleTotal = 0;
    void card(DateTime? when, int rupees, String merchant) {
      if (when == null) return;
      cycleTotal += rupees;
      message(
        when,
        'Rs.$rupees.00 spent on Axis Bank Card XX4321 at $merchant. Avl Lmt '
        'Rs.150000',
      );
    }

    void upi(DateTime? when, int rupees, String handle) => message(
      when,
      'Rs.$rupees.00 debited from A/c XX1234 to VPA $handle@upi (UPI Ref No '
      '63${(451200000 + sequence * 7919).toString().padLeft(10, '0')}).',
    );

    var price = 500.0;
    for (var monthsAgo = 3; monthsAgo >= 0; monthsAgo--) {
      final age = 3 - monthsAgo;
      final salary = monthsAgo <= 2 ? 95000 : 85000;
      message(
        at(monthsAgo, 1, 9),
        'INR $salary.00 credited to your A/c XX1234 towards SALARY from '
        'ACME CORP.',
      );
      upi(at(monthsAgo, 2), 22000, 'ramesh.kumar');
      upi(at(monthsAgo, 3), 1800 + age * 60, 'bescom');
      card(at(monthsAgo, 5), 649, 'NETFLIX');
      for (final (index, day) in [8, 14, 21, 27].indexed) {
        card(
          at(monthsAgo, day, 20),
          420 + age * 140 + index * 35,
          index.isEven ? 'SWIGGY' : 'ZOMATO',
        );
      }
      upi(at(monthsAgo, 10), 2300 + age * 90, 'bigbasket');
      card(at(monthsAgo, 12), 380 + age * 20, 'UBER');
      card(at(monthsAgo, 16), 2400 - age * 150, 'AMAZON');
      card(at(monthsAgo, 18), 2500, 'HPCL FILLING STATION');

      final contributionDay = at(monthsAgo, 7);
      if (contributionDay != null) {
        await services.goals.contribute(
          FundingOwner.goal(trip.id),
          2500000,
          at: contributionDay,
        );
        await services.goals.contribute(
          FundingOwner.goal(emergency.id),
          1000000,
          at: contributionDay,
        );
        await services.goals.contribute(
          FundingOwner.savings(pot.id),
          500000,
          at: contributionDay,
        );
        if (monthsAgo <= 1) {
          await services.goals.contribute(
            FundingOwner.goal(laptop.id),
            2000000,
            at: contributionDay,
          );
        }
      }

      if (monthsAgo > 0) {
        // Past months: the monthly investment and the month-end valuation.
        price *= 1.02;
        await services.investments.contribute(
          fund.id,
          1000000,
          units: double.parse((10000 / price).toStringAsFixed(3)),
          fromAccountId: 'sample-hdfc',
          at: at(monthsAgo, 6),
        );
        final monthEnd = at(monthsAgo - 1, 0, 18)!;
        final units = (await services.investmentRepository.holding(
          fund.id,
        ))!.units;
        await services.investments.recordValuation(
          fund.id,
          (units * price * 1.01).round() * 100,
          at: monthEnd,
        );
        await services.investments.recordValuation(
          shares.id,
          12000000 + (age + 1) * 450000,
          at: monthEnd,
        );

        // The statement of the cycle and its payment early next month.
        message(
          at(monthsAgo, 25),
          'Your Axis Bank Credit Card XX4321 statement is generated. Total '
          'amount due: Rs.$cycleTotal.00. Minimum amount due: '
          'Rs.${cycleTotal ~/ 20}.00. Due date: '
          '${_date(DateTime.utc(today.year, today.month - monthsAgo + 1, 8))}.',
        );
        message(
          at(monthsAgo - 1, 4),
          'Rs.$cycleTotal.00 debited from A/c XX1234 towards AXIS BANK CREDIT '
          'CARD XX4321 bill payment. Ref ${800000 + age}.',
        );
        cycleTotal = 0;
      } else {
        message(
          at(0, 6),
          'Rs.10000.00 debited from A/c XX1234 towards SIP - NIFTY INDEX FUND '
          'MF via NACH.',
        );
      }
    }

    message(
      at(3, 20),
      'Rs.5000 withdrawn at ATM from A/c XX1234. Avl Bal Rs.40000.',
    );
    message(
      at(2, 22),
      'Rs.20000.00 debited from A/c XX1234 and credited to A/c XX5678 (IMPS '
      'Ref 634511112222).',
    );
    message(
      at(1, 15),
      'Rs.1250.00 credited to A/c XX1234 - DIVIDEND NIFTY INDEX FUND (ACH).',
    );
    message(
      at(1, 19),
      'Refund of Rs.799.00 from AMAZON has been credited to your Credit Card '
      'XX4321.',
    );

    // Recent items that need the user: an unknown merchant, an unexplained
    // debit and credit, an OTP that must be ignored and an unreadable alert.
    card(at(0, 2, 19), 1240, 'GREEN LEAF ORGANICS');
    upi(at(0, 3, 10), 15000, 'priya.s');
    message(
      at(0, 3, 16),
      'Rs.4200.00 credited to A/c XX1234 by a/c linked to VPA someone@upi '
      '(UPI Ref No 639900112233).',
    );
    message(
      at(0, 1, 11),
      '482913 is your OTP for txn of INR 1240.00 at GREEN LEAF on card '
      'XX4321. Do not share it with anyone.',
    );
    message(
      at(0, 1, 12),
      'Your A/c XX1234 has been debited. Contact your branch for details.',
    );

    final report = await services.sync.sync(sms);
    if (report.error != null) throw StateError(report.error!);

    // The purchase of the flights is spending attributed to the trip, and
    // the dividend recorded on the holding is linked to its bank credit.
    await services.goals.recordExpense(
      trip.id,
      6200000,
      categoryId: 'travel',
      creditCardId: 'sample-axis',
      budgetItemId: flights.id,
      at: at(1, 20),
    );
    await services.investments.recordDividend(fund.id, 125000, at: at(1, 16));
  }

  static String _date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-${date.year}';
}
