/// The fixed command Claude Code runs for its `/usage` report, started from
/// the Claude Code the server probe found, with no session and no MCP server.
const claudeUsageCommand =
    'claude -p /usage --output-format stream-json --verbose '
    '--no-session-persistence --strict-mcp-config';
