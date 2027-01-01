/// What Claude Code is asked on its input for its plan's limits: one control
/// request, with no message and no conversation. `/usage` gives the same
/// numbers but first reads every transcript of the last week to tell what
/// used them, which takes 15 s over 5 GB and passes the deadline of a busy
/// server; `skip_behaviors` (Claude Code 2.1.261) leaves that out (#779).
const claudeUsageRequest =
    '{"type":"control_request","request_id":"codewalk",'
    '"request":{"subtype":"get_usage","skip_behaviors":true}}';

/// The fixed command that answers [claudeUsageRequest], started from the
/// Claude Code the server probe found, with no session and no MCP server.
const claudeUsageCommand =
    'claude -p --input-format stream-json --output-format stream-json '
    '--verbose --no-session-persistence --strict-mcp-config';
