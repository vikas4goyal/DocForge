/// Tests for the two edges of the lock that face outwards: the lifecycle
/// observer that re-locks, and the channel that tells the host.
///
/// Neither can be seen working in a host test — there is no app switcher here
/// to take a picture — so what is verified is the half that is this side of
/// the boundary: the lock engages at the right moment, and the host is told the
/// right thing in the right words.
library;

import 'package:doc_scanly/features/app_security/application/usecases/app_lock_usecases.dart';
import 'package:doc_scanly/features/app_security/infrastructure/datasource/app_lock_host_channel.dart';
import 'package:doc_scanly/features/app_security/infrastructure/repositories/local_auth_authenticator.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_observer.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppLockObserver', () {
    Future<({AppLockGateImpl gate, List<bool> reported})> pump(
      WidgetTester tester, {
      bool enabled = true,
    }) async {
      final reported = <bool>[];
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: enabled)),
        onEnabledChanged: reported.add,
      );
      addTearDown(gate.dispose);
      await gate.load();
      gate.markUnlocked();
      reported.clear();

      await tester.pumpWidget(
        AppLockObserver(gate: gate, child: const SizedBox.shrink()),
      );

      return (gate: gate, reported: reported);
    }

    testWidgets('locks the moment the application is hidden', (tester) async {
      final app = await pump(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);

      // Checked with nothing awaited and no frame pumped: the application gets
      // no further turn once it has been hidden.
      expect(app.gate.isLocked, isTrue);
    });

    testWidgets('locks when the application is paused', (tester) async {
      // On its own, for a platform that reports pausing without hiding first.
      final app = await pump(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

      expect(app.gate.isLocked, isTrue);
    });

    testWidgets('does not lock for a passing interruption', (tester) async {
      // A notification shade, an incoming-call banner and the system's own
      // biometric prompt all make the application inactive. Locking for those
      // would re-lock the app in the act of unlocking it.
      final app = await pump(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(app.gate.isLocked, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(app.gate.isLocked, isFalse);
    });

    testWidgets('is still locked when the application comes back', (
      tester,
    ) async {
      final app = await pump(tester);

      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      expect(app.gate.isLocked, isTrue);
    });

    testWidgets('leaves a disabled lock alone', (tester) async {
      final app = await pump(tester, enabled: false);

      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);

      expect(app.gate.isLocked, isFalse);
    });

    testWidgets('tells the host the setting again on every return', (
      tester,
    ) async {
      // The host may not have been listening when it was first told.
      final app = await pump(tester);
      expect(app.reported, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(app.reported, [true]);

      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(app.reported, [true, true]);
    });

    testWidgets('stops observing once it is removed', (tester) async {
      final app = await pump(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

      expect(app.gate.isLocked, isFalse);
    });

    group('reporting that the application has drawn itself again', () {
      // The iOS host keeps its cover over the window until it hears this.
      Future<List<String>> pumpReporting(WidgetTester tester) async {
        final drawn = <String>[];
        final gate = AppLockGateImpl(
          IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
        );
        addTearDown(gate.dispose);
        await gate.load();

        await tester.pumpWidget(
          AppLockObserver(
            gate: gate,
            onForegroundFrameDrawn: () => drawn.add('drawn'),
            child: const SizedBox.shrink(),
          ),
        );
        return drawn;
      }

      testWidgets('waits for two frames after coming back', (tester) async {
        final drawn = await pumpReporting(tester);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(drawn, isEmpty);

        // One frame built is not yet one frame on screen.
        await tester.pump();
        expect(drawn, isEmpty);

        await tester.pump();
        expect(drawn, ['drawn']);
      });

      testWidgets('asks for those frames itself', (tester) async {
        // A lock screen that is already drawn has nothing left to change, so
        // nothing else would ask for another frame.
        await pumpReporting(tester);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(tester.binding.hasScheduledFrame, isTrue);

        await tester.pump();
        expect(tester.binding.hasScheduledFrame, isTrue);
      });

      testWidgets('reports once for each return', (tester) async {
        final drawn = await pumpReporting(tester);

        for (var visit = 0; visit < 2; visit++) {
          tester.binding
            ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
            ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pump();
          await tester.pump();
          await tester.pump();
        }

        expect(drawn, ['drawn', 'drawn']);
      });

      testWidgets('says nothing when the application has left again', (
        tester,
      ) async {
        // The host has covered the window again by then. A report meant for
        // the earlier return would uncover it before anything was drawn.
        final drawn = await pumpReporting(tester);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        await tester.pump();

        expect(drawn, isEmpty);
      });

      testWidgets('says nothing once the observer is removed', (tester) async {
        final drawn = await pumpReporting(tester);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        expect(drawn, isEmpty);
      });
    });
  });

  group('AppLockHostChannel', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    const channel = MethodChannel(AppLockHostChannel.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('is named like the application\'s other channels', () {
      // The hosts are written against this exact name; a rename here that is
      // not made there fails silently, with the cover never switching on.
      expect(AppLockHostChannel.channelName, 'com.bruxkey.docscanly/app_lock');
      expect(AppLockHostChannel.setLockEnabledMethod, 'setLockEnabled');
      expect(AppLockHostChannel.enabledArgument, 'enabled');
      expect(
        AppLockHostChannel.foregroundFrameDrawnMethod,
        'foregroundFrameDrawn',
      );
    });

    test('tells the host that the application has drawn again', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });

      await const AppLockHostChannel().foregroundFrameDrawn();

      expect(calls.map((c) => c.method), ['foregroundFrameDrawn']);
    });

    test('reporting a frame does not fail with nothing listening', () async {
      // Android has no cover to lift and does not answer this one.
      await expectLater(
        const AppLockHostChannel().foregroundFrameDrawn(),
        completes,
      );
    });

    test('tells the host whether the lock is enabled', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });

      await const AppLockHostChannel().setLockEnabled(enabled: true);
      await const AppLockHostChannel().setLockEnabled(enabled: false);

      expect(calls.map((c) => c.method), ['setLockEnabled', 'setLockEnabled']);
      expect(calls.map((c) => c.arguments), [
        {'enabled': true},
        {'enabled': false},
      ]);
    });

    test('does not fail on a host with nothing listening', () async {
      // A host test, a desktop build, or a host whose half has not been added
      // yet. The lock itself does not depend on the answer.
      await expectLater(
        const AppLockHostChannel().setLockEnabled(enabled: true),
        completes,
      );
    });

    test('does not fail when the host reports an error', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );

      await expectLater(
        const AppLockHostChannel().setLockEnabled(enabled: true),
        completes,
      );
    });
  });
}
