import 'package:an_console/an_console.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _sendBackGesture(
  WidgetTester tester,
  String method, [
  Map<String, Object?>? arguments,
]) async {
  const codec = StandardMethodCodec();
  final message = codec.encodeMethodCall(MethodCall(method, arguments));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    message,
    (_) {},
  );
  await tester.pumpAndSettle();
}

Future<void> _sendPopRoute(WidgetTester tester) async {
  const codec = JSONMethodCodec();
  final message = codec.encodeMethodCall(const MethodCall('popRoute'));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.navigation.name,
    message,
    (_) {},
  );
  await tester.pumpAndSettle();
}

Future<void> _openConsole(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.bug_report_rounded));
  await tester.pumpAndSettle();
  expect(find.byIcon(Icons.close), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AnConsole.instance.floatingMode = 1;
  });

  group('AnConsole Back & Gesture Interception Tests', () {
    testWidgets('didPopRoute pops console sub-page then closes console',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const Scaffold(
                          body: Center(child: Text('App Page 2')),
                        ),
                      ),
                    );
                  },
                  child: const Text('Go Page 2'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ensure AnConsole tab exists and navigate to Page 2.
      AnConsole.instance.addConsole('Tab1', const Text('Tab1 Content'));
      await tester.tap(find.text('Go Page 2'));
      await tester.pumpAndSettle();
      expect(find.text('App Page 2'), findsOneWidget);

      await _openConsole(tester);

      // Push a console route page.
      AnConsole.push('Console Sub', const Text('Console Sub Content'));
      await tester.pumpAndSettle();
      expect(find.text('Console Sub Content'), findsOneWidget);

      // First back pops the console sub-page.
      await _sendPopRoute(tester);
      expect(find.text('Console Sub Content'), findsNothing);
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(find.text('App Page 2'), findsOneWidget);

      // Second back closes the console overlay without popping App Page 2.
      await _sendPopRoute(tester);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.text('App Page 2'), findsOneWidget);

      // Third back (console closed) pops App Page 2 normally.
      await _sendPopRoute(tester);
      expect(find.text('App Page 2'), findsNothing);
      expect(find.text('Go Page 2'), findsOneWidget);
    });

    testWidgets(
      'Android predictive back gesture is intercepted by console on cancel and commit',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (WidgetTester tester) async {
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);

        final List<bool> frameworkHandlesBackCalls = [];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (MethodCall call) async {
            if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
              frameworkHandlesBackCalls.add(call.arguments as bool);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        AnConsole.instance.addConsole('Tab1', const Text('Tab1 Content'));

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              pageTransitionsTheme: const PageTransitionsTheme(
                builders: {
                  TargetPlatform.android:
                      PredictiveBackPageTransitionsBuilder(),
                },
              ),
            ),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const Scaffold(
                            body: Center(child: Text('Predictive Page 2')),
                          ),
                        ),
                      );
                    },
                    child: const Text('Push Predictive'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Root route cannot pop initially -> false (non-web only).
        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isFalse);
        }

        // Open console on root route -> frameworkHandlesBack becomes true.
        await _openConsole(tester);
        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isTrue);
        }

        // Predictive back start + progress + cancel keeps console open.
        await _sendBackGesture(tester, 'startBackGesture', {
          'touchOffset': [0.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'updateBackGestureProgress', {
          'touchOffset': [120.0, 300.0],
          'progress': 0.5,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'cancelBackGesture');
        expect(find.byIcon(Icons.close), findsOneWidget);

        // Commit closes console and restores frameworkHandlesBack to false.
        await _sendBackGesture(tester, 'startBackGesture', {
          'touchOffset': [0.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'commitBackGesture');
        expect(find.byIcon(Icons.close), findsNothing);
        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isFalse);
        }

        // Navigate to Page 2 with PredictiveBackPageTransitionsBuilder.
        await tester.tap(find.text('Push Predictive'));
        await tester.pumpAndSettle();
        expect(find.text('Predictive Page 2'), findsOneWidget);
        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isTrue);
        }

        // Open console and push a console sub-page.
        await _openConsole(tester);
        AnConsole.push('SubPage', const Text('SubPage Body'));
        await tester.pumpAndSettle();
        expect(find.text('SubPage Body'), findsOneWidget);

        // Predictive back commit pops console sub-page, not App Page 2.
        await _sendBackGesture(tester, 'startBackGesture', {
          'touchOffset': [0.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'updateBackGestureProgress', {
          'touchOffset': [150.0, 300.0],
          'progress': 0.6,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'commitBackGesture');
        expect(find.text('SubPage Body'), findsNothing);
        expect(find.byIcon(Icons.close), findsOneWidget);
        expect(find.text('Predictive Page 2'), findsOneWidget);

        // Predictive back commit closes console, not App Page 2.
        await _sendBackGesture(tester, 'startBackGesture', {
          'touchOffset': [0.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'commitBackGesture');
        expect(find.byIcon(Icons.close), findsNothing);
        expect(find.text('Predictive Page 2'), findsOneWidget);

        // Now that console is closed, predictive back pops Predictive Page 2.
        await _sendBackGesture(tester, 'startBackGesture', {
          'touchOffset': [0.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'updateBackGestureProgress', {
          'touchOffset': [200.0, 300.0],
          'progress': 0.8,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'commitBackGesture');
        expect(find.text('Predictive Page 2'), findsNothing);
        expect(find.text('Push Predictive'), findsOneWidget);
      },
    );

    testWidgets(
      'closing console preserves frameworkHandlesBack when root route has PopScope(canPop: false)',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (WidgetTester tester) async {
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);

        final List<bool> frameworkHandlesBackCalls = [];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (MethodCall call) async {
            if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
              frameworkHandlesBackCalls.add(call.arguments as bool);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: PopScope(
              canPop: false,
              child: Scaffold(
                body: Center(child: Text('Blocked Root')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isTrue);
        }

        await _openConsole(tester);
        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isTrue);
        }

        await _sendBackGesture(tester, 'startBackGesture', {
          'touchOffset': [0.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });
        await _sendBackGesture(tester, 'commitBackGesture');
        expect(find.byIcon(Icons.close), findsNothing);
        if (!kIsWeb) {
          expect(frameworkHandlesBackCalls.last, isTrue);
        }
      },
    );

    testWidgets(
      'iOS edge-swipe gesture pops console sub-page and closes console without popping CupertinoPageRoute',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (WidgetTester tester) async {
        AnConsole.instance.addConsole(
          'ScrollTab',
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: 1200,
              height: 300,
              child: ListView.builder(
                itemCount: 30,
                itemBuilder: (_, i) => SizedBox(
                  height: 40,
                  child: Text('Row $i'),
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        CupertinoPageRoute<void>(
                          builder: (_) => const Scaffold(
                            body: Center(child: Text('iOS Page 2')),
                          ),
                        ),
                      );
                    },
                    child: const Text('Push iOS'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Push iOS'));
        await tester.pumpAndSettle();
        expect(find.text('iOS Page 2'), findsOneWidget);

        await _openConsole(tester);
        AnConsole.push('iOS Sub', const Text('iOS Sub Body'));
        await tester.pumpAndSettle();
        expect(find.text('iOS Sub Body'), findsOneWidget);

        // Short slow drag (< 50% width) should NOT pop.
        await tester.dragFrom(const Offset(5, 300), const Offset(100, 0));
        await tester.pumpAndSettle();
        expect(find.text('iOS Sub Body'), findsOneWidget);

        // Non-edge drag (starting at x = 100) should NOT pop.
        await tester.flingFrom(
            const Offset(100, 300), const Offset(300, 0), 1200);
        await tester.pumpAndSettle();
        expect(find.text('iOS Sub Body'), findsOneWidget);

        // Edge fling from x = 5 pops console sub-page, keeping console & iOS Page 2.
        await tester.flingFrom(const Offset(5, 300), const Offset(200, 0), 1200);
        await tester.pumpAndSettle();
        expect(find.text('iOS Sub Body'), findsNothing);
        expect(find.byIcon(Icons.close), findsOneWidget);
        expect(find.text('iOS Page 2'), findsOneWidget);

        // Tapping Icons.arrow_back (inside left 20px) still works on iOS.
        AnConsole.push('iOS Sub 2', const Text('iOS Sub 2 Body'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        expect(find.text('iOS Sub 2 Body'), findsNothing);
        expect(find.byIcon(Icons.close), findsOneWidget);

        // Long drag (> 50% of 800px width) from left edge closes console, NOT iOS Page 2.
        await tester.dragFrom(const Offset(5, 300), const Offset(450, 0));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.close), findsNothing);
        expect(find.text('iOS Page 2'), findsOneWidget);

        // When console is closed, left-edge fling pops underlying CupertinoPageRoute.
        await tester.flingFrom(const Offset(5, 300), const Offset(300, 0), 1200);
        await tester.pumpAndSettle();
        expect(find.text('iOS Page 2'), findsNothing);
        expect(find.text('Push iOS'), findsOneWidget);
      },
    );

    testWidgets(
      'Web ignores mouse edge drag on macOS browser',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (WidgetTester tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Center(child: Text('Web Home')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _openConsole(tester);

        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: const Offset(5, 300));
        await gesture.down(const Offset(5, 300));
        await gesture.moveTo(const Offset(500, 300));
        await gesture.up();
        await tester.pumpAndSettle();

        if (kIsWeb) {
          // Mouse drag on Web macOS should not close console.
          expect(find.byIcon(Icons.close), findsOneWidget);
          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
        } else {
          // On native macOS desktop, edge drag closes console.
          expect(find.byIcon(Icons.close), findsNothing);
        }
      },
    );
  });
}
