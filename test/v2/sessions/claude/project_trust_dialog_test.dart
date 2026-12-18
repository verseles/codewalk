import 'package:codewalk/features/sessions/project_trust_dialog.dart';
import 'package:codewalk/shared/l10n/generated/v2_localizations.dart';
import 'package:codewalk/shared/sessions/project_trust.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Source implements ProjectTrustSource {
  _Source(this.gate);
  final ProjectTrustGate? gate;
  int lookups = 0;

  @override
  Future<ProjectTrustGate?> projectTrust({String? directory}) async {
    lookups++;
    return gate;
  }
}

class _Probe extends StatefulWidget {
  const _Probe(this.source);
  final ProjectTrustSource source;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  String state = 'idle';

  Future<void> _send() async {
    final allowed = await confirmProjectTrust(context, widget.source);
    if (mounted) setState(() => state = allowed ? 'trusted' : 'cancelled');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      children: [
        ElevatedButton(
          key: const ValueKey('send'),
          onPressed: _send,
          child: Text(state),
        ),
      ],
    ),
  );
}

Widget _app(ProjectTrustSource source) => MaterialApp(
  localizationsDelegates: V2Localizations.localizationsDelegates,
  supportedLocales: V2Localizations.supportedLocales,
  home: _Probe(source),
);

void main() {
  testWidgets(
    'the project trust dialog asks first and Cancel keeps the draft',
    (tester) async {
      var approvals = 0;
      final source = _Source(
        ProjectTrustGate(
          directory: '/srv/project',
          approve: () async {
            approvals++;
            return true;
          },
        ),
      );
      await tester.pumpWidget(_app(source));
      await tester.tap(find.byKey(const ValueKey('send')));
      await tester.pumpAndSettle();
      expect(find.text('Trust this project?'), findsOneWidget);
      expect(
        find.text(
          'Starting a session here lets the project’s own settings, hooks and '
          'tools run on the server. Only continue with projects you trust.',
        ),
        findsOneWidget,
      );
      final directory = tester.widget<SelectableText>(
        find.byKey(const ValueKey('project-trust-directory')),
      );
      expect(directory.data, '/srv/project');
      expect(directory.style?.fontFamily, 'monospace');
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Trust and continue'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('cancelled'), findsOneWidget);
      expect(approvals, 0);
    },
  );

  testWidgets('Trust and continue stores consent and returns allowed', (
    tester,
  ) async {
    var approvals = 0;
    final source = _Source(
      ProjectTrustGate(
        directory: '/srv/project',
        approve: () async {
          approvals++;
          return true;
        },
      ),
    );
    await tester.pumpWidget(_app(source));
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trust and continue'));
    await tester.pumpAndSettle();
    expect(find.text('trusted'), findsOneWidget);
    expect(approvals, 1);
  });

  testWidgets('a second confirmation while a dialog is open sends nothing', (
    tester,
  ) async {
    var approvals = 0;
    late Future<bool> second;
    final source = _Source(
      ProjectTrustGate(
        directory: '/srv/project',
        approve: () async {
          approvals++;
          return true;
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: V2Localizations.localizationsDelegates,
        supportedLocales: V2Localizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              key: const ValueKey('send'),
              onPressed: () async {
                final first = confirmProjectTrust(context, source);
                second = confirmProjectTrust(context, source);
                await first;
              },
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pumpAndSettle();
    expect(find.text('Trust this project?'), findsOneWidget);
    expect(await second, isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(approvals, 0);
  });

  testWidgets('a trusted project shows no dialog', (tester) async {
    final source = _Source(null);
    await tester.pumpWidget(_app(source));
    await tester.tap(find.byKey(const ValueKey('send')));
    await tester.pumpAndSettle();
    expect(find.text('Trust this project?'), findsNothing);
    expect(find.text('trusted'), findsOneWidget);
    expect(source.lookups, 1);
  });
}
