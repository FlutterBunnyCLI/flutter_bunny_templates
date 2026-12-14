import 'dart:convert';
import 'dart:io';

import 'package:mason/mason.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

class MockHookContext extends Mock implements HookContext {}

class MockLogger extends Mock implements Logger {}

class MockProgress extends Mock implements Progress {}

/// A [HookContext] with [vars] and a logger that accepts every call.
HookContext fakeContext([Map<String, dynamic> vars = const {}]) {
  final logger = MockLogger();
  final progress = MockProgress();
  when(() => logger.progress(any())).thenReturn(progress);
  final context = MockHookContext();
  when(() => context.logger).thenReturn(logger);
  when(() => context.vars).thenReturn({...vars});
  return context;
}

/// The Flutter command the tests run, e.g. `flutter` or `fvm spawn 3.38.10`.
String get flutterCommand =>
    Platform.environment['BUNNY_FLUTTER'] ?? 'flutter';

bool get flutterAvailable {
  final command = flutterCommand.split(' ');
  try {
    return Process.runSync(
          command.first,
          [...command.skip(1), '--version'],
          runInShell: true,
        ).exitCode ==
        0;
  } on ProcessException {
    return false;
  }
}

/// Runs [body] with the current directory set to [dir]. The hooks write to
/// paths relative to the current directory, as they do under mason.
T inDirectory<T>(Directory dir, T Function() body) {
  final previous = Directory.current;
  Directory.current = dir;
  try {
    return body();
  } finally {
    Directory.current = previous;
  }
}

void copyDirectory(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entity in from.listSync(recursive: true)) {
    final target = p.join(to.path, p.relative(entity.path, from: from.path));
    if (entity is Directory) {
      Directory(target).createSync(recursive: true);
    } else if (entity is File) {
      File(target).parent.createSync(recursive: true);
      entity.copySync(target);
    }
  }
}

/// Every file under [dir] and its contents, for before/after comparisons.
Map<String, String> snapshot(Directory dir) => {
      for (final file in dir.listSync(recursive: true).whereType<File>())
        p.relative(file.path, from: dir.path):
            base64.encode(file.readAsBytesSync()),
    };
