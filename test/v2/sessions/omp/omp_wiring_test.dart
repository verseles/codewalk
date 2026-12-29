import 'dart:convert';
import 'dart:typed_data';

import 'package:codewalk/platform/endpoints/connect_options.dart';
import 'package:codewalk/platform/endpoints/ssh_harness.dart';
import 'package:codewalk/platform/quotas/provider_quota_factory.dart';
import 'package:codewalk/platform/sessions/host/host_attachments.dart';
import 'package:codewalk/platform/sessions/host/host_outbox.dart';
import 'package:codewalk/platform/sessions/omp/omp_models.dart';
import 'package:codewalk/platform/sessions/omp/omp_prompt_port.dart';
import 'package:codewalk/platform/sessions/omp/omp_servers.dart';
import 'package:codewalk/platform/storage/payload_store.dart';
import 'package:codewalk/platform/storage/storage_support.dart';
import 'package:codewalk/shared/sessions/command_ids.dart';
import 'package:codewalk/shared/sessions/session_attachments.dart';
import 'package:codewalk_core/codewalk_core.dart';
import 'package:codewalk_ssh/detached.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:harness_omp/harness_omp.dart';
import 'package:image/image.dart' as img;

void main() {
  group('ompRejectAttachment', () {
    test('refuses PDFs before sending', () async {
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n'));
      expect(
        await ompRejectAttachment(
          bytes: pdf,
          mimeType: 'application/pdf',
          filename: 'doc.pdf',
        ),
        'unsupportedAttachment',
      );
    });

    test('refuses undecodable images and accepts valid PNGs', () async {
      final broken = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      expect(
        await ompRejectAttachment(
          bytes: broken,
          mimeType: 'image/png',
          filename: 'broken.png',
        ),
        'unsupportedAttachment',
      );

      final image = img.Image(width: 1, height: 1);
      final valid = Uint8List.fromList(img.encodePng(image));
      expect(
        await ompRejectAttachment(
          bytes: valid,
          mimeType: 'image/png',
          filename: 'ok.png',
        ),
        isNull,
      );
    });

    test('leaves non-image, non-PDF files alone', () async {
      expect(
        await ompRejectAttachment(
          bytes: Uint8List.fromList(utf8.encode('hello')),
          mimeType: 'text/plain',
          filename: 'note.txt',
        ),
        isNull,
      );
    });

    test(
      'HostAttachments invokes reject hook and throws HostPromptRefused',
      () async {
        final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n'));
        final digest = sha256.convert(pdf).toString();
        final blobs = _MemoryBlobs({digest: pdf});
        final attachments = HostAttachments(
          blobs: blobs,
          usable: () => true,
          stateFolder: 'omp',
          reject: ompRejectAttachment,
        );
        await expectLater(
          attachments.encode(
            PromptDraft(
              text: 'read this',
              attachments: [
                StagedAttachment(
                  id: 'a1',
                  name: 'doc.pdf',
                  kind: AttachmentKind.file,
                  mimeType: 'application/pdf',
                  byteSize: pdf.length,
                  sha256: digest,
                ).toAttachmentRef(),
              ],
            ),
            sessionId: '11111111-1111-4111-8111-111111111111',
          ),
          throwsA(
            isA<HostPromptRefused>().having(
              (e) => e.reason,
              'reason',
              'unsupportedAttachment',
            ),
          ),
        );
      },
    );
  });

  group('HostOutbox fate settlement', () {
    test(
      'settles returned and refused prompts without timeline echo',
      () async {
        final profile = EndpointProfile(
          id: 'profile_omp_srv',
          label: 'OMP',
          endpoint: Uri.parse('ssh://desk.local:22/'),
          harnessKind: 'omp',
        );
        final ref = SessionRef(
          HostId(profile.id),
          HarnessInstanceId(profile.id),
          '11111111-1111-4111-8111-111111111111',
        );
        final fates = <CommandId, HostPromptFate>{};
        final port = _FakePort(ref.harnessRef);
        final outbox = HostOutbox(
          sessions: port,
          profile: profile,
          store: _MemoryPayloadStore(),
          canSend: (_) => true,
          projectAvailable: (_) async => true,
          isCurrent: () => true,
          queue: KeySerialExecutor(),
          now: () => DateTime.utc(2026, 12, 29),
          fate: (_, id) => fates[id],
        );

        final returnedId = mintCommandId();
        final refusedId = mintCommandId();
        await outbox.submit(
          session: ref,
          commandId: returnedId,
          draft: PromptDraft(text: 'first'),
          delivery: Delivery.steer,
        );
        await outbox.submit(
          session: ref,
          commandId: refusedId,
          draft: PromptDraft(text: 'second'),
          delivery: Delivery.steer,
        );

        fates[returnedId] = HostPromptFate.returned;
        fates[refusedId] = HostPromptFate.refused;
        expect(await outbox.settle(ref), isTrue);

        final entries = await outbox.entries(ref);
        final returned = entries.singleWhere((e) => e.commandId == returnedId);
        final refused = entries.singleWhere((e) => e.commandId == refusedId);
        expect(returned.state, SubmissionKind.cancelled);
        expect(returned.takenBack, isTrue);
        expect(refused.state, SubmissionKind.rejected);
      },
    );

    test(
      'correlated fate wins over shared text echo for identical prompts',
      () async {
        final profile = EndpointProfile(
          id: 'profile_omp_dup',
          label: 'OMP',
          endpoint: Uri.parse('ssh://desk.local:22/'),
          harnessKind: 'omp',
        );
        final ref = SessionRef(
          HostId(profile.id),
          HarnessInstanceId(profile.id),
          '22222222-2222-4222-8222-222222222222',
        );
        final fates = <CommandId, HostPromptFate>{};
        final outbox = HostOutbox(
          sessions: _FakePort(ref.harnessRef),
          profile: profile,
          store: _MemoryPayloadStore(),
          canSend: (_) => true,
          projectAvailable: (_) async => true,
          isCurrent: () => true,
          queue: KeySerialExecutor(),
          now: () => DateTime.utc(2026, 12, 29),
          fate: (_, id) => fates[id],
        );
        final firstId = mintCommandId();
        final secondId = mintCommandId();
        await outbox.submit(
          session: ref,
          commandId: firstId,
          draft: PromptDraft(text: 'ping'),
          delivery: Delivery.steer,
        );
        await outbox.submit(
          session: ref,
          commandId: secondId,
          draft: PromptDraft(text: 'ping'),
          delivery: Delivery.steer,
        );
        fates[firstId] = HostPromptFate.delivered;
        fates[secondId] = HostPromptFate.returned;
        await outbox.settle(ref);
        final entries = await outbox.entries(ref);
        expect(
          entries.singleWhere((e) => e.commandId == firstId).state,
          SubmissionKind.delivered,
        );
        expect(
          entries.singleWhere((e) => e.commandId == secondId).state,
          SubmissionKind.cancelled,
        );
      },
    );

    test('OmpPromptPort refuses oversized RPC payloads as unsent', () async {
      const ref = SessionRef(
        HostId('profile_omp_big'),
        HarnessInstanceId('profile_omp_big'),
        '33333333-3333-4333-8333-333333333333',
      );
      final sessions = OmpSessions(
        runs: OmpRuns(shell: _NoopShell()),
        harness: ref.harnessRef,
        ompPath: '/usr/bin/omp',
        startTimers: false,
      );
      final port = OmpPromptPort(sessions);
      final receipt = await port.submit(
        ref,
        mintCommandId(),
        text: 'x' * (ompMaxLineBytes + 1),
        images: const [],
      );
      expect(receipt.state.known, ReceiptState.rejected);
      expect(receipt.error?.rawType, 'attachmentTooLarge');
      expect(port.provesUnsent(receipt.error?.rawType), isTrue);
      expect(port.provesUnsent('stale'), isTrue);
      await sessions.close();
    });
  });

  group('OMP routing and catalog cache', () {
    test('OMP has no quota support and is Linux-only locally', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final sshProfile = EndpointProfile(
        id: 'profile_omp_ssh',
        label: 'OMP SSH',
        endpoint: Uri.parse('ssh://desk.local:22/'),
        harnessKind: 'omp',
      );
      final cred = EndpointCredential(
        kind: EndpointAuthKind.sshLogin,
        secret: 'unused',
      );
      expect(sshHarnessOf('omp'), SshHarness.omp);
      expect(providerQuotaSupported(sshProfile), isFalse);
      expect(createProviderQuotaSource(sshProfile, cred), isNull);
      expect(
        createConnectOptions(
          browser: false,
          platform: TargetPlatform.linux,
        ).resolve('omp')!.methods,
        {HarnessConnectMethod.local, HarnessConnectMethod.ssh},
      );
      expect(
        createConnectOptions(
          browser: false,
          platform: TargetPlatform.macOS,
        ).resolve('omp')!.methods,
        {HarnessConnectMethod.ssh},
      );
    });

    test('OmpCatalog roundtrips models with provider metadata', () {
      final original = OmpCatalog(
        version: '19.8.15',
        models: [
          ModelEntry(
            id: 'claude-sonnet-4',
            providerId: 'anthropic',
            label: 'Claude Sonnet 4',
            contextLimit: 200000,
            variants: const ['low', 'high'],
            inputModalities: const {'text': true, 'image': true},
          ),
        ],
      );
      final restored = OmpCatalog.fromJson('19.8.15', original.toJson());
      expect(restored, isNotNull);
      expect(restored!.models, hasLength(1));
      expect(restored.models.single.providerId, 'anthropic');
      expect(restored.models.single.contextLimit, 200000);
      expect(restored.models.single.variants, ['low', 'high']);
      expect(OmpCatalog.fromJson('19.8.16', original.toJson()), isNull);
    });
  });
}

final class _FakePort implements HostPromptPort {
  _FakePort(this.harness);

  @override
  String get storageName => 'omp';
  @override
  final HarnessRef harness;
  @override
  bool hasLiveRun(SessionRef ref) => true;
  @override
  List<TimelineItem> timeline(SessionRef ref) => const [];
  @override
  Future<CommandReceipt> submit(
    SessionRef ref,
    CommandId id, {
    required String text,
    required List<HostImage> images,
  }) async => CommandReceipt.accepted(id: id, owner: SessionOwner(ref));
  @override
  bool provesUnsent(String? reason) => false;
}

final class _MemoryPayloadStore implements PayloadStore {
  final _data = <String, String>{};
  @override
  Future<String?> read(String key) async => _data[key];
  @override
  Future<bool> contains(String key) async => _data.containsKey(key);
  @override
  Future<PayloadWriteResult> write(String key, String value) async {
    _data[key] = value;
    return PayloadWriteResult.written;
  }

  @override
  Future<void> remove(String key) async {
    _data.remove(key);
  }
}

final class _MemoryBlobs implements AttachmentBlobRepository {
  _MemoryBlobs(this._files);
  final Map<String, Uint8List> _files;

  @override
  Future<({String sha256, int byteSize, Uint8List head})> putStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    String? holder,
  }) => throw UnimplementedError();

  @override
  Future<({String sha256, int byteSize})> putBytes(Uint8List bytes) async {
    final digest = sha256.convert(bytes).toString();
    _files[digest] = bytes;
    return (sha256: digest, byteSize: bytes.length);
  }

  @override
  Future<Uint8List?> readBytes(String sha256, {int? maxBytes}) async {
    final data = _files[sha256];
    if (data == null || (maxBytes != null && data.length > maxBytes)) {
      return null;
    }
    return data;
  }

  @override
  Stream<List<int>>? openRead(String sha256) => null;

  @override
  Future<int?> byteSizeOf(String sha256) async => _files[sha256]?.length;

  @override
  Future<void> pin(String ownerId, Iterable<String> digests) async {}

  @override
  Future<void> unpin(String ownerId) async {}
}

final class _NoopShell implements HostShell {
  @override
  Future<HostShellResult> run(
    String script,
    List<String> args, {
    List<int>? stdin,
    Duration? timeout,
  }) => throw UnimplementedError();

  @override
  Future<HostShellProcess> start(String script, List<String> args) =>
      throw UnimplementedError();
}
