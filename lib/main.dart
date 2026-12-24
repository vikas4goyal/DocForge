/// Entry point and visible asynchronous bootstrap for DocScanly.
///
/// Feature wiring remains in [buildDocScanly]. This file only shows
/// progress while composition runs, and exposes a retry state instead of leaving
/// a blank launch screen when composition fails.
library;

import 'dart:async';

import 'package:doc_scanly/app/doc_scanly.dart';
import 'package:material_ui/material_ui.dart';

/// Boots the application.
Future<void> main() async {
  // Required before any plugin is touched — SharedPreferences, secure storage
  // and the Isar directory lookup are all resolved while the application is
  // built.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    BootstrapApp(
      compose: (recompose) => buildDocScanly(onRecompose: recompose),
    ),
  );
}

/// Composes the application.
///
/// The argument is how the composed application asks to be composed again,
/// which it does after moving the library to or from iCloud.
typedef ComposeApplication =
    Future<Widget> Function(Future<void> Function() recompose);

/// Shows progress while the application is composed, then the application.
///
/// A failure is shown with a way to try again, rather than as a launch screen
/// that never goes away.
class BootstrapApp extends StatefulWidget {
  /// Creates the bootstrap over [compose].
  ///
  /// [compose] is a parameter so a test can make composition fail, stall or
  /// succeed on demand; `main` passes [buildDocScanly].
  const BootstrapApp({required this.compose, super.key});

  /// Builds the running application.
  final ComposeApplication compose;

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  late Future<Widget> _application = _composeOnce();

  /// Whether a composition is running right now.
  bool _composing = false;

  /// Whether the application asked to be composed again while one was running.
  bool _composeAgain = false;

  /// Runs one composition, and never a second beside it.
  ///
  /// Two at once would both open the database and both adopt the library
  /// folder. Whichever finished second would fail on the first one's open
  /// database, and since only the newer future is watched, a start that had in
  /// fact succeeded would be reported as a failure.
  Future<Widget> _composeOnce() async {
    _composing = true;
    try {
      return await widget.compose(_recompose);
    } finally {
      _composing = false;
      if (_composeAgain) {
        _composeAgain = false;
        // In a later turn, so this composition's own result is delivered
        // first rather than being replaced while it is still on its way out.
        scheduleMicrotask(_start);
      }
    }
  }

  /// Starts a composition, or leaves it owed when one is already running.
  ///
  /// The follow-up queued by [_composeOnce] runs a turn later, and a request
  /// that arrives in between starts a composition first. Starting the queued
  /// one beside it would break the rule [_composeOnce] exists for, so it is
  /// kept and runs when the running one finishes.
  void _start() {
    if (!mounted) return;
    if (_composing) {
      _composeAgain = true;
      return;
    }
    // A block, not an arrow: an arrow would hand the future back to setState,
    // which takes that for asynchronous work done inside it and asserts.
    setState(() {
      _application = _composeOnce();
    });
  }

  /// Tries again after a failed start.
  ///
  /// Ignored while a composition is running: the button that calls this is not
  /// on screen then, and a tap that raced its removal must not start a second.
  void _retry() {
    if (_composing) return;
    _start();
  }

  /// Composes again at the running application's request.
  ///
  /// The running application stays on screen until its replacement is ready.
  /// A request that arrives mid-composition is not dropped — it was made
  /// because something the composition reads has changed since — and is run as
  /// soon as the current one finishes.
  Future<void> _recompose() async {
    if (_composing) {
      _composeAgain = true;
      return;
    }
    _start();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Widget>(
      future: _application,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.requireData;

        // A retry keeps the previous attempt's error in the snapshot until the
        // new attempt finishes. Treating that as "failed" would leave the
        // error and its button on screen with nothing to show the retry had
        // started, so a failure counts only once nothing is running.
        final failed =
            snapshot.hasError &&
            snapshot.connectionState == ConnectionState.done;

        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: failed
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('DocScanly couldn\'t finish starting.'),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _retry,
                          child: const Text('Try again'),
                        ),
                      ],
                    )
                  : const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Opening DocScanly…'),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}
