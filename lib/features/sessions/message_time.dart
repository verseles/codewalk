// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// The time, with its day when that is not today.
String messageTime(BuildContext context, DateTime at) {
  final local = at.toLocal();
  final now = DateTime.now();
  final material = MaterialLocalizations.of(context);
  final time = material.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  if (DateUtils.isSameDay(local, now)) return time;
  final day = local.year == now.year
      ? material.formatShortMonthDay(local)
      : material.formatShortDate(local);
  return '$day $time';
}
