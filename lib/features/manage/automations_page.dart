import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';
import '../../shared/manage/server_manage.dart';
import '../../shared/sessions/server_path.dart';
import '../../shared/widgets/app_indeterminate_progress.dart';
import '../hosts/hosts_controller.dart';
import '../sessions/session_request_details.dart';
import 'automation_text.dart';
import 'manage_list_controller.dart';
import 'manage_screen.dart';

/// What the server runs by itself, of every project (#697).
class AutomationsPage extends StatefulWidget {
  const AutomationsPage({
    super.key,
    required this.hosts,
    required this.manage,
    required this.profile,
    required this.version,
    required this.directory,
    required this.onOpenConversation,
  });

  final HostsController hosts;
  final ServerManage manage;
  final EndpointProfile profile;
  final String version;

  /// The project it was opened from, listed first.
  final String directory;
  final ValueChanged<SessionRef> onOpenConversation;

  @override
  State<AutomationsPage> createState() => _AutomationsPageState();
}

class _AutomationsPageState extends State<AutomationsPage> {
  late final _controller = ManageListController<Automation>(
    hosts: widget.hosts,
    profile: widget.profile,
    manage: widget.manage,
    version: widget.version,
    read: (source) => source.automations!.read(widget.directory),
    idOf: (automation) => automation.id,
    nameOf: _name,
    moving: (automation) => automation.running,
  );

  static String _name(Automation automation) =>
      manageName(automation.name.isEmpty ? automation.id : automation.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pause(Automation automation) => _controller.act(
    automation,
    (source) => source.automations!.pause(automation),
    settled: (now) => now?.status.known == AutomationStatus.paused,
  );

  Future<void> _resume(Automation automation) async {
    final l10n = context.v2L10n;
    // The server runs at once a one-time automation whose time has passed.
    final due = automation.nextRunAt;
    if (automation.trigger is AutomationAt &&
        due != null &&
        !due.isAfter(DateTime.now())) {
      final confirmed = await confirmManage(
        context,
        title: l10n.manageAutomationResumeTitle,
        body: Text(l10n.manageAutomationResumeBody(_name(automation))),
        action: l10n.goalResume,
      );
      if (!confirmed || !mounted) return;
    }
    await _controller.act(
      automation,
      (source) => source.automations!.resume(automation),
      settled: (now) =>
          now != null && now.status.known != AutomationStatus.paused,
    );
  }

  Future<void> _run(Automation automation) => _controller.act(
    automation,
    (source) => source.automations!.run(automation),
    settled: (now) =>
        now != null && (now.running || now.runCount > automation.runCount),
    held: automation.runHeld,
  );

  Future<void> _delete(Automation automation) async {
    final l10n = context.v2L10n;
    final confirmed = await confirmManage(
      context,
      title: l10n.manageAutomationDeleteTitle,
      body: Text(l10n.manageAutomationDeleteBody(_name(automation))),
      action: l10n.commonDelete,
    );
    if (!confirmed || !mounted) return;
    await _controller.act(
      automation,
      (source) => source.automations!.remove(automation),
      settled: (now) => now == null,
    );
  }

  void _open(SessionRef conversation) {
    Navigator.of(context).pop();
    widget.onOpenConversation(conversation);
  }

  List<Widget> _rows(BuildContext context, List<Automation> automations) {
    final groups = <String, List<Automation>>{};
    for (final automation in automations) {
      (groups[automation.groupKey] ??= []).add(automation);
    }
    final theme = Theme.of(context);
    return [
      for (final MapEntry(key: group, value: members) in groups.entries) ...[
        Padding(
          key: ValueKey('manage-automations-$group'),
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            header: true,
            child: Text(
              manageName(serverPathName(members.first.directory)),
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ),
        for (final automation in members) _row(automation, members.first),
      ],
    ];
  }

  Widget _row(Automation automation, Automation first) {
    final can = _controller.canAct(automation);
    final held = _controller.isHeld(automation);
    return _AutomationRow(
      key: ValueKey('manage-automation-${automation.id}'),
      automation: automation,
      name: _name(automation),
      // A worktree or a clone of the group's project says so.
      folder: automation.directory == first.directory
          ? null
          : automation.directory,
      busy: _controller.isBusy(automation),
      held: held,
      onPause: can ? () => _pause(automation) : null,
      onResume: can ? () => _resume(automation) : null,
      onRun: can && !held && automation.canRunNow
          ? () => _run(automation)
          : null,
      onDelete: can ? () => _delete(automation) : null,
      onOpen: _open,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    return ManageScreen<Automation>(
      controller: _controller,
      title: l10n.manageAutomationsTitle,
      note: l10n.manageAutomationsNote,
      empty: l10n.manageAutomationsEmpty,
      failureText: (failure) => failure == ManageFailure.notAllowed
          ? l10n.manageAutomationsOff(
              manageName(serverPathName(widget.directory)),
            )
          : null,
      rows: _rows,
    );
  }
}

class _AutomationRow extends StatelessWidget {
  const _AutomationRow({
    super.key,
    required this.automation,
    required this.name,
    required this.folder,
    required this.busy,
    required this.held,
    required this.onPause,
    required this.onResume,
    required this.onRun,
    required this.onDelete,
    required this.onOpen,
  });

  final Automation automation;
  final String name;
  final String? folder;
  final bool busy;
  final bool held;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onRun;
  final VoidCallback? onDelete;
  final ValueChanged<SessionRef> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.v2L10n;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context);
    final status = automation.status.known;
    final running = held || automation.running;
    final next = automation.nextRunAt;
    final last = automation.lastRunAt;
    final lines = [
      [
        automationKindText(l10n, automation.kind),
        automationScheduleText(l10n, automation, locale),
      ].join(' · '),
      if (running)
        l10n.liveRunning
      else
        switch (status) {
          AutomationStatus.active when next != null =>
            l10n.manageAutomationNext(manageMoment(next, locale)),
          AutomationStatus.active => null,
          AutomationStatus.paused => l10n.manageAutomationPaused,
          AutomationStatus.done => l10n.manageAutomationFinished,
          null => manageName(automation.status.value),
        },
      last == null
          ? l10n.manageAutomationNeverRan
          : [
              l10n.manageAutomationLast(manageMoment(last, locale)),
              if (automation.lastOutcome case final outcome?)
                automationOutcomeText(l10n, outcome),
            ].join(' · '),
    ];
    return ExpansionTile(
      key: PageStorageKey('manage-automation-tile-${automation.id}'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      shape: const Border(),
      collapsedShape: const Border(),
      title: Text(name),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in lines)
            if (line != null) Text(line),
          if (folder case final folder?)
            Text(
              isolateRightToLeft(requestText(folder)),
              textDirection: TextDirection.ltr,
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
      children: [
        if (automation.work.isNotEmpty)
          RequestBlock(
            key: ValueKey('manage-automation-work-${automation.id}'),
            label: automationKindText(l10n, automation.kind),
            part: RequestPart(requestText(automation.work)),
            moreKey: ValueKey('manage-automation-work-more-${automation.id}'),
          ),
        if (automation.lastOutput case final output?)
          RequestBlock(
            key: ValueKey('manage-automation-output-${automation.id}'),
            label: l10n.liveToolOutput,
            part: RequestPart(requestText(output)),
            moreKey: ValueKey('manage-automation-output-more-${automation.id}'),
          ),
        if (automation.runHeld && (automation.canRunNow || held))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l10n.manageAutomationHeld,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (automation.canRunNow || held)
              _action('run', l10n.manageAutomationRun, onRun),
            if (status == AutomationStatus.active)
              _action('pause', l10n.goalPause, onPause),
            if (status == AutomationStatus.paused)
              _action('resume', l10n.goalResume, onResume),
            if (automation.conversation case final conversation?)
              ManageAction(
                key: ValueKey('manage-automation-open-${automation.id}'),
                label: l10n.manageAutomationOpen,
                name: name,
                onPressed: () => onOpen(conversation),
              ),
            _action('delete', l10n.commonDelete, onDelete, destructive: true),
            if (busy) const AppIndeterminateRing(size: 16),
          ],
        ),
      ],
    );
  }

  Widget _action(
    String action,
    String label,
    VoidCallback? onPressed, {
    bool destructive = false,
  }) => ManageAction(
    key: ValueKey('manage-automation-$action-${automation.id}'),
    label: label,
    name: name,
    destructive: destructive,
    onPressed: onPressed,
  );
}
