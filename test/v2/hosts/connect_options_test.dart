import 'package:codewalk/platform/endpoints/connect_options.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_antigravity/harness_antigravity.dart';
import 'package:harness_claude/harness_claude.dart';
import 'package:harness_codex/harness_codex.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:harness_opencode/harness_opencode.dart';

const _onLinux = {'opencode', 'codex', 'claude', 'antigravity', 'omp'};

void main() {
  test('Claude Code is available outside a browser and offers SSH', () {
    final options = createConnectOptions(browser: false);
    final option = options.resolve('claude')!;
    expect(option.displayName, 'Claude Code');
    expect(option.availability, HarnessAvailability.available);
    expect(option.methods, {HarnessConnectMethod.ssh});
    expect(option.selectable, isTrue);
    expect(options.defaultKind, 'opencode');
  });

  test('this computer comes with a harness and a system that run there '
      '(#763)', () {
    Set<String> local(TargetPlatform platform, {bool browser = false}) => {
      for (final option in createConnectOptions(
        browser: browser,
        platform: platform,
      ).options)
        if (option.methods.contains(HarnessConnectMethod.local)) option.kind,
    };
    expect(local(TargetPlatform.linux), _onLinux);
    // Antigravity's scripts read /proc, so macOS excludes it.
    expect(local(TargetPlatform.macOS), {'opencode', 'codex', 'claude'});
    // Windows has none of the POSIX tools the others are run with.
    expect(local(TargetPlatform.windows), {'opencode', 'codex'});
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      expect(local(platform), isEmpty, reason: platform.name);
    }
    expect(local(TargetPlatform.linux, browser: true), isEmpty);
    // The remote ways stay beside it.
    for (final option in createConnectOptions(
      browser: false,
      platform: TargetPlatform.linux,
    ).options) {
      expect(
        option.methods.difference({HarnessConnectMethod.local}),
        createConnectOptions(
          browser: false,
          platform: TargetPlatform.android,
        ).resolve(option.kind)!.methods,
        reason: option.kind,
      );
    }
  });

  test('each names its own commands and the minimum its adapter checks', () {
    final options = createConnectOptions(browser: false);
    expect(
      {for (final o in options.options) o.kind: o.minimumVersion},
      {
        'opencode': '${OpenCodeCompatibility.minimum}',
        'codex': '$codexMinimumVersion',
        'claude': claudeMinimumVersion,
        'antigravity': antigravityMinimumVersion,
        'omp': ompMinimumVersion,
      },
    );
    for (final option in options.options) {
      expect(option.installCommand, startsWith('curl -fsSL https://'));
      expect(option.updateCommand, isNotNull);
      if (option.kind == 'opencode') continue;
      expect(
        '${option.installCommand} ${option.updateCommand}',
        isNot(contains('opencode')),
      );
    }
  });

  test('only the harnesses whose project hooks run unasked say so (#643)', () {
    expect(
      {
        for (final option in createConnectOptions(browser: false).options)
          if (option.runsProjectHooks) option.kind,
      },
      {'claude', 'antigravity'},
    );
  });

  test('OpenCode for Windows is installed without bash', () {
    String? command(TargetPlatform platform, {bool browser = false}) =>
        createConnectOptions(
          browser: browser,
          platform: platform,
        ).resolve('opencode')!.installCommand;
    expect(command(TargetPlatform.windows), startsWith('winget install '));
    expect(command(TargetPlatform.linux), contains('| bash'));
    expect(command(TargetPlatform.windows, browser: true), contains('| bash'));
  });

  test('Codex has commands of its own on a Windows computer only', () {
    for (final platform in TargetPlatform.values) {
      final codex = createConnectOptions(
        browser: false,
        platform: platform,
      ).resolve('codex')!;
      final windows = platform == TargetPlatform.windows;
      expect(
        (codex.localInstallCommand, codex.localUpdateCommand),
        windows
            ? (
                'winget install --id OpenAI.Codex --exact',
                'winget upgrade --id OpenAI.Codex --exact',
              )
            : (null, null),
      );
      // A server reached from there keeps its own.
      expect(codex.installCommand, startsWith('curl '));
      expect(codex.updateCommand, startsWith('curl '));
    }
  });

  test('only a harness that pairs names a pairing command', () {
    for (final option in createConnectOptions(browser: false).options) {
      expect(
        option.pairingCommand,
        option.methods.contains(HarnessConnectMethod.pairingLink)
            ? 'opencode pair'
            : null,
        reason: option.kind,
      );
    }
  });

  test('a browser lists Claude Code as not available there', () {
    final option = createConnectOptions(browser: true).resolve('claude')!;
    expect(option.availability, HarnessAvailability.notInBrowser);
    expect(option.selectable, isFalse);
  });

  test('Antigravity is available outside a browser and offers SSH', () {
    final desktop = createConnectOptions(
      browser: false,
    ).resolve('antigravity')!;
    expect(desktop.displayName, 'Antigravity');
    expect(desktop.availability, HarnessAvailability.available);
    expect(desktop.methods, {HarnessConnectMethod.ssh});
    expect(desktop.selectable, isTrue);
    final browser = createConnectOptions(browser: true).resolve('antigravity')!;
    expect(browser.availability, HarnessAvailability.notInBrowser);
    expect(browser.selectable, isFalse);
  });

  test('OMP is available outside a browser and offers SSH', () {
    final desktop = createConnectOptions(browser: false).resolve('omp')!;
    expect(desktop.displayName, 'OMP');
    expect(desktop.availability, HarnessAvailability.available);
    expect(desktop.methods, {HarnessConnectMethod.ssh});
    expect(desktop.selectable, isTrue);
    final browser = createConnectOptions(browser: true).resolve('omp')!;
    expect(browser.availability, HarnessAvailability.notInBrowser);
    expect(browser.selectable, isFalse);
  });
}
