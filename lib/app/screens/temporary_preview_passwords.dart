/// Passwords for PDF candidates that are open in the temporary preview.
library;

/// Holds the password of each candidate PDF while its preview is open.
///
/// A candidate built for a protected document is itself encrypted, so the
/// preview cannot show it without the password. The password must not travel
/// in the route: route state is restorable and can be logged. The screen that
/// built the candidate leaves the password here under the candidate's handle
/// just before opening the preview and takes it away when the preview closes.
/// Nothing is ever written to disk.
class TemporaryPreviewPasswords {
  final Map<String, String> _passwords = <String, String>{};

  /// Records [password] for [handle]; null means the candidate is not
  /// protected.
  void remember(String handle, String? password) {
    if (password == null) {
      _passwords.remove(handle);
    } else {
      _passwords[handle] = password;
    }
  }

  /// The password for [handle], or null when it has none.
  String? passwordFor(String handle) => _passwords[handle];

  /// Drops the password for [handle] once its preview has closed.
  void forget(String handle) => _passwords.remove(handle);

  /// A provider that hands the password for [handle] to the PDF viewer once.
  ///
  /// Once, because the viewer asks again after every wrong answer. Returning
  /// the same password each time would make it retry for ever instead of
  /// showing that the file could not be opened.
  String? Function() providerFor(String handle) {
    var asked = false;
    return () {
      if (asked) return null;
      asked = true;
      return passwordFor(handle);
    };
  }
}
