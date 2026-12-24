import 'dart:async';

import 'package:codewalk/features/manage/mcp_sign_in_controller.dart';
import 'package:codewalk/shared/manage/server_manage.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'manage_support.dart';

const _address = 'http://127.0.0.1:1455/cb?code=SENTINEL&state=s1';

void main() {
  late FakeMcp port;
  bool? signedIn;

  setUp(() {
    port = FakeMcp();
    signedIn = true;
  });

  McpSignInController start() => McpSignInController(
    port: port,
    server: mcpServer('docs', status: McpServerStatus.needsSignIn),
    directory: '/w',
    signedIn: () async => signedIn,
  );

  testWidgets('it follows the server until the account is there', (
    tester,
  ) async {
    final controller = start();
    expect(controller.step, McpSignInStep.starting);
    await tester.pump();
    expect(controller.step, McpSignInStep.waiting);
    await tester.pump(const Duration(seconds: 6));
    expect(port.stateReads, 3);
    // A failed read says nothing.
    port.stateError = const ManageException(ManageFailure.offline);
    await tester.pump(const Duration(seconds: 2));
    expect(controller.step, McpSignInStep.waiting);
    port
      ..stateError = null
      ..state = McpSignInState.complete;
    await tester.pump(const Duration(seconds: 2));
    expect(controller.step, McpSignInStep.done);
    final reads = port.stateReads;
    await tester.pump(const Duration(minutes: 20));
    expect(port.stateReads, reads);
    controller.dispose();
    expect(port.sent, ['sign-in docs']);
  });

  testWidgets('it does not ask while away, and asks on return', (tester) async {
    final controller = start();
    await tester.pump();
    controller.setVisible(false);
    await tester.pump(const Duration(minutes: 3));
    expect(port.stateReads, 0);
    port.state = McpSignInState.complete;
    controller.setVisible(true);
    await tester.pump();
    expect(controller.step, McpSignInStep.done);
    controller.dispose();
  });

  testWidgets('one finished while the app was away long is not expired', (
    tester,
  ) async {
    for (final (state, step) in [
      (McpSignInState.gone, McpSignInStep.done),
      (McpSignInState.pending, McpSignInStep.expired),
    ]) {
      port.state = state;
      final controller = start();
      await tester.pump();
      controller.setVisible(false);
      await tester.pump(const Duration(minutes: 30));
      expect(controller.step, McpSignInStep.waiting);
      controller.setVisible(true);
      await tester.pump();
      expect(controller.step, step);
      controller.dispose();
    }
  });

  testWidgets('a sign-in the server forgot is told by the list', (
    tester,
  ) async {
    port.state = McpSignInState.gone;
    signedIn = null;
    final controller = start();
    await tester.pump(const Duration(seconds: 3));
    expect(controller.step, McpSignInStep.waiting);
    signedIn = false;
    await tester.pump(const Duration(seconds: 2));
    expect(controller.step, McpSignInStep.failed);
    controller.dispose();
    expect(port.sent, ['sign-in docs']);
  });

  testWidgets('one the server forgot is not asked about for ever', (
    tester,
  ) async {
    port.state = McpSignInState.gone;
    signedIn = null;
    final controller = start();
    await tester.pump(const Duration(minutes: 12));
    await tester.pump(const Duration(seconds: 2));
    expect(controller.step, McpSignInStep.expired);
    final reads = port.stateReads;
    await tester.pump(const Duration(minutes: 5));
    expect(port.stateReads, reads);
    controller.dispose();
  });

  testWidgets('failures and the end of its time', (tester) async {
    for (final (state, step) in [
      (McpSignInState.failed, McpSignInStep.failed),
      (McpSignInState.expired, McpSignInStep.expired),
    ]) {
      port.state = state;
      final controller = start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(controller.step, step);
      controller.dispose();
    }
    port.started = (
      result: const ManageResult(ManageOutcome.refused, detail: 'busy port'),
      attempt: null,
    );
    final controller = start();
    await tester.pump();
    expect(controller.step, McpSignInStep.refused);
    expect(controller.refusal!.detail, 'busy port');
    controller.dispose();
    expect(port.sent, everyElement('sign-in docs'));
  });

  testWidgets('a wrong address stays here, a right one goes once', (
    tester,
  ) async {
    final controller = start();
    await tester.pump();
    await controller.finish('http://127.0.0.1:1455/cb?code=SENTINEL&state=x');
    expect(controller.problem, McpAddressProblem.wrong);
    expect(port.addresses, isEmpty);
    final gate = port.finishGate = Completer();
    unawaited(controller.finish(_address));
    unawaited(controller.finish(_address));
    expect(controller.step, McpSignInStep.sending);
    expect(controller.problem, isNull);
    gate.complete();
    await tester.pump();
    expect(port.addresses, [_address]);
    // The server's yes to the address is not yet an account.
    expect(controller.step, McpSignInStep.finishing);
    port.state = McpSignInState.complete;
    await tester.pump(const Duration(seconds: 2));
    expect(controller.step, McpSignInStep.done);
    controller.dispose();
    expect(port.sent, ['sign-in docs']);
  });

  testWidgets('a refused address can be given again', (tester) async {
    port.finished = ManageOutcome.refused;
    final controller = start();
    await tester.pump();
    await controller.finish(_address);
    expect(controller.step, McpSignInStep.waiting);
    expect(controller.problem, McpAddressProblem.refused);
    port.finished = ManageOutcome.done;
    await controller.finish(_address);
    expect(port.addresses, hasLength(2));
    controller.dispose();
    await tester.pump();
  });

  testWidgets('leaving cancels only what the server does not finish', (
    tester,
  ) async {
    // Nothing handed over.
    final waiting = start();
    await tester.pump();
    waiting.dispose();
    waiting.dispose();
    expect(port.sent, ['sign-in docs', 'cancel con_1']);

    for (final outcome in [ManageOutcome.done, ManageOutcome.uncertain]) {
      port.sent.clear();
      port.finished = outcome;
      final handed = start();
      await tester.pump();
      await handed.finish(_address);
      expect(handed.step, McpSignInStep.finishing);
      await handed.finish(_address);
      handed.dispose();
      expect(port.sent, ['sign-in docs'], reason: '$outcome');
    }
    expect(port.addresses, hasLength(2));

    // Left while the address was on its way.
    port.sent.clear();
    port.finishGate = Completer();
    final sending = start();
    await tester.pump();
    unawaited(sending.finish(_address));
    sending.dispose();
    port.finishGate!.complete();
    await tester.pump();
    expect(port.sent, ['sign-in docs']);

    // Left before the server answered: it is cancelled when it does.
    port.sent.clear();
    final gate = port.startGate = Completer();
    start().dispose();
    gate.complete(port.started);
    await tester.pump();
    expect(port.sent, ['sign-in docs', 'cancelled at start']);
  });
}
