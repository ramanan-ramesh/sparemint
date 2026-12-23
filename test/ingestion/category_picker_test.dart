import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/core/id_generator.dart';
import 'package:sparemint/core/storage/collections.dart';
import 'package:sparemint/features/ingestion/data/category_repository.dart';
import 'package:sparemint/features/ingestion/domain/categories.dart';
import 'package:sparemint/features/ingestion/presentation/category_picker.dart';

import '../support/test_store.dart';

Widget host(Widget Function(BuildContext context) builder) => MaterialApp(
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Builder(builder: builder),
    ),
  ),
);

void main() {
  tearDown(() => Categories.useCustom(const []));

  test('a custom category is stored once and resolves by label', () async {
    final store = await openTestStore();
    final repository = CategoryRepository(
      store,
      const Collections('local'),
      IdGenerator(),
    );

    final pets = await repository.add('  Pet   care ');
    expect(pets.label, 'Pet care');
    expect(Categories.label(pets.id), 'Pet care');
    expect((await repository.add('pet CARE')).id, pets.id);
    expect((await repository.add('groceries')).id, 'groceries');
    expect(await repository.custom(), hasLength(1));
    expect(() => repository.add('   '), throwsA(isA<CategoryException>()));
  });

  testWidgets('an unknown search offers to add the category', (tester) async {
    String? chosen;
    final created = <String>[];
    await tester.pumpWidget(
      host(
        (context) => CategorySearchField(
          value: null,
          onChanged: (id) => chosen = id,
          onCreate: (name) async {
            created.add(name);
            final category = SpendingCategory('c-pets', name, custom: true);
            Categories.useCustom([category]);
            return category;
          },
        ),
      ),
    );

    await tester.enterText(find.byType(TextFormField), 'groc');
    await tester.pumpAndSettle();
    // Matches come first; adding stays possible for a new, similar name.
    expect(find.text('Groceries'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'Pets');
    await tester.pumpAndSettle();
    expect(find.textContaining('Add category'), findsOneWidget);
    expect(find.text('No match yet. Create it and use it here.'), findsOne);

    await tester.tap(find.textContaining('Add category'));
    await tester.pumpAndSettle();
    expect(created, ['Pets']);
    expect(chosen, 'c-pets');
  });

  testWidgets('a split is applied only once the parts add up', (tester) async {
    Map<String, int>? result;
    var closed = false;
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      host(
        (context) => TextButton(
          onPressed: () async {
            result = await showCategorySplitSheet(
              context,
              totalMinor: 100000,
              currency: 'INR',
              initial: const {'food': 60000, 'groceries': 30000},
            );
            closed = true;
          },
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // The sheet stays narrower than a wide screen.
    expect(
      tester
          .getSize(
            find
                .descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(Material),
                )
                .first,
          )
          .width,
      lessThanOrEqualTo(sheetMaxWidth),
    );
    expect(find.textContaining('left to assign'), findsOneWidget);

    await tester.tap(find.textContaining('Apply split'));
    await tester.pumpAndSettle();
    expect(closed, isFalse);

    final amounts = find.widgetWithText(TextFormField, 'Amount');
    await tester.enterText(amounts.at(1), '400');
    await tester.pumpAndSettle();
    expect(find.text('Fully assigned'), findsOneWidget);

    await tester.tap(find.textContaining('Apply split'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result, {'food': 60000, 'groceries': 40000});
  });
}
