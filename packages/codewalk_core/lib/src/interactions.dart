import 'dart:convert';

import 'forms.dart';
import 'identity.dart';
import 'values.dart';

enum InteractionKind {
  permission,
  question,
  form,
  planApproval,
  installationConsent,
}

enum ApprovalScope { once, session, persistentProject, persistentRule }

enum ResolutionScope { request, session, project }

final class ApprovalChoice {
  ApprovalChoice({
    required this.id,
    required this.label,
    required this.allows,
    required this.scope,
    required this.resolutionScope,
    this.acceptsNote = false,
    this.scopePreview,
    this.permissionPolicy,
  }) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id', 'Must be nonempty');
  }

  final String id;
  final String label;
  final bool allows;
  final OpenValue<ApprovalScope> scope;
  final bool acceptsNote;
  final CanonicalValue? scopePreview;
  final OpenValue<ResolutionScope> resolutionScope;

  /// How the session asks from then on, in the words of a mode's
  /// `permissionPolicy` in the catalog, when the choice also changes that.
  final String? permissionPolicy;

  bool get isKnown => scope.known != null && resolutionScope.known != null;
}

final class InteractionRequest {
  InteractionRequest({
    required this.id,
    required this.owner,
    required this.kind,
    required this.title,
    Iterable<ApprovalChoice> choices = const [],
    this.form,
    this.subject,
    this.requiresInput = false,
    this.autoApprovable = false,
  }) : choices = immutableList(choices) {
    final seen = <String>{};
    for (final choice in this.choices) {
      if (!seen.add(choice.id)) {
        throw ArgumentError.value(choice.id, 'choices', 'Duplicate choice id');
      }
    }
  }

  final InteractionId id;
  final DomainOwner owner;
  final OpenValue<InteractionKind> kind;
  final String title;
  final List<ApprovalChoice> choices;
  final FormSpec? form;

  /// What the request is about, bounded and redacted by the adapter with
  /// `approvalInput`. Every key is optional and a card shows only those present:
  ///
  /// - `tool`: the name of the tool that asks.
  /// - `command`: the whole command line it runs, never repeated in `input`.
  /// - `input`: the other arguments of the call.
  /// - `resources`: a list of what it reaches, such as paths or patterns.
  /// - `reason`: why it asks, in the harness's or the model's words.
  /// - `plan`: the text of a plan waiting for approval.
  /// - `partial`: true when the parts above may not be the whole request.
  ///
  /// Other keys are the adapter's own and are never shown.
  final CanonicalValue? subject;
  final bool requiresInput;
  final bool autoApprovable;

  String get identityKey => _identityKey(id, owner);

  /// Eligibility only. This does not reply, infer Host authority, or set a mode.
  ApprovalChoice? get automaticChoice =>
      autoApprovable ? _oneTimeAllows.firstOrNull : null;

  /// The choice that allows this request alone, for a person to pick outside
  /// the app (#691). Null when it asks for anything more, is not all known or
  /// has several such choices to tell apart.
  ApprovalChoice? get oneTimeAllow => switch (_oneTimeAllows.toList()) {
    [final only] => only,
    _ => null,
  };

  Iterable<ApprovalChoice> get _oneTimeAllows => choices.where(
    (choice) =>
        _isPlainPermission &&
        choice.allows &&
        choice.scope.known == ApprovalScope.once &&
        choice.resolutionScope.known == ResolutionScope.request,
  );

  /// The choice that refuses it: one that settles only this request, else one
  /// that settles others too.
  ApprovalChoice? get refusal {
    if (!_isPlainPermission) return null;
    final refusals = choices.where(
      (choice) => !choice.allows && choice.scope.known == ApprovalScope.once,
    );
    return refusals
            .where((c) => c.resolutionScope.known == ResolutionScope.request)
            .firstOrNull ??
        refusals.firstOrNull;
  }

  bool get _isPlainPermission =>
      owner is SessionOwner &&
      owner.isKnown &&
      kind.known == InteractionKind.permission &&
      !requiresInput &&
      form == null &&
      choices.every((choice) => choice.isKnown);

  /// Denies unknown owner, kind or choice scope before any port mutation.
  List<InteractionResponseIssue> validateResponse(
    InteractionResponse response,
  ) {
    if (!owner.isKnown) return const [InteractionResponseIssue.unknownOwner];
    if (kind.known == null) return const [InteractionResponseIssue.unknownKind];
    if (choices.any((choice) => !choice.isKnown)) {
      return const [InteractionResponseIssue.unknownChoiceScope];
    }
    if (response is ApprovalResponse) {
      if (form != null ||
          kind.known == InteractionKind.form ||
          kind.known == InteractionKind.question) {
        return const [InteractionResponseIssue.wrongResponseKind];
      }
      ApprovalChoice? offered;
      for (final choice in choices) {
        if (choice.id == response.choiceId) offered = choice;
      }
      if (offered == null) {
        return const [InteractionResponseIssue.choiceNotOffered];
      }
      if (response.note != null && !offered.acceptsNote) {
        return const [InteractionResponseIssue.noteNotAccepted];
      }
      return const [];
    }
    if (response is FormResponse) {
      if (form == null) {
        return const [InteractionResponseIssue.wrongResponseKind];
      }
      return form!.validate(response.answers).isEmpty
          ? const []
          : const [InteractionResponseIssue.invalidFormAnswers];
    }
    return const [InteractionResponseIssue.wrongResponseKind];
  }
}

sealed class InteractionResponse {
  const InteractionResponse();
}

final class ApprovalResponse extends InteractionResponse {
  ApprovalResponse(this.choiceId, {this.note}) {
    if (choiceId.isEmpty) {
      throw ArgumentError.value(choiceId, 'choiceId', 'Must be nonempty');
    }
  }
  final String choiceId;
  final String? note;
}

final class FormResponse extends InteractionResponse {
  const FormResponse(this.answers);
  final FormAnswers answers;
}

enum InteractionResponseIssue {
  unknownOwner,
  unknownKind,
  unknownChoiceScope,
  wrongResponseKind,
  choiceNotOffered,
  noteNotAccepted,
  invalidFormAnswers,
}

enum InteractionResolutionKind { self, elsewhere, policy, expired, cancelled }

final class InteractionResolution {
  const InteractionResolution({
    required this.id,
    required this.owner,
    required this.kind,
    this.response,
    this.resolvedAt,
    this.source,
  });

  final InteractionId id;
  final DomainOwner owner;
  final OpenValue<InteractionResolutionKind> kind;
  final InteractionResponse? response;
  final DateTime? resolvedAt;
  final CanonicalValue? source;

  String get identityKey => _identityKey(id, owner);
}

String _identityKey(InteractionId id, DomainOwner owner) =>
    jsonEncode(['interaction', 1, owner.scopeKey, id.value]);
