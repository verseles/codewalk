import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/manage/server_manage.dart';
import '../../shared/sessions/server_path.dart';
import '../hosts/hosts_controller.dart';
import '../sessions/session_request_details.dart';
import 'manage_list_controller.dart';
import 'manage_screen.dart';

/// Every approval saved for a project, to see and to revoke (#680).
class SavedApprovalsPage extends StatefulWidget {
  const SavedApprovalsPage({
    super.key,
    required this.hosts,
    required this.manage,
    required this.profile,
    required this.version,
    required this.directory,
  });

  final HostsController hosts;
  final ServerManage manage;
  final EndpointProfile profile;
  final String version;
  final String directory;

  @override
  State<SavedApprovalsPage> createState() => _SavedApprovalsPageState();
}

class _SavedApprovalsPageState extends State<SavedApprovalsPage> {
  late final _controller = ManageListController<SavedApproval>(
    hosts: widget.hosts,
    profile: widget.profile,
    manage: widget.manage,
    version: widget.version,
    read: (source) => source.approvals!.read(widget.directory),
    idOf: (rule) => rule.id,
    nameOf: (rule) => manageName('${rule.action} ${rule.pattern}'),
    // The newest first; those without a date last.
    order: (a, b) => switch ((a.savedAt, b.savedAt)) {
      (final a?, final b?) => b.compareTo(a),
      (null, null) => 0,
      (null, _) => 1,
      (_, null) => -1,
    },
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _stop(SavedApproval rule) async {
    final l10n = context.v2L10n;
    final confirmed = await confirmManage(
      context,
      title: l10n.manageApprovalsStopTitle,
      action: l10n.manageApprovalsStop,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RequestBlock(
            label: requestText(rule.action),
            part: RequestPart(_pattern(context, rule)),
            moreKey: const ValueKey('manage-approval-more'),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.manageApprovalsStopBody(
              manageName(serverPathName(widget.directory)),
            ),
          ),
          if (rule.sharedAcrossFolders) ...[
            const SizedBox(height: 8),
            Text(l10n.manageApprovalsShared),
          ],
        ],
      ),
    );
    if (!confirmed || !mounted) return;
    await _controller.act(
      rule,
      (source) => source.approvals!.remove(rule),
      settled: (now) => now == null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return ManageScreen<SavedApproval>(
      controller: _controller,
      title: l10n.manageApprovalsTitle,
      directory: widget.directory,
      note: l10n.manageApprovalsNote,
      empty: l10n.manageApprovalsEmpty,
      rows: (context, rules) => [
        for (final rule in rules)
          _ApprovalRow(
            key: ValueKey('manage-approval-${rule.id}'),
            rule: rule,
            busy: _controller.isBusy(rule),
            onStop: _controller.canAct(rule) ? () => _stop(rule) : null,
          ),
      ],
    );
  }
}

String _pattern(BuildContext context, SavedApproval rule) => rule.pattern == '*'
    ? context.v2L10n.manageApprovalsAnything
    : requestText(rule.pattern);

class _ApprovalRow extends StatelessWidget {
  const _ApprovalRow({
    super.key,
    required this.rule,
    required this.busy,
    required this.onStop,
  });

  final SavedApproval rule;
  final bool busy;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final part = RequestPart(_pattern(context, rule));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isolateRightToLeft(requestText(rule.action)),
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  part.preview ?? part.text,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
          if (rule.sharedAcrossFolders)
            Text(l10n.manageApprovalsShared, style: muted),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                rule.savedAt == null
                    ? ''
                    : l10n.manageApprovalsSaved(
                        manageMoment(
                          rule.savedAt!,
                          Localizations.localeOf(context),
                        ),
                      ),
                style: muted,
              ),
              ManageAction(
                key: ValueKey('manage-approval-stop-${rule.id}'),
                label: l10n.manageApprovalsStop,
                name: manageName('${rule.action} ${rule.pattern}'),
                busy: busy,
                destructive: true,
                onPressed: onStop,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
