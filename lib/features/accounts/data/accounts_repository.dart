import '../../../core/storage/collections.dart';
import '../../../core/storage/document_store.dart';
import '../domain/bank_account.dart';
import '../domain/credit_card.dart';

class AccountsRepository {
  AccountsRepository(this._store, this._collections);

  final DocumentStore _store;
  final Collections _collections;

  Future<List<BankAccount>> accounts([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(_collections.accounts);
    return documents.map(BankAccount.fromJson).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<List<CreditCard>> cards([StoreReader? reader]) async {
    final documents = await (reader ?? _store).list(_collections.creditCards);
    return documents.map(CreditCard.fromJson).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<List<CreditCardStatement>> statements({
    StoreReader? reader,
    String? creditCardId,
  }) async {
    final documents = await (reader ?? _store).list(
      _collections.creditCardStatements,
      where: creditCardId == null
          ? null
          : (document) => document['creditCardId'] == creditCardId,
    );
    return documents.map(CreditCardStatement.fromJson).toList()
      ..sort((a, b) => a.statementDate.compareTo(b.statementDate));
  }

  Future<void> saveAccount(BankAccount account) => _store.runTransaction(
    (tx) async => tx.set(_collections.accounts, account.id, account.toJson()),
  );

  Future<void> saveCard(CreditCard card) => _store.runTransaction(
    (tx) async => tx.set(_collections.creditCards, card.id, card.toJson()),
  );

  /// Applies [change] to the stored account, so that an edit touches only
  /// what it means to and never overwrites a balance that moved meanwhile.
  /// Does nothing when the account no longer exists.
  Future<void> updateAccount(
    String id,
    BankAccount Function(BankAccount current) change,
  ) => _store.runTransaction((tx) async {
    final stored = await tx.get(_collections.accounts, id);
    if (stored == null) return;
    tx.set(
      _collections.accounts,
      id,
      change(BankAccount.fromJson(stored)).toJson(),
    );
  });

  /// See [updateAccount].
  Future<void> updateCard(
    String id,
    CreditCard Function(CreditCard current) change,
  ) => _store.runTransaction((tx) async {
    final stored = await tx.get(_collections.creditCards, id);
    if (stored == null) return;
    tx.set(
      _collections.creditCards,
      id,
      change(CreditCard.fromJson(stored)).toJson(),
    );
  });

  Future<void> saveStatement(CreditCardStatement statement) =>
      _store.runTransaction((tx) async => putStatement(tx, statement));

  void putStatement(StoreTransaction tx, CreditCardStatement statement) => tx
      .set(_collections.creditCardStatements, statement.id, statement.toJson());

  Future<void> deleteAccount(String id) =>
      _store.runTransaction((tx) async => tx.delete(_collections.accounts, id));

  Future<void> deleteCard(String id) => _store.runTransaction(
    (tx) async => tx.delete(_collections.creditCards, id),
  );

  /// Returns the id of the cash wallet for [currency], creating it on first
  /// use so that cash withdrawals always have a destination.
  Future<String> ensureCashWallet(
    StoreTransaction tx,
    String currency,
    DateTime nowUtc,
  ) async {
    final id = currency == 'INR'
        ? BankAccount.cashWalletId
        : '${BankAccount.cashWalletId}-${currency.toLowerCase()}';
    if (await tx.get(_collections.accounts, id) == null) {
      tx.set(
        _collections.accounts,
        id,
        BankAccount(
          id: id,
          name: 'Cash',
          kind: AccountKind.cashWallet,
          currency: currency,
          createdAt: nowUtc,
        ).toJson(),
      );
    }
    return id;
  }
}
