import 'package:codewalk/platform/sessions/claude/claude_turn_port.dart';
import 'package:codewalk/shared/sessions/session_turn_actions.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ref = SessionRef(
    HostId('host'),
    HarnessInstanceId('claude'),
    '4f24b48e-90cc-4952-9a45-288bbc85e01a',
  );
  const owner = SessionOwner(ref);
  const id = CommandId('turn');
  CommandReceipt accepted() => CommandReceipt.accepted(id: id, owner: owner);
  CommandReceipt rejected(String rawType) => CommandReceipt.rejected(
    id: id,
    owner: owner,
    error: ErrorInfo(
      kind: const OpenValue.known(ErrorKind.protocol),
      rawType: rawType,
      rawMessage: 'refused',
    ),
  );
  CommandReceipt unavailable(String reason) => CommandReceipt.unavailable(
    id: id,
    owner: owner,
    unavailable: CapabilityUnavailable('turn', reason: reason),
  );

  test('rewind receipt matrix keeps targetUnknown for checkpoints', () {
    const action = SessionTurnAction.undo;
    expect(
      claudeTurnReceiptUnavailable(null, action),
      SessionTurnUnavailable.offline,
    );
    expect(claudeTurnReceiptUnavailable(accepted(), action), isNull);
    expect(
      claudeTurnReceiptUnavailable(
        CommandReceipt.duplicate(id: id, owner: owner, original: accepted()),
        action,
      ),
      isNull,
    );
    expect(
      claudeTurnReceiptUnavailable(rejected('sessionBusy'), action),
      SessionTurnUnavailable.busy,
    );
    expect(
      claudeTurnReceiptUnavailable(rejected('launchFailed'), action),
      SessionTurnUnavailable.targetUnknown,
    );
    expect(
      claudeTurnReceiptUnavailable(unavailable('sessionBusy'), action),
      SessionTurnUnavailable.busy,
    );
    expect(
      claudeTurnReceiptUnavailable(
        unavailable('checkpointUnavailable'),
        action,
      ),
      SessionTurnUnavailable.targetUnknown,
    );
    expect(
      claudeTurnReceiptUnavailable(unavailable('invalidCheckpoint'), action),
      SessionTurnUnavailable.targetUnknown,
    );
    expect(
      claudeTurnReceiptUnavailable(unavailable('runUnavailable'), action),
      SessionTurnUnavailable.offline,
    );
    expect(
      claudeTurnReceiptUnavailable(
        CommandReceipt.uncertain(id: id, owner: owner, reason: 'dropped'),
        action,
      ),
      SessionTurnUnavailable.unconfirmed,
    );
    expect(
      claudeTurnReceiptUnavailable(
        CommandReceipt.unknown(id: id, owner: owner, rawState: 'other'),
        action,
      ),
      SessionTurnUnavailable.unconfirmed,
    );
  });

  test('compact receipt matrix maps refusals to offline or busy', () {
    const action = SessionTurnAction.compact;
    expect(
      claudeTurnReceiptUnavailable(null, action),
      SessionTurnUnavailable.offline,
    );
    expect(claudeTurnReceiptUnavailable(accepted(), action), isNull);
    expect(
      claudeTurnReceiptUnavailable(
        CommandReceipt.duplicate(id: id, owner: owner, original: accepted()),
        action,
      ),
      isNull,
    );
    expect(
      claudeTurnReceiptUnavailable(rejected('sessionBusy'), action),
      SessionTurnUnavailable.busy,
    );
    expect(
      claudeTurnReceiptUnavailable(rejected('launchFailed'), action),
      SessionTurnUnavailable.offline,
    );
    expect(
      claudeTurnReceiptUnavailable(rejected('invalidSelection'), action),
      SessionTurnUnavailable.busy,
    );
    expect(
      claudeTurnReceiptUnavailable(rejected('writeRejected'), action),
      SessionTurnUnavailable.offline,
    );
    expect(
      claudeTurnReceiptUnavailable(unavailable('sessionBusy'), action),
      SessionTurnUnavailable.busy,
    );
    expect(
      claudeTurnReceiptUnavailable(unavailable('runUnavailable'), action),
      SessionTurnUnavailable.offline,
    );
    expect(
      claudeTurnReceiptUnavailable(
        unavailable('checkpointUnavailable'),
        action,
      ),
      SessionTurnUnavailable.offline,
    );
    expect(
      claudeTurnReceiptUnavailable(
        CommandReceipt.uncertain(id: id, owner: owner, reason: 'dropped'),
        action,
      ),
      SessionTurnUnavailable.unconfirmed,
    );
    expect(
      claudeTurnReceiptUnavailable(
        CommandReceipt.unknown(id: id, owner: owner, rawState: 'other'),
        action,
      ),
      SessionTurnUnavailable.unconfirmed,
    );
  });
}
