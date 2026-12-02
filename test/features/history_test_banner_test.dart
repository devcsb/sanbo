import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sanbo/features/history/history_test_banner.dart';
import 'package:sanbo/features/home/session_controller.dart';

class _Walk extends SessionController {
  @override
  LiveSessionState build() => const LiveSessionState();

  void tracking(bool enabled) => state = LiveSessionState(isTracking: enabled);
}

void main() {
  testWidgets(
    'hidden history, covered routes, recording and background remove the banner',
    (tester) async {
      final container = ProviderContainer(
        overrides: [sessionControllerProvider.overrideWith(_Walk.new)],
      );
      addTearDown(container.dispose);
      final navigator = GlobalKey<NavigatorState>();
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      var fill = true;
      var requests = 0;
      Completer<bool>? delayed;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          final id = (call.arguments as Map)['id'];
          final channel = MethodChannel('sanbo/history_test_banner/$id');
          messenger.setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'load');
            requests++;
            return delayed?.future ?? Future.value(fill);
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          return 1;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemChannels.platform_views,
          null,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: navigator,
            home: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, enabled, child) =>
                  TickerMode(enabled: enabled, child: child!),
              child: const HistoryTestBanner(),
            ),
          ),
        ),
      );

      final native = find.byType(AndroidView, skipOffstage: false);
      expect(native, findsOneWidget);
      visible.value = false;
      await tester.pump();
      expect(native, findsNothing);
      visible.value = true;
      await tester.pump();
      expect(native, findsOneWidget);

      final walk = container.read(sessionControllerProvider.notifier) as _Walk;
      walk.tracking(true);
      await tester.pump();
      expect(native, findsNothing);
      walk.tracking(false);
      await tester.pump();
      expect(native, findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(native, findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(native, findsOneWidget);
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(native, findsNothing);

      fill = false;
      final before = requests;
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(native, findsNothing);
      expect(requests, before + 1);
      await tester.pump(const Duration(seconds: 5));
      expect(requests, before + 1);

      visible.value = false;
      await tester.pump();
      delayed = Completer<bool>();
      visible.value = true;
      await tester.pumpAndSettle();
      expect(native, findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      await tester.pump();
      expect(native, findsNothing);
      delayed.complete(true);
      await tester.pump();
      expect(native, findsNothing);
    },
  );
}
