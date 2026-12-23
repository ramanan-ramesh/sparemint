/// User-scoped collection paths, shaped like Firestore sub-collections.
class Collections {
  const Collections(this.userId);

  final String userId;

  String _path(String name) => 'users/$userId/$name';

  String get accounts => _path('accounts');
  String get creditCards => _path('creditCards');
  String get creditCardStatements => _path('creditCardStatements');

  String get sourceCheckpoints => _path('sourceCheckpoints');
  String get financialEventIndex => _path('financialEventIndex');

  /// Lookup tables derived from the event index: events by amount and
  /// events by source reference. They hold fingerprints only.
  String get eventAmountIndex => _path('eventAmountIndex');
  String get eventSourceReferences => _path('eventSourceReferences');
  String get financialAggregates => _path('financialAggregates');
  String get pendingReviews => _path('pendingReviews');
  String get processingFailures => _path('processingFailures');
  String get recentActivity => _path('recentActivity');
  String get merchants => _path('merchants');
  String get categoryRules => _path('categoryRules');
  String get customCategories => _path('customCategories');

  String get goals => _path('goals');
  String get goalBudgetItems => _path('goalBudgetItems');
  String get goalContributions => _path('goalContributions');
  String get goalAllocations => _path('goalAllocations');
  String get savingsAllocations => _path('savingsAllocations');

  String get investments => _path('investments');
  String get investmentValuations => _path('investmentValuations');
  String get investmentDividends => _path('investmentDividends');

  String get salaryRevisions => _path('salaryRevisions');

  /// Document the store rewrites with every batch so it can tell when the
  /// batch has reached Firestore's local cache.
  String get commitMarker => _path('meta/commit');

  /// Every collection above, which is what [DocumentStore.open] loads.
  List<String> get all => [
    accounts,
    creditCards,
    creditCardStatements,
    sourceCheckpoints,
    financialEventIndex,
    eventAmountIndex,
    eventSourceReferences,
    financialAggregates,
    pendingReviews,
    processingFailures,
    recentActivity,
    merchants,
    categoryRules,
    customCategories,
    goals,
    goalBudgetItems,
    goalContributions,
    goalAllocations,
    savingsAllocations,
    investments,
    investmentValuations,
    investmentDividends,
    salaryRevisions,
  ];
}
