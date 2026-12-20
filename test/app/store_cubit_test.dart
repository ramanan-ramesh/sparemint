import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/app/app_services.dart';
import 'package:sparemint/core/clock.dart';
import 'package:sparemint/core/storage/in_memory_document_store.dart';
import 'package:sparemint/features/accounts/domain/bank_account.dart';
import 'package:sparemint/shared/widgets/store_cubit.dart';

class _AccountCountCubit extends StoreCubit<int> {
  _AccountCountCubit(super.services);

  int loads = 0;

  @override
  Future<int> load() async {
    loads++;
    // Slower than a commit, like a screen that reads several collections.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return (await services.accounts.accounts()).length;
  }
}

void main() {
  test('a burst of commits is followed by one reload, not one each', () async {
    final services = AppServices(
      store: InMemoryDocumentStore(),
      clock: FixedClock(DateTime.utc(2026, 12, 20)),
      localOffset: Duration.zero,
    );
    final cubit = _AccountCountCubit(services);
    await cubit.stream.first;
    expect(cubit.loads, 1);
    expect(cubit.state.data, 0);

    for (var i = 0; i < 40; i++) {
      await services.accounts.saveAccount(
        BankAccount(
          id: 'a$i',
          name: 'Account $i',
          currency: 'INR',
          createdAt: DateTime.utc(2026),
        ),
      );
    }
    await cubit.stream.firstWhere((state) => state.data == 40);

    expect(cubit.loads, lessThanOrEqualTo(3));
    await cubit.close();
  });
}
