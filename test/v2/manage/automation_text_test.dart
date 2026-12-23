import 'package:codewalk/features/manage/automation_text.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'manage_support.dart';

void main() {
  setUpAll(initializeDateFormatting);

  String words(AutomationTrigger trigger, [String language = 'en']) {
    final locale = Locale(language);
    return automationScheduleText(
      lookupV2Localizations(locale),
      automation('1', trigger: trigger),
      locale,
    );
  }

  test('a cron says in words only what the words mean exactly', () {
    const zone = '(America/Sao_Paulo)';
    for (final (cron, text) in [
      ('0 9 * * *', 'Every day at 09:00 $zone'),
      ('05 18 * * 1-5', 'Monday to Friday at 18:05 $zone'),
      ('0 0 * * MON-FRI', 'Monday to Friday at 00:00 $zone'),
      ('30 7 15 * *', 'Day 15 of each month at 07:30 $zone'),
      ('*/5 * * * *', '*/5 * * * * $zone'),
      ('0 9 1 1 *', '0 9 1 1 * $zone'),
      ('0 9 1 * 1', '0 9 1 * 1 $zone'),
      ('0 9 * * 1,3', '0 9 * * 1,3 $zone'),
      ('0 24 * * *', '0 24 * * * $zone'),
      ('0 9 32 * *', '0 9 32 * * $zone'),
      ('0 0 9 * * *', '0 0 9 * * * $zone'),
      ('@daily', '@daily $zone'),
    ]) {
      expect(words(AutomationCron(cron)), text, reason: cron);
    }
    expect(
      words(const AutomationCron('0 9 * * *'), 'pt'),
      'Todos os dias às 09:00 $zone',
    );
    expect(words(const AutomationCron('0 9 * * *'), 'ar'), contains('كل يوم'));
  });

  test('intervals', () {
    for (final (interval, text) in [
      (const Duration(minutes: 1), 'Every minute'),
      (const Duration(minutes: 90), 'Every 90 minutes'),
      (const Duration(hours: 2), 'Every 2 hours'),
      (const Duration(days: 1), 'Every day'),
      (const Duration(days: 14), 'Every 14 days'),
      (const Duration(seconds: 90), 'Every 90 seconds'),
      (Duration.zero, 'Every 90 seconds'),
      (null, 'Every 90 seconds'),
    ]) {
      expect(
        words(AutomationEvery('90 seconds', interval: interval)),
        text,
        reason: '$interval',
      );
    }
    expect(
      words(const AutomationEvery('x', interval: Duration(minutes: 21)), 'ru'),
      'Раз в 21 минуту',
    );
  });

  test('one time and events', () {
    final at = DateTime(2020, 5, 4, 9, 30);
    expect(words(AutomationAt('x', at: at.toUtc())), 'Once: May 4, 2020 09:30');
    // Without an offset it stays as written, with its own zone.
    expect(
      words(const AutomationAt('2026-10-27T09:00')),
      'Once: 2026-10-27T09:00 (America/Sao_Paulo)',
    );
    expect(
      words(const AutomationOnEvent(server: 'ci', event: 'done\u202E')),
      'When ci sends done⟨U+202E⟩',
    );
    expect(words(const AutomationOther('moon')), 'moon');
  });
}
