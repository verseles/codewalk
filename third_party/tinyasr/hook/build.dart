import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

/// The Rust target for each platform CodeWalk ships, null for any other.
String? _triple(OS os, Architecture arch) => switch ((os, arch)) {
  (OS.android, Architecture.arm64) => 'aarch64-linux-android',
  (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
  (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
  (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
  (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
  _ => null,
};

/// Cargo from PATH, else where rustup puts it: an app started from a desktop,
/// such as Xcode, has no shell PATH.
String _cargo() {
  final exe = Platform.isWindows ? 'cargo.exe' : 'cargo';
  final env = Platform.environment;
  final home = env['HOME'] ?? env['USERPROFILE'];
  final folders = [
    ...?env['PATH']?.split(Platform.isWindows ? ';' : ':'),
    if (env['CARGO_HOME'] case final cargo?) '$cargo/bin',
    if (home != null) '$home/.cargo/bin',
  ];
  for (final folder in folders) {
    if (folder.isNotEmpty && File('$folder/$exe').existsSync()) {
      return '$folder/$exe';
    }
  }
  throw Exception(
    'Building CodeWalk needs Rust for the tinyasr library, and Cargo was not '
    'found. Install it from https://rustup.rs and build again.',
  );
}

void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final triple = _triple(code.targetOS, code.targetArchitecture);
  if (triple == null) return;
  final native = Directory.fromUri(input.packageRoot.resolve('native/'));
  final target = input.outputDirectoryShared.resolve('cargo/');
  final environment = {'CARGO_PROFILE_RELEASE_STRIP': 'symbols'};
  if (code.targetOS == OS.android) {
    final ndk = code.cCompiler!.compiler.resolve('.');
    final suffix = Platform.isWindows ? '.cmd' : '';
    environment['CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER'] = ndk
        .resolve('$triple${code.android.targetNdkApi}-clang$suffix')
        .toFilePath();
  }
  if (code.targetOS == OS.macOS) {
    // The app's own minimum (macos/Podfile), below the one Flutter passes.
    environment['MACOSX_DEPLOYMENT_TARGET'] = '12.0';
  }
  final result = await Process.run(
    _cargo(),
    [
      'rustc',
      '--release',
      '--locked',
      '--lib',
      '--features=c-api',
      '--crate-type=cdylib',
      '--target=$triple',
      '--target-dir=${target.toFilePath()}',
      // Room for Flutter to rename the library inside the app bundle.
      if (code.targetOS == OS.macOS) ...[
        '--',
        '-Clink-arg=-Wl,-headerpad_max_install_names',
      ],
      // Google Play refuses a 64-bit library that cannot load with 16 KB pages.
      if (code.targetOS == OS.android) ...[
        '--',
        '-Clink-arg=-Wl,-z,max-page-size=16384',
      ],
    ],
    workingDirectory: native.path,
    environment: environment,
  );
  if (result.exitCode != 0) {
    throw Exception('Building tinyasr for $triple failed:\n${result.stderr}');
  }
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/bindings.dart',
      linkMode: DynamicLoadingBundled(),
      file: target.resolve(
        '$triple/release/${code.targetOS.dylibFileName('tinyasr')}',
      ),
    ),
  );
  output.dependencies.add(input.packageRoot.resolve('rust-toolchain.toml'));
  await for (final entity in native.list(recursive: true)) {
    if (entity is File) output.dependencies.add(entity.uri);
  }
});
