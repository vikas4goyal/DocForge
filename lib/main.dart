/// Entry point and visible asynchronous bootstrap for DocScanly.
///
/// Feature wiring remains in [buildDocScanly]. This file only shows
/// progress while composition runs, and exposes a retry state instead of leaving
/// a blank launch screen when composition fails.
library;

import 'package:doc_scanly/app/doc_scanly.dart';
import 'package:material_ui/material_ui.dart';

/// Boots the application.
Future<void> main() async {
  // Required before any plugin is touched — SharedPreferences, secure storage
  // and the Isar directory lookup are all resolved while the application is
  // built.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _BootstrapApp());
}

class _BootstrapApp extends StatefulWidget {
  const _BootstrapApp();

  @override
  State<_BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<_BootstrapApp> {
  late Future<Widget> _application = _buildApplication();

  // Rebuilding through this state, rather than inside the composed tree,
  // disposes the running app first: moving the library to iCloud needs a
  // composition in which nothing can still write to the device library.
  Future<Widget> _buildApplication() => buildDocScanly(onRecompose: _recompose);

  void _retry() {
    setState(() => _application = _buildApplication());
  }

  Future<void> _recompose() async {
    if (mounted) _retry();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Widget>(
      future: _application,
      builder: (context, snapshot) {
        if (snapshot.hasData) return snapshot.requireData;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: Center(
              child: snapshot.hasError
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
