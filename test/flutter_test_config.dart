import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jira_watcher/models/settings_model.dart';

/// Run by `flutter test` around every test file.
///
/// Every model that saves anything — tasks, dashboards, layouts, the log —
/// saves into the settings folder, which on Windows is the real one under
/// %APPDATA%. Pointed at a throwaway folder here instead, before any model
/// exists, so a test can never leave tasks behind in the reader's own list or
/// overwrite their data, and removed again once the file's tests are done.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final folder = Directory.systemTemp.createTempSync('jira_watcher_test_settings_');
  SettingsModel.folderOverride = folder.path;
  tearDownAll(() {
    // A save still queued behind a model's write throttle may be holding a
    // file, or recreate the folder a moment later; neither is worth failing
    // a run over, and it is the system's temporary folder either way.
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // Left for the system to clear.
    }
  });
  await testMain();
}
