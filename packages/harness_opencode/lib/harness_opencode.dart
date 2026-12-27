/// OpenCode v2 wire boundary, independent of the Flutter app.
///
/// This public library intentionally has no implementation in V2-020A.
library;

export 'src/endpoint_probe.dart';
export 'src/server_info.dart';
export 'src/version_policy.dart';
export 'src/retry_after.dart';
export 'src/pairing_client.dart';
export 'src/item_ids.dart';
export 'src/message_id.dart';
export 'src/prompt_client.dart';
export 'src/composer_capabilities.dart';
export 'src/mention_encoding.dart';
export 'src/session_command_client.dart';
export 'src/session_generate_client.dart';
export 'src/attachment_encoding.dart';
export 'src/attachment_prompt.dart';
export 'src/attachment_projection.dart';
export 'src/attachment_upload_client.dart';
export 'src/mcp_client.dart';
export 'src/media_client.dart';
export 'src/interrupt_client.dart';
export 'src/session_background_client.dart';
export 'src/session_lifecycle_client.dart';
export 'src/session_move_readiness.dart' hide openCodeInboxKinds;
export 'src/session_title_client.dart';
export 'src/session_title_mark.dart';
export 'src/session_turn_client.dart';
export 'src/permission_reply_client.dart';
export 'src/form_reply_client.dart';
export 'src/session_reader.dart';
export 'src/json_writes.dart' show OpenCodeWriteAnswer, OpenCodeWriteState;
export 'src/location_reader.dart';
export 'src/manage_capabilities.dart';
export 'src/saved_permission_client.dart';
export 'src/project_changes_reader.dart';
export 'src/prompt_index.dart';
export 'src/project_file_reader.dart';
export 'src/file_capabilities.dart';
export 'src/generated_media.dart' show openCodeGeneratedPath;
export 'src/project_file_writer.dart';
export 'src/antigravity_usage_client.dart';
export 'src/cached_session.dart';
export 'src/claude_usage_client.dart';
export 'src/codex_usage_client.dart';
export 'src/fixed_shell_client.dart'
    show
        OpenCodeFixedShellException,
        OpenCodeFixedShellFailure,
        OpenCodeFixedShellRun;
export 'src/automation_client.dart';
export 'src/credential_client.dart';
export 'src/session_rules.dart';
export 'src/shell_client.dart';
export 'src/shell_observation.dart';
export 'src/shell_projection.dart';
export 'src/session_shell_run_client.dart';
export 'src/terminal_capabilities.dart';
export 'src/pty_cursor.dart';
export 'src/pty_client.dart';
export 'src/stream_owner.dart';
export 'src/event_projection.dart';
export 'src/error_projection.dart';
export 'src/execution_projection.dart';
export 'src/inbox_projection.dart' hide openCodeInboxRow;
export 'src/interaction_projection.dart'
    hide openCodePendingAsks, openCodePendingForm, openCodePendingPermission;
export 'src/notice_projection.dart';
export 'src/compaction_projection.dart' hide openCodeCompactionNotice;
export 'src/goal_client.dart' hide readOpenCodeGoal;
export 'src/goal_projection.dart' hide openCodeGoalChangedEvent;
export 'src/plan_capabilities.dart';
export 'src/plan_projection.dart';
export 'src/push_box.dart';
export 'src/push_client.dart';
export 'src/push_message.dart';
export 'src/revert_projection.dart' hide openCodeStagedRevert;
export 'src/session_lifecycle_projection.dart';
export 'src/step_usage_projection.dart';
export 'src/subagent_cost.dart';
export 'src/usage_capabilities.dart';
export 'src/usage_limits_client.dart';
export 'src/usage_series.dart';
export 'src/text_reasoning_projection.dart';
export 'src/tool_projection.dart';
export 'src/worktree_client.dart';
export 'src/light_models.dart';
