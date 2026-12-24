/// Platform-backed implementations of the import seams.
///
/// Each does the smallest possible amount of work: call the plugin, map what it
/// reports onto a [Failure], and return. There is no picker in a test VM to
/// assert against, so everything that could be *decided* rather than observed
/// already happened in the domain layer.
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/infrastructure/datasource/shared_content_host_channel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// A [GalleryPicker] backed by the system photo picker.
///
/// The photo picker requests its own permission as part of being shown, on both
/// platforms, which is exactly the just-in-time behaviour the spec requires:
/// nothing is asked for until the user chooses this source.
class SystemGalleryPicker implements GalleryPicker {
  /// Creates the picker.
  const SystemGalleryPicker();

  @override
  Future<Result<List<String>>> pickImages() async {
    try {
      final picked = await ImagePicker().pickMultiImage();
      // Selection order is the order the plugin returns, and it is preserved
      // all the way to the page order of the finished document.
      return Result<List<String>>.success([
        for (final file in picked) file.path,
      ]);
    } on Object catch (error) {
      final detail = '$error';

      // The plugin surfaces a refused photo permission as a platform exception
      // rather than a typed error, so the code is matched here. Getting this
      // wrong would show an error view where the permission-denied view — the
      // only one offering a route to system settings — belongs.
      return detail.contains('photo_access_denied')
          ? Result<List<String>>.failure(
              Failure.permission(
                kind: PermissionKind.photos,
                permanentlyDenied: true,
                debugDetail: detail,
              ),
            )
          : Result<List<String>>.failure(Failure.import(debugDetail: detail));
    }
  }
}

/// A [FileBrowser] backed by the system file picker.
class SystemFileBrowser implements FileBrowser {
  /// Creates the browser.
  const SystemFileBrowser();

  @override
  Future<Result<List<String>>> pickFiles() async {
    try {
      final result = await FilePicker.pickFiles(allowMultiple: true);

      // A null result is a cancelled picker, which is a successful empty list:
      // nothing went wrong and the spec requires nothing to be said.
      return Result<List<String>>.success([
        if (result != null)
          for (final file in result.files)
            if (file.path != null) file.path!,
      ]);
    } on Object catch (error) {
      return Result<List<String>>.failure(
        Failure.import(debugDetail: '$error'),
      );
    }
  }
}

/// A [SharedContentSource] backed by the operating system share sheet.
///
/// Also the [SharedContentInbox]: on Android every shared file reaches the
/// application as a private copy in the cache's inbox folder, and this is what
/// remembers what the sender called each one and deletes it afterwards.
class SystemSharedContentSource implements SharedContentInbox {
  /// Creates the source and begins listening.
  ///
  /// [host] is told when the share that started the app is finished with.
  SystemSharedContentSource({this.host = const SharedContentHostChannel()}) {
    _subscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      _receive,
      // A malformed share is dropped rather than crashing the application, and
      // is not reported: the user did not ask DocScanly for anything they are
      // waiting on.
      onError: (Object _) {},
    );
  }

  /// The channel to the host.
  final SharedContentHostChannel host;

  final _controller = StreamController<List<String>>.broadcast();
  StreamSubscription<List<SharedMediaFile>>? _subscription;

  /// Shares that arrived while nothing was listening, oldest first.
  ///
  /// The listener is the Home screen, and it is not always there: the app
  /// lock replaces it with the unlock screen every time the application is
  /// backgrounded, which is exactly when a share from another application
  /// arrives. A broadcast stream drops an event nobody is subscribed for, so
  /// without this the file would vanish with nothing said.
  final _waiting = <String>[];

  /// What the sender said each handed-over file is, keyed by path.
  final _mimeTypes = <String, String>{};

  /// Files of the share that started the app which have not been given back.
  final _unfinishedLaunch = <String>{};

  /// Delivers [files] now, or keeps them until somebody asks.
  void _receive(List<SharedMediaFile> files) {
    final paths = _remember(files);
    if (paths.isEmpty) return;

    if (_controller.hasListener) {
      _controller.add(paths);
    } else {
      _waiting.addAll(paths);
    }
  }

  /// Records what is known about [files] and returns their paths.
  List<String> _remember(List<SharedMediaFile> files) {
    final paths = <String>[];
    for (final file in files) {
      if (file.path.isEmpty) continue;
      paths.add(file.path);

      final mimeType = file.mimeType;
      if (mimeType != null) _mimeTypes[file.path] = mimeType;
    }
    return paths;
  }

  @override
  Future<Result<List<String>>> pending() async {
    var launch = const <String>[];
    Failure? failure;

    try {
      final files = await ReceiveSharingIntent.instance.getInitialMedia();
      launch = _remember(files);
      _unfinishedLaunch.addAll(launch);

      // Told to the plugin that the launch payload has been consumed, so a
      // later resume does not import the same file a second time. Only after
      // the payload has been read: resetting is allowed to empty it.
      unawaited(ReceiveSharingIntent.instance.reset());

      // The host is told as each file is given back, in [release]. Until then
      // the file exists nowhere but in memory: a protected PDF can still be
      // waiting for its password when Android reclaims the process, and the
      // host then has to offer it again.
      //
      // With nothing to give back there is nothing to wait for. Checked
      // against the whole set, because Home asks again after every unlock,
      // which can be while the launch share is still being imported.
      if (_unfinishedLaunch.isEmpty) unawaited(host.launchShareTaken());
    } on Object catch (error) {
      failure = Failure.import(debugDetail: '$error');
    }

    // Read after the await above, so a share that arrived while the launch
    // payload was being fetched is handed over now and not left for a later
    // call that may never come.
    final paths = [...launch, ..._waiting];
    _waiting.clear();

    // What was waiting is still delivered when the launch payload could not
    // be read: the two have nothing to do with each other.
    return failure != null && paths.isEmpty
        ? Result<List<String>>.failure(failure)
        : Result<List<String>>.success(paths);
  }

  @override
  Stream<List<String>> get incoming => _controller.stream;

  @override
  String? mimeTypeOf(String path) => _mimeTypes[path];

  @override
  Future<void> release(String path) async {
    _mimeTypes.remove(path);
    if (_unfinishedLaunch.remove(path)) {
      // One file at a time, so a share cut short by the process being killed
      // is offered again without the files that were already imported.
      await (_unfinishedLaunch.isEmpty
          ? host.launchShareTaken()
          : host.launchFileFinished(path));
    }

    // An inbox copy is `<cache>/shared_inbox/<random id>/<name>`, and the
    // directory holding it exists for that one file. Recognised by that shape
    // and by nothing else: this is also called for files that were never ours
    // to delete, such as one shared on iOS, and those must be left alone.
    final item = File(path).parent;
    if (_nameOf(item.parent) != ImportRules.sharedInboxDirectoryName) return;

    try {
      if (item.existsSync()) await item.delete(recursive: true);
    } on FileSystemException {
      // Best-effort. The copy sits in the cache, where a startup sweep and the
      // operating system can both still reclaim it.
    }
  }

  /// The last segment of [directory]'s path.
  String _nameOf(Directory directory) {
    final segments = directory.path
        .split(Platform.pathSeparator)
        .where((segment) => segment.isNotEmpty);
    return segments.isEmpty ? '' : segments.last;
  }

  @override
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    await _controller.close();
  }
}
