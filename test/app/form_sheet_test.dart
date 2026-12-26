import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/shared/widgets/form_sheet.dart';

Future<Map<String, Object?>?> openForm(
  WidgetTester tester,
  List<FieldSpec> fields,
) async {
  Map<String, Object?>? result;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showFormSheet(
              context,
              title: 'Form',
              fields: fields,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Save'));
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('a preselection that is not an option is dropped', (
    tester,
  ) async {
    final result = await openForm(tester, const [
      ChoiceSpec<String>(
        'card',
        'Card',
        options: {'a': 'Card A'},
        initial: 'removed-card',
      ),
    ]);
    expect(tester.takeException(), isNull);
    expect(result, {'card': null});
  });

  testWidgets('values are typed and hidden fields are left out', (
    tester,
  ) async {
    final result = await openForm(tester, [
      const AmountSpec(
        'amount',
        'Amount',
        currency: 'INR',
        initialMinor: 125050,
      ),
      const SwitchSpec('reinvested', 'Reinvested'),
      NumberSpec(
        'units',
        'Units',
        initial: 3,
        visibleWhen: (values) => values['reinvested'] == true,
      ),
      const ChoiceSpec<int>(
        'choice',
        'Choice',
        options: {1: 'One'},
        initial: 1,
      ),
    ]);
    expect(result, {
      'amount': 125050,
      'reinvested': false,
      'units': null,
      'choice': 1,
    });
  });

  testWidgets('a signed amount takes negative decimals but not zero', (
    tester,
  ) async {
    Map<String, Object?>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await showFormSheet(
                context,
                title: 'Form',
                fields: const [
                  AmountSpec(
                    'amount',
                    'Amount debited',
                    currency: 'INR',
                    allowNegative: true,
                  ),
                ],
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    Future<void> submit(String text) async {
      await tester.enterText(find.byType(TextFormField), text);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    await submit('0.00');
    expect(find.text('Enter an amount other than zero'), findsOneWidget);
    await submit('-2,650.755');
    expect(find.text('Enter a valid amount'), findsOneWidget);
    expect(result, isNull);
    await submit('-2,650.75');
    expect(result, {'amount': -265075});
  });

  testWidgets('required fields block submission', (tester) async {
    final result = await openForm(tester, const [
      TextSpec('name', 'Name', required: true),
      AmountSpec('amount', 'Amount', currency: 'INR'),
    ]);
    expect(result, isNull);
    expect(find.text('Required'), findsNWidgets(2));
  });

  testWidgets('a custom field is validated and returns its value', (
    tester,
  ) async {
    CustomSpec<int> counter(int initial) => CustomSpec<int>(
      'count',
      'Count',
      initial: initial,
      validator: (value) => value > 0 ? null : 'Pick at least one',
      builder: (context, value, onChanged) => TextButton(
        onPressed: () => onChanged(value + 1),
        child: Text('Count $value'),
      ),
    );
    expect(await openForm(tester, [counter(0)]), isNull);
    expect(find.text('Pick at least one'), findsOneWidget);

    await tester.tap(find.text('Count 0'));
    await tester.pump();
    expect(find.text('Pick at least one'), findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Count 1'), findsNothing);
  });
}
