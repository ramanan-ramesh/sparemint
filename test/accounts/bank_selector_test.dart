import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sparemint/features/accounts/domain/bank_catalogue.dart';
import 'package:sparemint/features/accounts/presentation/bank_selector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BankCatalogue loaded;

  setUpAll(() async {
    loaded = await BankCatalogue.load(rootBundle);
  });

  group('BankCatalogue', () {
    late BankCatalogue catalogue;

    setUpAll(() => catalogue = loaded);

    List<String> codes(String query) => [
      for (final bank in catalogue.search(query)) bank.code,
    ];

    test('loads the bundled banks with their codes and symbols', () {
      expect(catalogue.banks.length, greaterThan(80));
      final hdfc = catalogue.byCode('HDFC')!;
      expect(hdfc.name, 'HDFC Bank');
      expect(hdfc.symbolAsset, 'assets/banks/symbols/hdfc.svg');
      expect(catalogue.byCode('chas')!.symbolAsset, isNull);
      expect(catalogue.byName('state bank of india')!.code, 'sbin');
      expect(catalogue.byCode('nope'), isNull);
    });

    test('searches by name, ignoring case and matching parts', () {
      expect(codes('hdfc bank').first, 'hdfc');
      expect(codes('STATE BANK OF').first, 'sbin');
      expect(codes('kotak'), contains('kkbk'));
      expect(codes('zzzz-no-bank'), isEmpty);
    });

    test('searches by IFSC code or prefix', () {
      expect(codes('HDFC').first, 'hdfc');
      expect(codes('ICICI'), contains('icic'));
      expect(codes('sbin').first, 'sbin');
      expect(codes('SBIN0001234'), ['sbin']);
      expect(codes('HD'), contains('hdfc'));
    });

    test('an empty query lists every bank', () {
      expect(catalogue.search('  '), catalogue.banks);
    });
  });

  group('BankSelector', () {
    Future<void> pump(
      WidgetTester tester, {
      String name = '',
      String code = '',
      Size size = const Size(400, 800),
      void Function(String, String)? onSelected,
    }) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var selectedName = name;
      var selectedCode = code;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: BankSelector(
                  label: 'Bank',
                  catalogue: Future.value(loaded),
                  selectedName: selectedName,
                  selectedCode: selectedCode,
                  onSelected: (name, code) {
                    onSelected?.call(name, code);
                    setState(() {
                      selectedName = name;
                      selectedCode = code;
                    });
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('finds a bank by code and selects it', (tester) async {
      (String, String)? picked;
      await pump(tester, onSelected: (name, code) => picked = (name, code));

      await tester.enterText(find.byType(TextField), 'SBIN');
      await tester.pumpAndSettle();
      await tester.tap(find.text('State Bank of India'));
      await tester.pumpAndSettle();

      expect(picked, ('State Bank of India', 'sbin'));
      expect(find.text('IFSC SBIN'), findsOneWidget);
      expect(find.byKey(const ValueKey('selected-bank')), findsOneWidget);
    });

    testWidgets('highlights the matching text', (tester) async {
      await pump(tester);

      await tester.enterText(find.byType(TextField), 'hdf');
      await tester.pumpAndSettle();

      final text = tester.widget<Text>(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text && widget.textSpan?.toPlainText() == 'HDFC Bank',
        ),
      );
      final spans = (text.textSpan! as TextSpan).children!.cast<TextSpan>();
      expect(spans[1].text, 'HDF');
      expect(spans[1].style?.backgroundColor, isNotNull);
    });

    testWidgets('offers a name that is not in the catalogue', (tester) async {
      (String, String)? picked;
      await pump(tester, onSelected: (name, code) => picked = (name, code));

      await tester.enterText(find.byType(TextField), 'American Express');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use "American Express"'));
      await tester.pumpAndSettle();

      expect(picked, ('American Express', ''));
      expect(find.text('American Express'), findsOneWidget);
    });

    testWidgets('shows an existing selection with its full name', (
      tester,
    ) async {
      await pump(tester, name: 'ICICI Bank Limited', code: 'icic');

      expect(find.text('ICICI Bank Limited'), findsOneWidget);
      expect(find.byKey(const ValueKey('bank-results')), findsNothing);

      await tester.tap(find.text('ICICI Bank Limited'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bank-results')), findsOneWidget);
    });

    testWidgets('shows initials as the bank badge', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BankLogo(
              bank: Bank(code: 'zzzz', name: 'Zed Bank'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ZB'), findsOneWidget);
    });

    testWidgets('uses a single row on a short screen and two on a tall one', (
      tester,
    ) async {
      await pump(tester, size: const Size(400, 800));
      final tall = tester.getSize(find.byType(GridView)).height;

      await pump(tester, size: const Size(400, 480));
      final short = tester.getSize(find.byType(GridView)).height;

      expect(short, lessThan(tall));
      expect(tester.takeException(), isNull);
    });
  });
}
