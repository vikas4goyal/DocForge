/// The security guarantees, asserted directly against the source tree.
///
/// These are the ones a feature test cannot make on its own: they are claims
/// about what the *whole* application does and does not do, and they hold only
/// as long as nobody adds the offending line anywhere. Scanning the source is
/// the only check that stays true for code no test happens to walk.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every Dart source file under `lib/`, excluding generated output.
Iterable<File> _sources() sync* {
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File) continue;
    if (!entity.path.endsWith('.dart')) continue;
    if (entity.path.endsWith('.g.dart')) continue;
    if (entity.path.endsWith('.freezed.dart')) continue;
    yield entity;
  }
}

void main() {
  group('nothing leaves the device on its own', () {
    test('no feature opens an HTTP client or uses Dio', () {
      // Dio is declared in pubspec for a future cloud-sync layer, and this is
      // what keeps that future from arriving by accident. The exception list is
      // empty on purpose: no feature has any reason to reach the network today.
      final offenders = <String>[];

      for (final file in _sources()) {
        final code = file.readAsStringSync();
        if (code.contains('package:dio') ||
            code.contains('package:http/') ||
            code.contains('HttpClient(')) {
          offenders.add(file.path);
        }
      }

      expect(
        offenders,
        isEmpty,
        reason: 'these files can reach the network: $offenders',
      );
    });

    test('no feature writes to shared or external storage', () {
      // The paths that would take a document out of app-private storage on
      // Android. `getApplicationDocumentsDirectory` and
      // `getApplicationCacheDirectory` are the two that stay private.
      const forbidden = [
        'getExternalStorageDirectory',
        'getExternalStorageDirectories',
        'getDownloadsDirectory',
        '/sdcard/',
        'Environment.getExternalStorage',
      ];

      final offenders = <String>[];

      for (final file in _sources()) {
        final code = file.readAsStringSync();
        for (final path in forbidden) {
          // The export path deliberately writes wherever the user pointed the
          // system picker, which is a user-initiated action rather than a
          // storage-location decision DocScanly makes.
          if (code.contains(path)) offenders.add('${file.path}: $path');
        }
      }

      expect(offenders, isEmpty);
    });
  });

  group('secrets go to secure storage only', () {
    test('no preference key lives in the secure namespace, or vice versa', () {
      final keys = File(
        'lib/core/storage/storage_keys.dart',
      ).readAsStringSync();

      // The two namespaces are what makes a misplaced secret greppable. A
      // secure key under `settings.` would end up in an unprotected file.
      expect(keys, contains("static const appLockEnabled = 'secure."));
      expect(keys, contains("pdfPasswordPrefix = 'secure."));
      expect(keys, isNot(contains("themeMode = 'secure.")));
    });

    test('nothing writes a PDF password through the preference store', () {
      // The type system already prevents it — `SecureStore` and
      // `PreferenceStore` are different types — and this catches the case where
      // someone widens one of them.
      final offenders = <String>[];

      for (final file in _sources()) {
        final code = file.readAsStringSync();

        final touchesPasswordKey = code.contains(
          'SecureStorageKeys.pdfPassword',
        );
        final touchesPreferences =
            code.contains('PreferenceStore') ||
            code.contains('SharedPreferences');

        if (touchesPasswordKey && touchesPreferences) {
          offenders.add(file.path);
        }
      }

      expect(offenders, isEmpty);
    });

    test('no secret is written to a log line', () {
      // `print` and `debugPrint` are absent from `lib/` entirely, which is the
      // only version of this rule that cannot be got subtly wrong.
      final offenders = <String>[];

      for (final file in _sources()) {
        final code = file.readAsStringSync();
        for (final line in code.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.startsWith('//')) continue;
          // A *call* to the top-level function, not a method that happens to
          // be named `print` — the lookbehind excludes `cubit.print(...)`, and
          // the declaration check excludes `Future<void> print()`. Both would
          // otherwise be false positives that trained everyone to ignore this
          // test.
          if (RegExp(r'(?<![\w.])(print|debugPrint)\s*\(').hasMatch(trimmed) &&
              !RegExp(
                r'(Future<\w*>|void)\s+(print|debugPrint)\s*\(',
              ).hasMatch(trimmed)) {
            offenders.add('${file.path}: $trimmed');
          }
        }
      }

      expect(
        offenders,
        isEmpty,
        reason: 'logging in lib/ risks printing a secret: $offenders',
      );
    });

    test('the app-lock flag is never read from preferences', () {
      final settings = File(
        'lib/features/app_settings/infrastructure/repositories/'
        'preference_settings_repository.dart',
      ).readAsStringSync();

      // It is read through an injected reader that goes to secure storage; a
      // preference key for it would be flippable on a rooted device.
      expect(settings, isNot(contains('appLockEnabled')));
      expect(settings, contains('isAppLockEnabled'));
    });
  });

  group('the Android host can show the unlock prompt', () {
    // Every other lock test substitutes the authenticator, so none of them
    // notices when the real one can never succeed. Both of these are
    // `local_auth` setup requirements that fail only at runtime.
    test('the activity is a FragmentActivity', () {
      final activity = File(
        'android/app/src/main/kotlin/com/bruxkey/docscanly/MainActivity.kt',
      ).readAsStringSync();

      expect(
        activity,
        contains('class MainActivity : FlutterFragmentActivity()'),
        reason: 'local_auth refuses to authenticate from any other activity.',
      );
    });

    test('every activity theme has an AppCompat parent', () {
      final themes = Directory('android/app/src/main/res')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('styles.xml'))
          .toList();
      expect(themes, isNotEmpty);

      for (final file in themes) {
        final parents = RegExp(
          r'<style name="(?:Launch|Normal)Theme" parent="([^"]+)"',
        ).allMatches(file.readAsStringSync()).map((match) => match.group(1));

        expect(
          parents,
          allOf(hasLength(2), everyElement(startsWith('Theme.AppCompat'))),
          reason: '${file.path}: the prompt crashes on Android 8 and below.',
        );
      }
    });

    test('the activity hides the Recents preview while the lock is on', () {
      final activity = File(
        'android/app/src/main/kotlin/com/bruxkey/docscanly/MainActivity.kt',
      ).readAsStringSync();

      // Dart cannot do this: Android takes the Recents picture after Flutter
      // has stopped drawing, so the open document would be in it.
      expect(activity, contains('com.bruxkey.docscanly/app_lock'));
      expect(activity, contains('setRecentsScreenshotEnabled('));
      expect(activity, contains('FLAG_SECURE'));
    });
  });

  group('the lock stands in front of the whole application', () {
    // What the lock hides is tested with real widgets in
    // `lock_navigation_test.dart`. These hold the wiring those tests cannot
    // see: that the running application is actually built that way, and that
    // nobody quietly puts back the arrangement it replaced.
    test('the root widget lays the lock over the router', () {
      final root = File('lib/app/app.dart').readAsStringSync();

      // In `builder`, so it wraps everything every navigator shows — pages,
      // dialogues and sheets alike. A lock mounted below the router is one a
      // dialogue can sit on top of.
      expect(
        root,
        matches(
          RegExp(r'builder:\s*\(context, child\)\s*=>\s*AppLockShield\('),
        ),
        reason: 'the lock must wrap the router\'s whole output.',
      );
      expect(
        root,
        contains('required this.lockGate'),
        reason: 'an application built without its lock shows every document.',
      );
    });

    test('the root widget is the only application the composition builds', () {
      // A second `MaterialApp.router` would be an application with no lock in
      // front of it.
      final offenders = <String>[];
      for (final file in _sources()) {
        if (file.path == 'lib/app/app.dart') continue;
        if (file.readAsStringSync().contains('MaterialApp.router(')) {
          offenders.add(file.path);
        }
      }

      expect(
        offenders,
        isEmpty,
        reason: 'these build a router with no lock over it: $offenders',
      );
    });

    test('the lock is not a route, and the router does not enforce it', () {
      // A lock that redirects replaces the page stack, so every re-lock threw
      // away what the user was doing. It also left a location that could be
      // navigated to, and from, like any other.
      for (final path in [
        'lib/app/router/app_router.dart',
        'lib/app/router/app_routes.dart',
        'lib/app/router/route_gates.dart',
      ]) {
        final code = File(path).readAsStringSync();

        expect(code, isNot(contains("'/unlock'")), reason: path);
        expect(code, isNot(contains('isLocked ?')), reason: path);
        expect(code, isNot(contains('lockGate.isLocked')), reason: path);
      }
    });

    test('the application is hidden, never rebuilt, while locked', () {
      final shield = File(
        'lib/features/app_security/presentation/widgets/app_lock_shield.dart',
      ).readAsStringSync();

      // Each of these closes a different way in: the eye and the finger, the
      // screen reader, and the keyboard.
      expect(shield, contains('Offstage(offstage: hidden'));
      expect(shield, contains('ExcludeSemantics('));
      expect(shield, contains('ExcludeFocus('));
      // And the system back action, which goes to whoever claims it first.
      expect(shield, contains('didPopRoute()'));
    });

    test('the application re-locks as it is hidden, from memory', () {
      final observer = File(
        'lib/features/app_security/presentation/widgets/app_lock_observer.dart',
      ).readAsStringSync();
      expect(observer, contains('case AppLifecycleState.hidden:'));
      expect(observer, contains('case AppLifecycleState.paused:'));

      // `lock` must not wait for anything: the application gets no further
      // turn once it has been hidden. Checked on the method's own body.
      final gate = File(
        'lib/features/app_security/application/usecases/app_lock_usecases.dart',
      ).readAsStringSync();
      final lock = RegExp(
        r'Future<void> lock\(\) (async )?\{[^}]*\}',
      ).firstMatch(gate);
      expect(lock, isNotNull, reason: 'AppLockGateImpl.lock was not found.');
      expect(lock!.group(0), isNot(contains('await')));
      expect(lock.group(0), isNot(contains('async')));
    });
  });

  group('the iOS host keeps the document out of the app switcher', () {
    // Flutter stops drawing when the application is hidden, so the lock screen
    // is not in the picture the system takes. Only the host can cover it, and
    // nothing on the Dart side notices if the host half goes missing.
    final scene = File('ios/Runner/SceneDelegate.swift').readAsStringSync();

    test('it listens on the channel the application reports on', () {
      final channel = File(
        'lib/features/app_security/infrastructure/datasource/'
        'app_lock_host_channel.dart',
      ).readAsStringSync();

      for (final shared in [
        'com.bruxkey.docscanly/app_lock',
        'setLockEnabled',
        '"enabled"',
      ]) {
        expect(scene, contains(shared), reason: 'missing from the iOS host.');
        expect(
          channel,
          contains(shared.replaceAll('"', "'")),
          reason: 'the two sides must use the same words.',
        );
      }
    });

    test('it covers the window as the scene stops being active', () {
      expect(scene, contains('override func sceneWillResignActive'));
      expect(scene, contains('override func sceneDidBecomeActive'));
      expect(scene, contains('showPrivacyCover()'));
      expect(scene, contains('hidePrivacyCover()'));

      // Every override hands on to Flutter's own delegate. One that did not
      // would stop the engine hearing that the application had been paused,
      // and the lock would then never engage at all.
      expect(scene, contains('super.sceneWillResignActive(scene)'));
      expect(scene, contains('super.sceneDidBecomeActive(scene)'));
      expect(
        scene,
        contains('super.scene(scene, willConnectTo: session, options:'),
      );
    });
  });

  group('the domain layer stays pure', () {
    test('no domain file imports a plugin', () {
      // A plugin in the domain layer is a rule that cannot be tested without a
      // device, which is how untestable business logic gets in.
      const plugins = [
        'package:camera/',
        'package:local_auth/',
        'package:pdfrx/',
        'package:image_picker/',
        'package:file_picker/',
        'package:share_plus/',
        'package:printing/',
        'package:isar_community/',
        'package:shared_preferences/',
        'package:flutter_secure_storage/',
      ];

      final offenders = <String>[];

      for (final file in _sources()) {
        if (!file.path.contains('/domain/')) continue;

        final code = file.readAsStringSync();
        for (final plugin in plugins) {
          if (code.contains(plugin)) offenders.add('${file.path}: $plugin');
        }
      }

      expect(offenders, isEmpty);
    });
  });
}
