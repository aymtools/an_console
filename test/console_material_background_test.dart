import 'package:an_console/an_console.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _mountAndOpenConsole(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  AnConsole.instance.floatingMode = 1;
  await tester.pumpWidget(
    const MaterialApp(
      home: Scaffold(
        body: Center(child: Text('Home')),
      ),
    ),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.byIcon(Icons.bug_report_rounded));
  await tester.pumpAndSettle();
  expect(find.byIcon(Icons.close), findsOneWidget);
}

Future<void> _closeConsole(WidgetTester tester) async {
  final closeFinder = find.byIcon(Icons.close);
  if (closeFinder.evaluate().isNotEmpty) {
    await tester.tap(closeFinder);
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AnConsole Material background compatibility tests', () {
    testWidgets(
        'console page with ListTile reports no Flutter errors and hides covered page',
        (WidgetTester tester) async {
      await _mountAndOpenConsole(tester);
      try {
        AnConsole.push(
          'Page 1',
          const Center(child: Text('Page 1 Body')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Page 1 Body'), findsOneWidget);

        AnConsole.push(
          'List Page',
          ListView(
            children: [
              ListTile(
                title: const Text('Page Item'),
                onTap: () {},
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page Item'), findsOneWidget);
        expect(find.text('Page 1 Body'), findsNothing);
        expect(tester.takeException(), isNull);

        AnConsole.pop();
        await tester.pumpAndSettle();
        expect(find.text('Page 1 Body'), findsOneWidget);
      } finally {
        AnConsole.pop();
        await _closeConsole(tester);
      }
    });

    testWidgets(
        'showOptionSelect bottom sheet reports no Flutter errors and selects option',
        (WidgetTester tester) async {
      await _mountAndOpenConsole(tester);
      try {
        final future = AnConsole.showOptionSelect<String>(
          title: 'Select Option',
          options: const ['Option A', 'Option B'],
          displayToStr: (option) => option,
          cancel: 'Cancel',
        );
        await tester.pumpAndSettle();

        expect(find.text('Option A'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Option B'));
        await tester.pumpAndSettle();
        expect(await future, 'Option B');
      } finally {
        AnConsole.pop();
        await _closeConsole(tester);
      }
    });

    testWidgets(
        'showOptionMultiSelect bottom sheet reports no Flutter errors and confirms selection',
        (WidgetTester tester) async {
      await _mountAndOpenConsole(tester);
      try {
        final future = AnConsole.showOptionMultiSelect<String>(
          title: 'Multi Select',
          options: const ['Item 1', 'Item 2'],
          displayToStr: (option) => option,
          confirmLabel: 'Confirm',
        );
        await tester.pumpAndSettle();

        expect(find.text('Item 1'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Item 1'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(await future, ['Item 1']);
      } finally {
        AnConsole.pop();
        await _closeConsole(tester);
      }
    });

    testWidgets('showCustomDialog keeps underlying page visible behind barrier',
        (WidgetTester tester) async {
      await _mountAndOpenConsole(tester);
      try {
        AnConsole.push(
          'Page Underlying',
          const Center(child: Text('Underlying Body')),
        );
        await tester.pumpAndSettle();

        AnConsole.showCustomDialog<void>(
          title: 'Dialog Title',
          content: const Text('Dialog Body'),
          cancelLabel: 'Close',
        );
        await tester.pumpAndSettle();

        expect(find.text('Underlying Body'), findsOneWidget);
        expect(find.text('Dialog Body'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        AnConsole.pop();
        AnConsole.pop();
        await _closeConsole(tester);
      }
    });
  });
}
