# Vendored fork of `receive_sharing_intent` 1.9.0

Upstream `receive_sharing_intent` 1.9.0, vendored to carry one local patch to
its Android side, wired in through `dependency_overrides` in the root
`pubspec.yaml`.

The Dart code (`lib/`), the iOS code (`ios/`) and the Android build files
(`android/build.gradle` and friends) are byte-for-byte upstream. Upstream's
`example/` application and the machine-local `ios/receive_sharing_intent/.swiftpm`
folder were not copied. The one change outside `android/` is in
`test/receive_sharing_intent_mobile_test.dart`, which now also checks that an
item's MIME type survives the trip through both channels: DocScanly relies on
it to import a file whose name has no extension.

## Why

Upstream hands the Dart side a *file path* for everything shared into the app,
and works that path out in `FileDirectory.getAbsolutePath`. Three things were
wrong with it, and all three reached users or put their data at risk.

1. **Shared PDFs failed with "The file could not be imported".** For a file on
   internal storage (a `com.android.externalstorage.documents` URI on the
   `primary` volume, which is what the Files app sends) upstream copied nothing.
   It built `/storage/emulated/0/<relative path>` by hand and returned that.
   DocScanly holds no storage permission, so the path exists but cannot be
   opened.

2. **Any installed app could overwrite DocScanly's private files.** For other
   content URIs upstream copied the stream to `File(cacheDir, displayName)`,
   where `displayName` is whatever the sending provider answers for
   `_display_name`. A provider answering `../shared_prefs/x.xml` or
   `../files/<database>` had its bytes written there. This runs when the
   activity attaches, before any Dart code, and the activity is exported.

3. **Any installed app could crash DocScanly on launch.** A URI that could not
   be read threw `SecurityException`, and a provider with no `_display_name`
   column threw from `getColumnIndexOrThrow`; neither was caught. A `file://`
   stream was returned as it stood, so a sender could also point the import at
   one of DocScanly's own files.

Smaller faults on the same path: a Files-app "Documents" URI
(`com.android.providers.media.documents` with a `document:` id) produced no
path at all, so the share did nothing; two shares with the same name overwrote
each other; a name without an extension was refused by the Dart side even
though the sender had said the file was a PDF; and "Open with" from a file
manager that sets no type was reported as a URL whose "path" was the content
URI.

## What changed

All changes are under
`android/src/main/kotlin/com/kasem/receive_sharing_intent/`.

### `FileDirectory.kt` — deleted

Nothing calls it any more. No path is ever derived from a URI.

### `SharedInbox.kt` — new

`SharedInbox.copy(context, uri, declaredType)` is now the only way a shared
item becomes a file. For each item it:

- accepts only `content://` URIs. `file://` and every other scheme are refused;
- refuses a URI served by one of DocScanly's own content providers (asked of
  the package manager, by authority). The sender cannot read those, but
  DocScanly can, so such a URI would make it import one of its own files
  because another app said so. A side effect: sharing from DocScanly to
  DocScanly does nothing;
- copies through `contentResolver.openInputStream` into a new directory of its
  own, `cacheDir/shared_inbox/<random UUID>/`;
- names the copy from the last path segment of the display name only, with
  path separators, control characters and invisible formatting characters
  removed, leading dots removed, and the part before the extension capped at
  80 characters;
- appends `.pdf` or an image extension, taken from `contentResolver.getType(uri)`
  or failing that the intent's type, when the name does not already end in an
  extension DocScanly can import;
- falls back to "Shared document" / "Shared image" when the provider gives no
  usable name. A missing `_display_name` column is treated as "no name", not as
  an error;
- catches `IOException` and `RuntimeException` (which covers
  `SecurityException` and `IllegalArgumentException`), deletes the item's
  directory, and returns null so the item is skipped.

### `ReceiveSharingIntentPlugin.kt` — intent handling rewritten

- `handleIntent`, `getMediaUris`, `toJsonObject` and `getThumbnailAndDuration`
  are replaced by `handleIntent`, `sharedItems`, `copyItems` and `deliver`.
- Every item goes through `SharedInbox.copy`. The reported `path` is always the
  copy.
- The copying runs on one worker thread, not on the main thread. Upstream
  returned a path for most files without copying anything, so always copying on
  the main thread would have made a large PDF or a batch of scans delay the
  first frame, or freeze the running app until Android offered to close it.
  The intent is still read on the main thread, and the result is handed to Dart
  there. One thread keeps shares, and the items inside a share, in order.
- `getInitialMedia` waits for the copy of the share that started the app. It
  would otherwise answer "nothing" to a Dart side that asks only once. That
  share is sent as an event only if Dart was already listening when it
  arrived, exactly as before, so it cannot be delivered both ways. `reset`
  during the copy drops its result.
- For `SEND_MULTIPLE`, each item's declared type is the intent's own type.
  `EXTRA_MIME_TYPES` is no longer read: it lists the types present in the
  share, in no set order, and matching it to the items by position gave one
  file the extension of another.
- `ACTION_VIEW` is handled the same way with or without `intent.type`.
  Upstream's separate "Opening URL" branch is gone.
- An item with no content URI is left out. Upstream reported shared text and
  URLs as items whose `path` was the text; DocScanly registers for neither, so
  that is no longer reported at all.
- A share in which nothing could be copied sends no event. Upstream sent an
  item with no `path`, which `SharedMediaFile.fromMap` cannot decode.
- Each item of the share that started the app remembers its place in the
  intent. `launchPositionOf(path)` tells `MainActivity` which item a copy came
  from, and items at the places in `finishedLaunchPositions` are left out when
  the launch intent is read. Android gives a rebuilt activity its first intent
  again, whole, so without this a share cut short by the process being killed
  would bring back the files that had already been imported.
- A share that arrives while Dart is not listening yet is handed over through
  `getInitialMedia`. Upstream dropped it. It happens whenever the process was
  killed in the background and the user then shares a file: Android rebuilds the
  activity from its first intent and delivers the new one right behind it.
- Video thumbnails are no longer generated. DocScanly does not accept video,
  and the code ran `MediaMetadataRetriever` over a file chosen by the sender
  while the activity was starting.
- Reading the intent is wrapped in a `try`, so extras that cannot be unpacked
  are ignored instead of crashing the activity. `SEND_MULTIPLE` no longer
  assumes that every entry of `EXTRA_STREAM` is a `Uri`.
- `onAttachedToActivity` no longer assumes the activity has an intent.
- The now-unused imports were removed. `android.util.Log`, the main-thread
  `Handler` and the executor were added.

### `KeptShares.kt` — new

Android gives a rebuilt activity its first intent again, but not a share that
arrived later. The copies of such a share are written down, under the name
`MainActivity` gives the launch (`launchName`), and offered again when the
activity is rebuilt. Only copies that still exist are offered: Dart deletes each
one when it has finished with it, so nothing needs to be reported back.

The JSON sent to Dart keeps upstream's keys: `path`, `type` and `mimeType`.
`thumbnail` and `duration` are simply absent, which the Dart model already
allows.

## What the app has to do in return

Each copy lives in `cacheDir/shared_inbox/<uuid>/` until something deletes it.
`SystemSharedContentSource.release` (in
`lib/features/document_import/infrastructure/repositories/platform_import_sources.dart`)
removes an item's directory once its import has finished, whether it succeeded
or not.

`MainActivity` sets `finishedLaunchPositions` before every `super.onCreate`,
from what Dart reported for the same launch, and `launchName` with it.

A process killed in the middle of an import leaves its directory behind, so
the app also needs a clean-up at startup. That clean-up has to leave alone
whatever the launch in progress has just received: a share that starts the app
is copied here while the app is starting, so at startup the newest directories
are the ones about to be imported.

## Known limits

- There is no size limit on a shared item.
- A share that is still being copied when the process is killed is lost, unless
  it is the one that started the app.
- A share that arrives while the app is being closed can be copied and then
  never imported. The copy is removed by the startup clean-up a day later.

## Restore upstream when

Upstream stops deriving paths from URIs: every shared item is stream-copied
into a directory the plugin creates, under a name with no directory part, with
failures caught per item. At that point delete this folder, remove the
`receive_sharing_intent` entry from `dependency_overrides`, and check that
`SystemSharedContentSource.release` still recognises where the copies are put.
