/// Use cases for the application lock.
library;

import 'dart:async';

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/features/app_security/domain/app_lock.dart';
import 'package:doc_scanly/features/app_security/domain/repositories/app_lock_repository.dart';

/// Authenticates the current session.
class AuthenticateAppLock {
  /// Creates the use case.
  const AuthenticateAppLock(this._authenticator);

  final DeviceAuthenticator _authenticator;

  /// Prompts for authentication and reports what happened.
  ///
  /// [reason] is shown inside the system dialogue; it differs between unlocking
  /// the app and confirming a change to the lock, and the user is entitled to
  /// know which one they are being asked about.
  Future<AuthOutcome> call({String reason = AppLockRules.promptReason}) =>
      _authenticator.authenticate(reason: reason);
}

/// Turns the lock on or off.
class SetAppLockEnabled {
  /// Creates the use case.
  const SetAppLockEnabled(this._authenticator, this._configuration);

  final DeviceAuthenticator _authenticator;
  final AppLockConfiguration _configuration;

  /// Enables or disables the lock, after confirming who is asking.
  ///
  /// Authentication comes first in **both** directions. Requiring it only to
  /// enable would let anyone holding an unlocked phone switch the lock off,
  /// which is precisely the situation the lock exists for — and the spec
  /// requires confirmation to disable explicitly.
  ///
  /// Returns the outcome rather than a bare success, so the caller can tell
  /// "you were rejected" from "this device has nothing set up", which need
  /// different messages.
  Future<Result<AuthOutcome>> call({required bool enabled}) async {
    if (enabled) {
      // Enabling on a device with nothing enrolled would produce a lock nobody
      // can open. Checked before prompting, so the user gets an explanation
      // rather than a dialogue that fails.
      final available = await _authenticator.isAvailable;
      if (!available) {
        return const Result<AuthOutcome>.success(AuthOutcome.notEnrolled);
      }
    }

    final outcome = await _authenticator.authenticate(
      reason: AppLockRules.changeLockReason,
    );

    if (outcome != AuthOutcome.succeeded) {
      return Result<AuthOutcome>.success(outcome);
    }

    final written = await _configuration.setEnabled(enabled: enabled);

    return switch (written) {
      Success() => const Result<AuthOutcome>.success(AuthOutcome.succeeded),
      // A secure-storage failure is surfaced rather than swallowed: the user
      // asked for the lock and it is not on, and no value is written anywhere
      // insecure as a consolation.
      Failed(:final failure) => Result<AuthOutcome>.failure(failure),
    };
  }
}

/// Reads whether the lock is enabled.
class IsAppLockEnabled {
  /// Creates the use case.
  const IsAppLockEnabled(this._configuration);

  final AppLockConfiguration _configuration;

  /// Whether the lock is on.
  ///
  /// Degrades to *enabled* when secure storage cannot be read. The safe answer
  /// when the configuration is unknown is to lock: guessing the other way would
  /// open the library on a device where the user had turned the lock on.
  Future<bool> call() async {
    final enabled = await _configuration.isEnabled();
    return enabled.valueOrNull ?? true;
  }
}

/// Deletes a document's stored password.
///
/// Called when a document is permanently removed, so a password never outlives
/// the document it protected.
class ForgetDocumentPassword {
  /// Creates the use case.
  const ForgetDocumentPassword(this._secrets);

  final SecureStore _secrets;

  /// Removes any password stored for [documentId].
  ///
  /// Deleting a key that was never written is a success, not a failure: a
  /// document that was never protected has no password to forget, and that is
  /// the common case.
  Future<Result<void>> call(String documentId) async {
    final removed = await _secrets.delete(
      SecureStorageKeys.pdfPassword(documentId),
    );
    if (removed case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    return _secrets.delete(SecureStorageKeys.pdfPasswordRemembered(documentId));
  }
}

/// An [AppLockConfiguration] that reports every change it stores.
///
/// The setting is written from the settings screen, a long way from the gate
/// that has to act on it. Wrapping the configuration both of them are handed
/// means the gate hears about a change from the one place a change can come
/// from, instead of each caller having to remember to tell it.
class ObservedAppLockConfiguration implements AppLockConfiguration {
  /// Creates a configuration over [_inner] that reports to [onChanged].
  const ObservedAppLockConfiguration(
    this._inner, {
    required this.onChanged,
    this.onWriting,
    this.onWriteFailed,
  });

  final AppLockConfiguration _inner;

  /// Called with the new value after it has been stored.
  final void Function({required bool enabled}) onChanged;

  /// Called with the new value just before it is stored.
  ///
  /// Storing takes a moment, and the application can be hidden in that
  /// moment. Whoever acts on the setting needs to know a change is on its way.
  final void Function({required bool enabled})? onWriting;

  /// Called when a value announced through [onWriting] was not stored.
  final void Function()? onWriteFailed;

  @override
  Future<Result<bool>> isEnabled() => _inner.isEnabled();

  @override
  Future<Result<void>> setEnabled({required bool enabled}) async {
    onWriting?.call(enabled: enabled);
    final written = await _inner.setEnabled(enabled: enabled);

    // Only a value that actually landed is reported: after a failed write the
    // old setting is still the stored one, and the gate must keep following it.
    if (written is Success<void>) {
      onChanged(enabled: enabled);
    } else {
      onWriteFailed?.call();
    }

    return written;
  }
}

/// The lock gate the application consults before showing anything.
///
/// Synchronous, because the widget that hides the application asks on every
/// build and cannot await. The state is loaded once at startup and updated on
/// authentication and when the application leaves the foreground — which is
/// exactly why [AppLockStatus.unknown] exists: before the first load the honest
/// answer is "I do not know", and the gate treats that as locked
/// (`design.md` §8).
class AppLockGateImpl implements AppLockGate {
  /// Creates the gate over [_isEnabled].
  ///
  /// [onEnabledChanged] is told whether the lock is enabled as soon as that is
  /// known, and again every time it changes. The host uses it to keep document
  /// content out of the app switcher, which no widget can do: the system takes
  /// its picture of the application after the last frame has been drawn.
  AppLockGateImpl(this._isEnabled, {this.onEnabledChanged});

  final IsAppLockEnabled _isEnabled;

  /// Told whether the lock is enabled, once known and on every change.
  final void Function(bool enabled)? onEnabledChanged;

  // Synchronous, so the lock screen is asked for before `lock` returns. With
  // the usual delivery the request would wait for the next turn of the event
  // loop, and "locked, but nothing has been told yet" is a state in which a
  // frame could still be drawn of whatever was on screen.
  final _changes = StreamController<bool>.broadcast(sync: true);

  AppLockStatus _status = AppLockStatus.unknown;

  /// What the stored setting said the last time it was read or written.
  ///
  /// Null until [load] has finished. Kept here so [lock] never has to wait for
  /// secure storage at the one moment it cannot afford to.
  bool? _enabled;

  /// Whether the lock is being turned on and storage has not answered yet.
  bool _enabling = false;

  /// Whether the application was hidden while [_enabling].
  bool _hiddenWhileEnabling = false;

  /// Where the lock currently stands.
  AppLockStatus get status => _status;

  /// Whether the lock is enabled, as far as this session knows.
  ///
  /// True until the setting has been read: an unknown setting is treated as an
  /// enabled lock, for the same reason an unknown status is treated as locked.
  bool get isEnabled => _enabled ?? true;

  @override
  bool get isLocked => AppLockRules.hidesContent(_status);

  @override
  Stream<bool> get lockChanges => _changes.stream;

  /// Reads the stored configuration and settles the initial status.
  ///
  /// Awaited before the first frame, so nothing ever has to guess.
  Future<void> load() async {
    final enabled = await _isEnabled();
    _enabled = enabled;
    _moveTo(enabled ? AppLockStatus.locked : AppLockStatus.unlocked);
    onEnabledChanged?.call(enabled);
  }

  /// Records that the session has authenticated.
  void markUnlocked() => _moveTo(AppLockStatus.unlocked);

  /// Locks the session again, if the lock is enabled.
  ///
  /// Called as the application leaves the foreground. It takes effect before it
  /// returns: the setting is answered from memory rather than read from secure
  /// storage, because a lock that engaged a moment after the application was
  /// hidden would leave that moment for the previous screen to be seen in. The
  /// future is already complete and exists only so a caller may await it.
  Future<void> lock() {
    if (isEnabled) {
      _moveTo(AppLockStatus.locked);
    } else if (_enabling) {
      // Not locked yet: the write may still fail, and then there is no lock.
      // Remembered, so the lock engages the moment the write is confirmed.
      _hiddenWhileEnabling = true;
    }
    return Future<void>.value();
  }

  /// Records that the stored setting is about to be changed to [enabled].
  ///
  /// Secure storage answers a moment after it is asked. If the application is
  /// hidden in that moment, [lock] still sees the old setting. Without this,
  /// a lock that had just been turned on would let the user's first trip away
  /// from the application pass, and show the documents on their return.
  void willSetEnabled({required bool enabled}) {
    _enabling = enabled;
    _hiddenWhileEnabling = false;

    // The host is told at once. Covering the app switcher's picture for a
    // lock that then fails to turn on costs nothing; leaving it uncovered for
    // one that succeeds shows a document.
    if (enabled) onEnabledChanged?.call(true);
  }

  /// Records that the change announced to [willSetEnabled] was not stored.
  void didNotSetEnabled() {
    final wasEnabling = _enabling;
    _enabling = false;
    _hiddenWhileEnabling = false;

    // Takes back what the host was told in advance.
    if (wasEnabling) reportEnabled();
  }

  /// Records that the stored setting has just been changed to [enabled].
  ///
  /// Whoever changed it authenticated to do so, in either direction. Turning
  /// the lock on therefore leaves this session open, and turning it off opens
  /// it: a lock that no longer exists has nothing left to hide.
  ///
  /// The one exception: the application was hidden while the lock was being
  /// turned on. It has been out of the user's sight since, so it locks now,
  /// as it would have had the setting been stored in time.
  void setEnabled({required bool enabled}) {
    final hiddenMeanwhile = _hiddenWhileEnabling;
    _enabling = false;
    _hiddenWhileEnabling = false;

    _enabled = enabled;
    if (!enabled) {
      _moveTo(AppLockStatus.unlocked);
    } else if (hiddenMeanwhile) {
      _moveTo(AppLockStatus.locked);
    }
    onEnabledChanged?.call(enabled);
  }

  /// Tells [onEnabledChanged] the current setting again.
  ///
  /// The host can miss the first report — it may not be listening yet when the
  /// setting is first read, and it forgets when its window is rebuilt. Repeating
  /// it each time the application comes back costs one message and means a
  /// missed report is corrected instead of lasting the whole session.
  void reportEnabled() {
    final enabled = _enabled;
    if (enabled != null) onEnabledChanged?.call(enabled);
  }

  /// Releases the gate's resources.
  void dispose() => _changes.close();

  void _moveTo(AppLockStatus next) {
    if (_status == next) return;

    final wasLocked = isLocked;
    _status = next;

    // Emitted only on a genuine change of *locked-ness*, so nothing rebuilds
    // for a transition nobody can observe.
    if (wasLocked != isLocked && !_changes.isClosed) _changes.add(isLocked);
  }
}
