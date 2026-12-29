import 'dart:isolate';
import 'dart:typed_data';

import 'package:codewalk_core/codewalk_core.dart';
import 'package:image/image.dart' as image;

final ompNativeCapability = Capability(
  support: const OpenValue.known(Support.native),
  verified: true,
);

String ompSafeText(String text, int limit) {
  if (text.length <= limit) return redactCredentialText(text);
  var end = limit;
  if (end > 0 && (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
  return redactCredentialSlice(text, 0, end);
}

List<ModelEntry> ompSafeModels(Iterable<ModelEntry>? models) => [
  for (final model in models ?? const <ModelEntry>[])
    if (model.id.isNotEmpty && model.providerId.isNotEmpty)
      ModelEntry(
        id: model.id,
        providerId: model.providerId,
        label: ompSafeText(model.label.isEmpty ? model.id : model.label, 200),
        contextLimit: model.contextLimit,
        variants: model.variants
            .where((variant) => variant.trim().isNotEmpty)
            .toList(growable: false),
        inputModalities: model.inputModalities,
      ),
];

Map<String, String> ompProvidersOf(Iterable<ModelEntry> models) => {
  for (final model in models)
    if (model.providerId.isNotEmpty) model.providerId: model.providerId,
};

Selection ompAppSelection(Selection value) => Selection(
  modelId: value.modelId,
  modelProviderId: value.modelProviderId,
  modelVariant: value.effort ?? value.modelVariant,
  effort: value.effort ?? value.modelVariant,
);

Selection ompLaunchSelection(Selection? value) => Selection(
  modelId: value?.modelId,
  modelProviderId: value?.modelProviderId,
  modelVariant: value?.modelVariant ?? value?.effort,
  effort: value?.modelVariant ?? value?.effort,
);

const _checkedImageTypes = {
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
};

/// OMP silently drops PDFs and undecodable images with no error frame (#761);
/// refuse them before sending. Image decoding runs in a background isolate.
Future<String?> ompRejectAttachment({
  required Uint8List bytes,
  required String mimeType,
  required String filename,
}) async {
  if (mimeType == 'application/pdf') return 'unsupportedAttachment';
  if (!_checkedImageTypes.contains(mimeType)) return null;
  final ok = await Isolate.run(() {
    try {
      return image.decodeImage(bytes) != null;
    } on Object {
      return false;
    }
  });
  return ok ? null : 'unsupportedAttachment';
}
