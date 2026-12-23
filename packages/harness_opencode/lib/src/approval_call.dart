import 'package:codewalk_core/codewalk_core.dart';

/// Where a tool call's source keeps what its approval card shows.
const openCodeApprovalKey = 'approval';

/// What the approval of a shell call shows of its [raw] input: the timeline's
/// own copy, [kept], replaces more text and keeps only the start of a long one.
/// True when the two agree, null when the call has no command.
Object? openCodeApprovalCall(Map<String, Object?> raw, CanonicalValue? kept) {
  final command = raw['command'];
  if (command is! String) return null;
  final line = approvalText(command);
  final rest = approvalInput({...raw}..remove('command'));
  final arguments = rest.value! as Map<String, Object?>;
  final cut = line.cut || rest.cut;
  if (!cut && CanonicalValue({'command': line.text, ...arguments}) == kept) {
    return true;
  }
  return {
    'command': line.text,
    'arguments': arguments,
    if (cut) 'partial': true,
  };
}
