import 'dart:io';

/// Cross-platform launcher that injects the current local timestamp as
/// `--dart-define=BUILD_TIME=...` so `appBuildTime` stays up to date without
/// modifying tracked files.
///
/// Usage (from `mobile/`):
///   dart run tool/run_web.dart
///   dart run tool/run_web.dart --dart-define=API_URL=http://localhost:8080/api/v1
Future<void> main(List<String> extraArgs) async {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final buildTime =
      '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}';

  final hasApiUrl = extraArgs.any((arg) => arg.contains('API_URL='));
  final args = <String>[
    'run',
    '-d',
    'web-server',
    '--web-port',
    '3000',
    '--release',
    if (!hasApiUrl) '--dart-define=API_URL=http://inspiron:8080/api/v1',
    '--dart-define=BUILD_TIME=$buildTime',
    ...extraArgs,
  ];

  stdout.writeln('Starting Flutter web (BUILD_TIME=$buildTime)...');
  final process = await Process.start(
    'flutter',
    args,
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  exit(await process.exitCode);
}
