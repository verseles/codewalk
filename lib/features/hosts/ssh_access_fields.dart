import 'dart:async';

import 'package:codewalk_core/codewalk_core.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../shared/l10n/l10n_context.dart';

/// The access of a saved server, to add another one on the same machine
/// (#711). Only [name] and [where] are ever shown.
final class SavedSshAccess {
  const SavedSshAccess({
    required this.id,
    required this.name,
    required this.endpoint,
    required this.access,
  });

  /// The profile it comes from.
  final String id;
  final String name;
  final Uri endpoint;
  final SshAccess access;

  /// Whether [other] reaches the same server with the same sign-in.
  bool sameAs(SavedSshAccess other) =>
      endpoint == other.endpoint && access.encode() == other.access.encode();

  String get where =>
      '${access.user}@${endpoint.host}'
      '${endpoint.hasPort && endpoint.port != 22 ? ':${endpoint.port}' : ''}';
}

/// What the user types to reach a server over SSH (ADR-072).
final class SshAccessInput {
  final address = TextEditingController();
  final port = TextEditingController(text: '22');
  final user = TextEditingController();
  final password = TextEditingController();
  final privateKey = TextEditingController();
  final passphrase = TextEditingController();

  /// Signs in with the private key instead of the password.
  bool useKey = false;

  /// The identity the user confirmed for what is typed now.
  String? identity;

  /// A saved server's access, used whole instead of what is typed.
  SavedSshAccess? saved;

  /// Follows the server that [saved] came from through [choices], the saved
  /// ones as they are now: one removed or changed meanwhile is not used as it
  /// was. True then, as what was found with it goes too.
  bool followSaved(List<SavedSshAccess> choices) {
    final chosen = saved;
    if (chosen == null) return false;
    final now = saved =
        choices.where((s) => s.id == chosen.id).firstOrNull ??
        // Another server of the same machine keeps the same access.
        choices.where(chosen.sameAs).firstOrNull;
    if (now != null && now.sameAs(chosen)) return false;
    identity = null;
    return true;
  }

  /// Whether the user recognized the server, now or when [saved] was added.
  bool get confirmed => (identity ?? saved?.access.identity) != null;

  List<TextEditingController> get _all => [
    address,
    port,
    user,
    password,
    privateKey,
    passphrase,
  ];

  Uri get endpoint =>
      saved?.endpoint ??
      EndpointProfile.validateEndpoint(
        Uri(
          scheme: 'ssh',
          host: address.text.trim(),
          port: int.parse(port.text.trim()),
          path: '/',
        ),
      );

  /// Whether what was typed fits a saved credential, with room for the
  /// identity confirmed later.
  bool get fits {
    try {
      return credential.secret.length <= 14 * 1024;
    } on FormatException {
      return false;
    }
  }

  EndpointCredential get credential => EndpointCredential(
    kind: EndpointAuthKind.sshLogin,
    secret:
        (saved != null
                ? saved!.access
                : useKey
                ? SshAccess.privateKey(
                    user: user.text.trim(),
                    // A pasted key keeps its lines; only the edges vary.
                    privateKey: '${privateKey.text.trim()}\n',
                    passphrase: passphrase.text.isEmpty
                        ? null
                        : passphrase.text,
                    identity: identity,
                  )
                : SshAccess.password(
                    user: user.text.trim(),
                    password: password.text,
                    identity: identity,
                  ))
            .encode(),
  );

  void dispose() {
    for (final controller in _all) {
      controller
        ..clear()
        ..dispose();
    }
  }
}

class SshAccessFields extends StatelessWidget {
  const SshAccessFields({
    super.key,
    required this.input,
    required this.enabled,
    required this.onChanged,
    this.saved = const [],
  });

  final SshAccessInput input;
  final bool enabled;

  /// The saved servers whose access can be used again.
  final List<SavedSshAccess> saved;

  /// Anything typed or chosen: what was checked before no longer counts.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    // The one in use stays a choice until the form follows its server.
    final choices = [
      if (input.saved case final chosen?
          when !saved.any((s) => s.id == chosen.id))
        chosen,
      ...saved,
    ];
    String? required(String? text) =>
        (text ?? '').trim().isEmpty ? l.sshRequired : null;
    String? readable(String? text) =>
        required(text) ?? (input.fits ? null : l.sshKeyUnusable);
    Widget field(
      String name,
      TextEditingController controller,
      String label, {
      String? hint,
      bool secret = false,
      int lines = 1,
      TextInputType? keyboard,
      FormFieldValidator<String>? validator,
    }) => TextFormField(
      key: ValueKey('ssh-$name'),
      controller: controller,
      enabled: enabled,
      obscureText: secret,
      minLines: lines,
      maxLines: lines,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(labelText: label, hintText: hint),
      onChanged: (_) => onChanged(),
      validator: validator,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (choices.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            // Another harness offers other servers.
            key: ValueKey((
              'ssh-saved',
              choices.map((s) => s.id).join(' '),
              input.saved?.id,
            )),
            isExpanded: true,
            initialValue: input.saved?.id ?? '',
            decoration: InputDecoration(labelText: l.sshAccess),
            items: [
              DropdownMenuItem(value: '', child: Text(l.sshAccessNew)),
              for (final server in choices)
                DropdownMenuItem(
                  value: server.id,
                  child: Text(
                    '${server.name} · ${server.where}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: enabled
                ? (id) {
                    input.saved = choices.where((s) => s.id == id).firstOrNull;
                    onChanged();
                  }
                : null,
          ),
          const SizedBox(height: 12),
        ],
        if (input.saved != null)
          Text(l.sshAccessSaved, key: const ValueKey('ssh-saved-note'))
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: field(
                  'address',
                  input.address,
                  l.sshAddress,
                  keyboard: TextInputType.url,
                  validator: (text) {
                    try {
                      EndpointProfile.validateEndpoint(
                        Uri(scheme: 'ssh', host: text!.trim(), port: 22),
                      );
                      return RegExp(r'[\s/@]').hasMatch(text.trim())
                          ? l.onboardingInvalidUrl
                          : null;
                    } on Object {
                      return l.onboardingInvalidUrl;
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: field(
                  'port',
                  input.port,
                  l.sshPort,
                  keyboard: TextInputType.number,
                  validator: (text) =>
                      switch (int.tryParse(text?.trim() ?? '')) {
                        final port? when port > 0 && port < 65536 => null,
                        _ => l.sshRequired,
                      },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          field('user', input.user, l.sshUser, validator: required),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            key: const ValueKey('ssh-sign-in'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(l.onboardingPassword)),
              ButtonSegment(value: true, label: Text(l.sshPrivateKey)),
            ],
            selected: {input.useKey},
            onSelectionChanged: enabled
                ? (choice) {
                    input.useKey = choice.single;
                    onChanged();
                  }
                : null,
          ),
          const SizedBox(height: 4),
          if (input.useKey) ...[
            field(
              'private-key',
              input.privateKey,
              l.sshPrivateKey,
              hint: l.sshPrivateKeyHint,
              lines: 4,
              keyboard: TextInputType.multiline,
              validator: readable,
            ),
            const SizedBox(height: 12),
            field(
              'passphrase',
              input.passphrase,
              l.sshPassphrase,
              secret: true,
            ),
          ] else
            field(
              'password',
              input.password,
              l.onboardingPassword,
              secret: true,
              validator: (text) => (text ?? '').isEmpty
                  ? l.onboardingPasswordRequired
                  : input.fits
                  ? null
                  : l.hostsAuthRequired,
            ),
        ],
      ],
    );
  }
}

/// Asks once whether the server that answered is the user's.
class SshIdentityCard extends StatefulWidget {
  const SshIdentityCard({
    super.key,
    required this.identity,
    required this.onConfirm,
  });

  final EndpointIdentity identity;
  final VoidCallback? onConfirm;

  @override
  State<SshIdentityCard> createState() => _SshIdentityCardState();
}

class _SshIdentityCardState extends State<SshIdentityCard> {
  @override
  void initState() {
    super.initState();
    // It appears below a long form, where a short screen would hide it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          alignment: 1,
          duration: const Duration(milliseconds: 200),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.v2L10n;
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('ssh-identity'),
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                l.sshConfirmTitle,
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 8),
            Text(l.sshConfirmBody),
            const SizedBox(height: 8),
            SelectableText(
              widget.identity.fingerprint,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('ssh-confirm'),
              onPressed: widget.onConfirm,
              child: Text(l.sshConfirm),
            ),
          ],
        ),
      ),
    );
  }
}
