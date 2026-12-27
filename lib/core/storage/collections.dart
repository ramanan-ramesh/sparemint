/// User-scoped collection paths, shaped like Firestore sub-collections.
class Collections {
  const Collections(this.userId);

  final String userId;

  String _path(String name) => 'users/$userId/$name';

  String get accounts => _path('accounts');
  String get creditCards => _path('creditCards');

  String get sourceCheckpoints => _path('sourceCheckpoints');
  String get financialEventIndex => _path('financialEventIndex');

  /// Lookup tables derived from the event index: events by amount and
  /// events by source reference. They hold fingerprints only.
  String get eventAmountIndex => _path('eventAmountIndex');
  String get eventSourceReferences => _path('eventSourceReferences');
  String get financialAggregates => _path('financialAggregates');
  String get pendingReviews => _path('pendingReviews');
  String get recentActivity => _path('recentActivity');
  String get merchants => _path('merchants');
  String get categoryRules => _path('categoryRules');
  String get customCategories => _path('customCategories');

  String get investments => _path('investments');
  String get investmentValuations => _path('investmentValuations');
  String get investmentDividends => _path('investmentDividends');

  String get salaryRevisions => _path('salaryRevisions');

  /// Filters and chart settings of Insights that the user saved by name.
  String get savedInsightViews => _path('savedInsightViews');

  /// Document the store rewrites with every batch so it can tell when the
  /// batch has reached Firestore's local cache.
  String get commitMarker => _path('meta/commit');

  /// Every collection above, which is what [DocumentStore.open] loads.
  List<String> get all => [
    accounts,
    creditCards,
    sourceCheckpoints,
    financialEventIndex,
    eventAmountIndex,
    eventSourceReferences,
    financialAggregates,
    pendingReviews,
    recentActivity,
    merchants,
    categoryRules,
    customCategories,
    investments,
    investmentValuations,
    investmentDividends,
    salaryRevisions,
    savedInsightViews,
  ];
}
