import 'package:codewalk/platform/endpoints/connect_options.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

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

  test('a browser lists Claude Code as not available there', () {
    final option = createConnectOptions(browser: true).resolve('claude')!;
    expect(option.availability, HarnessAvailability.notInBrowser);
    expect(option.selectable, isFalse);
  });

  test('Antigravity is offered for SSH as coming soon, not selectable', () {
    final desktop = createConnectOptions(
      browser: false,
    ).resolve('antigravity')!;
    expect(desktop.displayName, 'Antigravity');
    expect(desktop.availability, HarnessAvailability.comingSoon);
    expect(desktop.methods, {HarnessConnectMethod.ssh});
    expect(desktop.selectable, isFalse);
    final browser = createConnectOptions(browser: true).resolve('antigravity')!;
    expect(browser.availability, HarnessAvailability.notInBrowser);
    expect(browser.selectable, isFalse);
  });
}
