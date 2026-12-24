/// Tests for the application-lock domain, repositories and use cases.
///
/// The biometric plugin does not load in the host test VM, so what each
/// outcome *means* — retry, send to settings, stay locked — is verified here or
/// nowhere until the app runs on a device.
library;

import 'dart:async';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/features/app_security/application/usecases/app_lock_usecases.dart';
import 'package:doc_scanly/features/app_security/domain/app_lock.dart';
import 'package:doc_scanly/features/app_security/domain/repositories/app_lock_repository.dart';
import 'package:doc_scanly/features/app_security/infrastructure/repositories/local_auth_authenticator.dart';
import 'package:flutter_test/flutter_test.dart';

/// A secure store whose every operation fails.
class _UnavailableSecureStore implements SecureStore {
  @override
  Future<Result<String?>> read(String key) async =>
      const Result<String?>.failure(Failure.secureStorageUnavailable());

  @override
  Future<Result<void>> write(String key, String value) async =>
      const Result<void>.failure(Failure.secureStorageUnavailable());

  @override
  Future<Result<void>> delete(String key) async =>
      const Result<void>.failure(Failure.secureStorageUnavailable());
}

void main() {
  group('AppLockRules', () {
    test('every outcome except success has something to say', () {
      expect(AppLockRules.messageFor(AuthOutcome.succeeded), isNull);

      for (final outcome in [
        AuthOutcome.rejected,
        AuthOutcome.notEnrolled,
        AuthOutcome.error,
      ]) {
        expect(
          AppLockRules.messageFor(outcome),
          isNotEmpty,
          reason: '${outcome.name} must explain itself',
        );
      }
    });

    test('a rejection mentions the passcode fallback', () {
      // The user whose fingerprint will not read needs to know there is another
      // way in.
      expect(
        AppLockRules.messageFor(AuthOutcome.rejected),
        contains('passcode'),
      );
    });

    test('nothing enrolled cannot be retried here', () {
      // Only the system settings can resolve it; a retry button would be inert.
      expect(AppLockRules.canRetry(AuthOutcome.notEnrolled), isFalse);
      expect(AppLockRules.needsDeviceSetup(AuthOutcome.notEnrolled), isTrue);
    });

    test('a rejection and an error can both be retried', () {
      expect(AppLockRules.canRetry(AuthOutcome.rejected), isTrue);
      expect(AppLockRules.canRetry(AuthOutcome.error), isTrue);
      expect(AppLockRules.needsDeviceSetup(AuthOutcome.rejected), isFalse);
    });

    test('an unknown status hides content', () {
      // The safe answer before the configuration has been read. Guessing the
      // other way shows a document list for a frame behind an enabled lock.
      expect(AppLockRules.hidesContent(AppLockStatus.unknown), isTrue);
      expect(AppLockRules.isResolved(AppLockStatus.unknown), isFalse);
    });

    test('only the unlocked status reveals content', () {
      expect(AppLockRules.hidesContent(AppLockStatus.unlocked), isFalse);
      expect(AppLockRules.hidesContent(AppLockStatus.locked), isTrue);
      expect(AppLockRules.hidesContent(AppLockStatus.authenticating), isTrue);
    });

    test('the lock engages only when enabled and unauthenticated', () {
      expect(
        AppLockRules.shouldLock(isEnabled: true, isSessionAuthenticated: false),
        isTrue,
      );
      expect(
        AppLockRules.shouldLock(isEnabled: true, isSessionAuthenticated: true),
        isFalse,
      );
      expect(
        AppLockRules.shouldLock(
          isEnabled: false,
          isSessionAuthenticated: false,
        ),
        isFalse,
      );
    });

    test('each outcome maps to a distinguishable failure', () {
      final rejected = AppLockRules.failureFor(AuthOutcome.rejected);
      final notEnrolled = AppLockRules.failureFor(AuthOutcome.notEnrolled);
      final error = AppLockRules.failureFor(AuthOutcome.error);

      expect((rejected as AuthFailure).rejected, isTrue);
      expect((notEnrolled as AuthFailure).notEnrolled, isTrue);
      expect((error as AuthFailure).rejected, isFalse);
      expect(error.notEnrolled, isFalse);
    });

    test('the prompt reason names what is being unlocked', () {
      // It appears inside the system dialogue, where "authenticate" alone tells
      // the user nothing about what they are authorising.
      expect(AppLockRules.promptReason, contains('DocScanly'));
      expect(AppLockRules.changeLockReason, isNot(AppLockRules.promptReason));
    });
  });

  group('SecureAppLockConfiguration', () {
    test('an unset lock is off, not a failure', () async {
      final configuration = SecureAppLockConfiguration(InMemorySecureStore());

      expect((await configuration.isEnabled()).valueOrNull, isFalse);
    });

    test('round-trips being enabled', () async {
      final configuration = SecureAppLockConfiguration(InMemorySecureStore());

      await configuration.setEnabled(enabled: true);

      expect((await configuration.isEnabled()).valueOrNull, isTrue);
    });

    test('disabling removes the stored value', () async {
      final store = InMemorySecureStore();
      final configuration = SecureAppLockConfiguration(store);

      await configuration.setEnabled(enabled: true);
      await configuration.setEnabled(enabled: false);

      final stored = await store.read(SecureStorageKeys.appLockEnabled);
      expect(stored.valueOrNull, isNull);
    });

    test('stores the flag in secure storage, not preferences', () async {
      // A flag in an unprotected file can be flipped on a rooted device, which
      // would disable the lock without authenticating.
      final store = InMemorySecureStore();

      await SecureAppLockConfiguration(store).setEnabled(enabled: true);

      final stored = await store.read(SecureStorageKeys.appLockEnabled);
      expect(stored.valueOrNull, 'true');
      expect(SecureStorageKeys.appLockEnabled, startsWith('secure.'));
    });

    test('reports a secure-storage failure rather than guessing', () async {
      final configuration = SecureAppLockConfiguration(
        _UnavailableSecureStore(),
      );

      expect(await configuration.isEnabled(), isA<Failed<bool>>());
    });
  });

  group('IsAppLockEnabled', () {
    test('reports what is stored', () async {
      expect(
        await IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true))(),
        isTrue,
      );
      expect(await IsAppLockEnabled(InMemoryAppLockConfiguration())(), isFalse);
    });

    test('degrades to locked when the configuration cannot be read', () async {
      // The safe direction: guessing "unlocked" would open the library on a
      // device where the user had turned the lock on.
      final enabled = await IsAppLockEnabled(
        InMemoryAppLockConfiguration(
          failure: const Failure.secureStorageUnavailable(),
        ),
      )();

      expect(enabled, isTrue);
    });
  });

  group('AuthenticateAppLock', () {
    test('passes the unlock reason to the prompt', () async {
      final authenticator = FakeDeviceAuthenticator();

      await AuthenticateAppLock(authenticator)();

      expect(authenticator.prompts.single, AppLockRules.promptReason);
    });

    test('reports each outcome unchanged', () async {
      for (final outcome in AuthOutcome.values) {
        final result = await AuthenticateAppLock(
          FakeDeviceAuthenticator(outcome: outcome),
        )();

        expect(result, outcome);
      }
    });
  });

  group('SetAppLockEnabled', () {
    test('enabling requires authentication first', () async {
      final authenticator = FakeDeviceAuthenticator();
      final configuration = InMemoryAppLockConfiguration();

      await SetAppLockEnabled(authenticator, configuration)(enabled: true);

      expect(authenticator.prompts.single, AppLockRules.changeLockReason);
      expect(configuration.enabled, isTrue);
    });

    test('disabling also requires authentication', () async {
      // Requiring it only to enable would let anyone holding an unlocked phone
      // switch the lock off — precisely what the lock exists for.
      final authenticator = FakeDeviceAuthenticator();
      final configuration = InMemoryAppLockConfiguration(enabled: true);

      await SetAppLockEnabled(authenticator, configuration)(enabled: false);

      expect(authenticator.prompts, hasLength(1));
      expect(configuration.enabled, isFalse);
    });

    test('a rejected attempt changes nothing', () async {
      final configuration = InMemoryAppLockConfiguration();

      final result = await SetAppLockEnabled(
        FakeDeviceAuthenticator(outcome: AuthOutcome.rejected),
        configuration,
      )(enabled: true);

      expect((result as Success<AuthOutcome>).value, AuthOutcome.rejected);
      expect(configuration.enabled, isFalse);
    });

    test('refuses to enable when the device has nothing enrolled', () async {
      // The lock would be one nobody could open. Reported before prompting, so
      // the user gets an explanation rather than a dialogue that fails.
      final authenticator = FakeDeviceAuthenticator(available: false);
      final configuration = InMemoryAppLockConfiguration();

      final result = await SetAppLockEnabled(authenticator, configuration)(
        enabled: true,
      );

      expect((result as Success<AuthOutcome>).value, AuthOutcome.notEnrolled);
      expect(authenticator.prompts, isEmpty);
      expect(configuration.enabled, isFalse);
    });

    test(
      'surfaces a secure-storage failure rather than swallowing it',
      () async {
        final result = await SetAppLockEnabled(
          FakeDeviceAuthenticator(),
          InMemoryAppLockConfiguration(
            failure: const Failure.secureStorageUnavailable(),
          ),
        )(enabled: true);

        expect(result, isA<Failed<AuthOutcome>>());
      },
    );
  });

  group('ForgetDocumentPassword', () {
    test('removes the stored password', () async {
      final store = InMemorySecureStore();
      await store.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');

      await ForgetDocumentPassword(store)('a');

      expect(
        (await store.read(SecureStorageKeys.pdfPassword('a'))).valueOrNull,
        isNull,
      );
    });

    test('forgetting a document that had no password succeeds', () async {
      // The common case: most documents are unprotected, and a purge must not
      // fail because there was nothing to delete.
      final result = await ForgetDocumentPassword(InMemorySecureStore())('a');

      expect(result, isA<Success<void>>());
    });

    test('touches only that document’s password', () async {
      final store = InMemorySecureStore();
      await store.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');
      await store.write(SecureStorageKeys.pdfPassword('b'), 'correcthorse');

      await ForgetDocumentPassword(store)('a');

      expect(
        (await store.read(SecureStorageKeys.pdfPassword('b'))).valueOrNull,
        'correcthorse',
      );
    });
  });

  group('AppLockGateImpl', () {
    test('is locked before the configuration has been read', () async {
      // The first frame can be asked for before the secure read has finished.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration()),
      );
      addTearDown(gate.dispose);

      expect(gate.status, AppLockStatus.unknown);
      expect(gate.isLocked, isTrue);
    });

    test('settles to unlocked when the lock is off', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration()),
      );
      addTearDown(gate.dispose);

      await gate.load();

      expect(gate.isLocked, isFalse);
    });

    test('settles to locked when the lock is on', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);

      await gate.load();

      expect(gate.isLocked, isTrue);
    });

    test('unlocks once the session authenticates', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);

      await gate.load();
      gate.markUnlocked();

      expect(gate.isLocked, isFalse);
    });

    test('locks again on resume when the lock is enabled', () async {
      // A launch-only check would let a backgrounded, unlocked session be
      // resumed by whoever picks the phone up.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);

      await gate.load();
      gate.markUnlocked();
      await gate.lock();

      expect(gate.isLocked, isTrue);
    });

    test('does not lock on resume when the lock is disabled', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration()),
      );
      addTearDown(gate.dispose);

      await gate.load();
      await gate.lock();

      expect(gate.isLocked, isFalse);
    });

    test('locks before lock() returns, without being awaited', () async {
      // The application is told it is being hidden and gets no further turn
      // before its picture is taken. A lock that first went to read secure
      // storage would engage after that moment, not at it.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);
      await gate.load();
      gate.markUnlocked();
      // Deliberately not awaited.
      unawaited(gate.lock());

      expect(gate.isLocked, isTrue);
    });

    test('announces the lock before lock() returns', () async {
      // The lock screen is asked for by this event. Delivered a turn later, a
      // frame could still be drawn of whatever was on screen.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);
      await gate.load();
      gate.markUnlocked();

      final emitted = <bool>[];
      final subscription = gate.lockChanges.listen(emitted.add);
      addTearDown(subscription.cancel);

      unawaited(gate.lock());

      expect(emitted, [true]);
    });

    test('answers lock() from memory, not from storage', () async {
      final configuration = _CountingConfiguration(enabled: true);
      final gate = AppLockGateImpl(IsAppLockEnabled(configuration));
      addTearDown(gate.dispose);
      await gate.load();
      final readsAfterLoad = configuration.reads;

      gate.markUnlocked();
      await gate.lock();
      gate.markUnlocked();
      await gate.lock();

      expect(configuration.reads, readsAfterLoad);
      expect(gate.isLocked, isTrue);
    });

    test('locks when asked before the setting has been read', () async {
      // Not knowing whether the lock is on is not the same as it being off.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration()),
      );
      addTearDown(gate.dispose);

      expect(gate.isEnabled, isTrue);
      await gate.lock();

      expect(gate.isLocked, isTrue);
    });

    test('treats a setting that cannot be read as an enabled lock', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(
          InMemoryAppLockConfiguration(
            failure: const Failure.secureStorageUnavailable(),
          ),
        ),
      );
      addTearDown(gate.dispose);

      await gate.load();
      expect(gate.isLocked, isTrue);
      expect(gate.isEnabled, isTrue);

      gate.markUnlocked();
      await gate.lock();
      expect(gate.isLocked, isTrue);
    });

    test('re-locks from the moment the lock is turned on', () async {
      // The setting used to be re-read from storage on every resume. Answered
      // from memory instead, the gate has to be told when it changes, or a lock
      // enabled this session would not engage until the next launch.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration()),
      );
      addTearDown(gate.dispose);
      await gate.load();

      gate.setEnabled(enabled: true);

      // Whoever turned it on has just authenticated: the session stays open.
      expect(gate.isLocked, isFalse);

      await gate.lock();
      expect(gate.isLocked, isTrue);
    });

    test('stops re-locking from the moment the lock is turned off', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);
      await gate.load();
      gate
        ..markUnlocked()
        ..setEnabled(enabled: false);

      await gate.lock();

      expect(gate.isLocked, isFalse);
    });

    test('turning the lock off opens a locked session', () async {
      // A lock that no longer exists has nothing left to hide, and nothing
      // would ever take its screen away again.
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);
      await gate.load();
      expect(gate.isLocked, isTrue);

      gate.setEnabled(enabled: false);

      expect(gate.isLocked, isFalse);
    });

    test(
      'tells the host whether the lock is on, and each time it changes',
      () async {
        final reported = <bool>[];
        final gate = AppLockGateImpl(
          IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
          onEnabledChanged: reported.add,
        );
        addTearDown(gate.dispose);

        // Nothing before the setting is known: a guess sent to the host would
        // either blank the app switcher for a user with no lock or, worse,
        // uncover it for one who has.
        gate.reportEnabled();
        expect(reported, isEmpty);

        await gate.load();
        expect(reported, [true]);

        gate.setEnabled(enabled: false);
        expect(reported, [true, false]);

        // Repeated on request, for a host that missed it.
        gate.reportEnabled();
        expect(reported, [true, false, false]);
      },
    );

    test(
      'tells the host the lock is on when the setting cannot be read',
      () async {
        final reported = <bool>[];
        final gate = AppLockGateImpl(
          IsAppLockEnabled(
            InMemoryAppLockConfiguration(
              failure: const Failure.secureStorageUnavailable(),
            ),
          ),
          onEnabledChanged: reported.add,
        );
        addTearDown(gate.dispose);

        await gate.load();

        expect(reported, [true]);
      },
    );

    test('emits only when locked-ness actually changes', () async {
      final gate = AppLockGateImpl(
        IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
      );
      addTearDown(gate.dispose);

      final emitted = <bool>[];
      final subscription = gate.lockChanges.listen(emitted.add);

      await gate.load();
      gate
        ..markUnlocked()
        // Already unlocked — nothing has to be rebuilt.
        ..markUnlocked();
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(emitted, [false]);
    });

    group('while the lock is being turned on', () {
      // Secure storage answers a moment after it is asked. The application
      // can be hidden in that moment, and the gate still holds the old
      // setting then.
      Future<({AppLockGateImpl gate, List<bool> reported})> build() async {
        final reported = <bool>[];
        final gate = AppLockGateImpl(
          IsAppLockEnabled(InMemoryAppLockConfiguration()),
          onEnabledChanged: reported.add,
        );
        addTearDown(gate.dispose);
        await gate.load();
        reported.clear();
        return (gate: gate, reported: reported);
      }

      test('hiding the application locks it once the write lands', () async {
        final (:gate, reported: _) = await build();

        gate.willSetEnabled(enabled: true);
        await gate.lock();
        // Not yet: the write may still fail, and then there is no lock.
        expect(gate.isLocked, isFalse);

        gate.setEnabled(enabled: true);

        expect(gate.isLocked, isTrue);
      });

      test('staying in the application leaves the session open', () async {
        final (:gate, reported: _) = await build();

        gate
          ..willSetEnabled(enabled: true)
          ..setEnabled(enabled: true);

        expect(gate.isLocked, isFalse);
      });

      test('a write that fails leaves nothing locked', () async {
        final (:gate, reported: _) = await build();

        gate.willSetEnabled(enabled: true);
        await gate.lock();
        gate.didNotSetEnabled();

        expect(gate.isLocked, isFalse);
        // And nothing is left over for a later, successful attempt.
        gate
          ..willSetEnabled(enabled: true)
          ..setEnabled(enabled: true);
        expect(gate.isLocked, isFalse);
      });

      test('the host is told at once, and corrected if it fails', () async {
        // The app switcher's picture is taken when the application is hidden,
        // which can be before storage has answered.
        final (:gate, :reported) = await build();

        gate.willSetEnabled(enabled: true);
        expect(reported, [true]);

        gate.didNotSetEnabled();
        expect(reported, [true, false]);
      });

      test('turning the lock off is not announced early', () async {
        final reported = <bool>[];
        final gate = AppLockGateImpl(
          IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: true)),
          onEnabledChanged: reported.add,
        );
        addTearDown(gate.dispose);
        await gate.load();
        gate.markUnlocked();
        reported.clear();

        gate.willSetEnabled(enabled: false);
        expect(reported, isEmpty);

        // Hidden before the write lands: the lock is still on, so it locks.
        await gate.lock();
        expect(gate.isLocked, isTrue);
      });
    });
  });
  group('ObservedAppLockConfiguration', () {
    test('reports a change once it has been stored', () async {
      final stored = InMemoryAppLockConfiguration();
      final changes = <bool>[];
      final observed = ObservedAppLockConfiguration(
        stored,
        onChanged: ({required enabled}) => changes.add(enabled),
      );

      await observed.setEnabled(enabled: true);
      await observed.setEnabled(enabled: false);

      expect(changes, [true, false]);
      expect(stored.enabled, isFalse);
    });

    test('reports nothing when the change could not be stored', () async {
      // The gate must go on believing what is actually on disk. Told of a
      // change that did not happen, it would stop re-locking for a lock that
      // is still enabled.
      final changes = <bool>[];
      final observed = ObservedAppLockConfiguration(
        InMemoryAppLockConfiguration(
          enabled: true,
          failure: const Failure.secureStorageUnavailable(),
        ),
        onChanged: ({required enabled}) => changes.add(enabled),
      );

      final written = await observed.setEnabled(enabled: false);

      expect(written.isFailure, isTrue);
      expect(changes, isEmpty);
    });

    test('announces a change before storing it', () async {
      final stored = InMemoryAppLockConfiguration();
      final events = <String>[];
      final observed = ObservedAppLockConfiguration(
        stored,
        onWriting: ({required enabled}) =>
            events.add('writing $enabled, stored ${stored.enabled}'),
        onChanged: ({required enabled}) => events.add('changed $enabled'),
        onWriteFailed: () => events.add('failed'),
      );

      await observed.setEnabled(enabled: true);

      expect(events, ['writing true, stored false', 'changed true']);
    });

    test('says so when an announced change was not stored', () async {
      final events = <String>[];
      final observed = ObservedAppLockConfiguration(
        InMemoryAppLockConfiguration(
          failure: const Failure.secureStorageUnavailable(),
        ),
        onWriting: ({required enabled}) => events.add('writing $enabled'),
        onChanged: ({required enabled}) => events.add('changed $enabled'),
        onWriteFailed: () => events.add('failed'),
      );

      await observed.setEnabled(enabled: true);

      expect(events, ['writing true', 'failed']);
    });

    test(
      'a lock turned on as the application is hidden engages at once',
      () async {
        // The whole chain, with storage that answers late: the application is
        // hidden between the request to store and its answer.
        final stored = _SlowConfiguration();
        final gate = AppLockGateImpl(IsAppLockEnabled(stored));
        addTearDown(gate.dispose);
        await gate.load();
        final setEnabled = SetAppLockEnabled(
          FakeDeviceAuthenticator(),
          ObservedAppLockConfiguration(
            stored,
            onChanged: gate.setEnabled,
            onWriting: gate.willSetEnabled,
            onWriteFailed: gate.didNotSetEnabled,
          ),
        );

        final enabling = setEnabled(enabled: true);
        await stored.writeStarted.future;
        await gate.lock();
        stored.finishWrite.complete();
        await enabling;

        expect(gate.isLocked, isTrue);
      },
    );

    test('reads through to what is stored', () async {
      final observed = ObservedAppLockConfiguration(
        InMemoryAppLockConfiguration(enabled: true),
        onChanged: ({required enabled}) {},
      );

      expect((await observed.isEnabled()).valueOrNull, isTrue);
    });

    test(
      'turning the lock on through settings makes the gate re-lock',
      () async {
        // The whole chain, as the composition root wires it: the settings use
        // case writes through the observed configuration, and the gate hears.
        final stored = InMemoryAppLockConfiguration();
        final gate = AppLockGateImpl(IsAppLockEnabled(stored));
        addTearDown(gate.dispose);
        await gate.load();
        final setEnabled = SetAppLockEnabled(
          FakeDeviceAuthenticator(),
          ObservedAppLockConfiguration(stored, onChanged: gate.setEnabled),
        );

        await gate.lock();
        expect(gate.isLocked, isFalse);

        await setEnabled(enabled: true);
        await gate.lock();

        expect(gate.isLocked, isTrue);
      },
    );
  });
}

/// Stores the setting only when told to, like storage that answers late.
class _SlowConfiguration implements AppLockConfiguration {
  bool enabled = false;

  /// Completes when a write has been asked for.
  final writeStarted = Completer<void>();

  /// Complete it to let that write finish.
  final finishWrite = Completer<void>();

  @override
  Future<Result<bool>> isEnabled() async => Result<bool>.success(enabled);

  @override
  Future<Result<void>> setEnabled({required bool enabled}) async {
    writeStarted.complete();
    await finishWrite.future;
    this.enabled = enabled;
    return const Result<void>.success(null);
  }
}

/// Counts how often the stored setting is read.
class _CountingConfiguration implements AppLockConfiguration {
  _CountingConfiguration({required this.enabled});

  bool enabled;

  /// How many times [isEnabled] has been called.
  int reads = 0;

  @override
  Future<Result<bool>> isEnabled() async {
    reads++;
    return Result<bool>.success(enabled);
  }

  @override
  Future<Result<void>> setEnabled({required bool enabled}) async {
    this.enabled = enabled;
    return const Result<void>.success(null);
  }
}
