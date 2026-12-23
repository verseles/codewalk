import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../shared/l10n/generated/v2_localizations.dart';
import 'manage_screen.dart';

String automationKindText(
  V2Localizations l10n,
  OpenValue<AutomationKind> kind,
) => switch (kind.known) {
  AutomationKind.prompt => l10n.manageAutomationPrompt,
  AutomationKind.program => l10n.manageAutomationProgram,
  AutomationKind.command => l10n.chatMessageToolCommand,
  null => manageName(kind.value),
};

String automationOutcomeText(
  V2Localizations l10n,
  OpenValue<AutomationOutcome> outcome,
) => switch (outcome.known) {
  AutomationOutcome.ran => l10n.manageAutomationRan,
  AutomationOutcome.late => l10n.manageAutomationRanLate,
  AutomationOutcome.skipped => l10n.manageAutomationSkipped,
  AutomationOutcome.turnedOff => l10n.manageAutomationWereOff,
  AutomationOutcome.failed => l10n.manageAutomationFailed,
  AutomationOutcome.expired => l10n.manageAutomationExpired,
  null => manageName(outcome.value),
};

/// When [automation] runs, in words where they are exact, else as written on
/// the server. A wall-clock time stays in its own time zone, which it names.
String automationScheduleText(
  V2Localizations l10n,
  Automation automation,
  Locale locale,
) {
  final zone = switch (automation.timeZone) {
    final zone? => ' (${manageName(zone)})',
    null => '',
  };
  switch (automation.trigger) {
    case AutomationAt(:final at, :final text):
      return switch (at ?? automation.nextRunAt) {
        final moment? => l10n.manageAutomationOnce(
          manageMoment(moment, locale),
        ),
        null => l10n.manageAutomationOnce('${manageName(text)}$zone'),
      };
    case AutomationEvery(:final interval, :final text):
      final minutes = interval?.inMinutes ?? 0;
      if (interval == null || interval != Duration(minutes: minutes)) {
        return l10n.manageAutomationEvery(manageName(text));
      }
      return switch (minutes) {
        0 => l10n.manageAutomationEvery(manageName(text)),
        _ when minutes % (24 * 60) == 0 => l10n.manageAutomationEveryDays(
          minutes ~/ (24 * 60),
        ),
        _ when minutes % 60 == 0 => l10n.manageAutomationEveryHours(
          minutes ~/ 60,
        ),
        _ => l10n.manageAutomationEveryMinutes(minutes),
      };
    case AutomationCron(:final expression):
      return '${_cron(l10n, expression, locale) ?? manageName(expression)}$zone';
    case AutomationOnEvent(:final server, :final event):
      return l10n.manageAutomationOnEvent(
        manageName(server),
        manageName(event),
      );
    case AutomationOther(:final type):
      return manageName(type);
  }
}

final _number = RegExp(r'^\d{1,2}$');

/// The words of a cron [expression] that says a time of every day, of Monday
/// to Friday or of one day of the month; null for any other.
String? _cron(V2Localizations l10n, String expression, Locale locale) {
  final fields = expression.trim().split(RegExp(r'\s+'));
  if (fields.length != 5) return null;
  final [minute, hour, day, month, weekday] = fields;
  if (!_number.hasMatch(minute) || !_number.hasMatch(hour) || month != '*') {
    return null;
  }
  final (h, m) = (int.parse(hour), int.parse(minute));
  if (h > 23 || m > 59) return null;
  final time = _time(h, m, locale);
  if (day == '*' && weekday == '*') return l10n.manageAutomationDaily(time);
  if (day == '*' && {'1-5', 'mon-fri'}.contains(weekday.toLowerCase())) {
    return l10n.manageAutomationWeekdays(time);
  }
  if (weekday == '*' && _number.hasMatch(day)) {
    final date = int.parse(day);
    if (date >= 1 && date <= 31) {
      return l10n.manageAutomationMonthly(date, time);
    }
  }
  return null;
}

String _time(int hour, int minute, Locale locale) {
  final time = DateTime(2000, 1, 1, hour, minute);
  try {
    return DateFormat.Hm(locale.toLanguageTag()).format(time);
  } on ArgumentError {
    return DateFormat.Hm('en').format(time);
  }
}
