/// The local speech-to-text models the app can download (#625, ADR-069).
library;

/// One model: where its archive is, what it must hash to, and the files the
/// engine needs from it.
final class SttModel {
  const SttModel({
    required this.id,
    required this.name,
    required this.archive,
    required this.sha256,
    required this.bytes,
    required this.encoder,
    required this.decoder,
    required this.joiner,
    required this.tokens,
    required this.license,
    required this.credit,
  });

  /// The folder it installs into.
  final String id;
  final String name;
  final Uri archive;

  /// The archive's SHA-256, lowercase hex: nothing else is extracted.
  final String sha256;
  final int bytes;

  /// The files kept from the archive, by their names in it.
  final String encoder;
  final String decoder;
  final String joiner;
  final String tokens;

  final String license;
  final String credit;

  List<String> get files => [encoder, decoder, joiner, tokens];
}

/// NVIDIA's Parakeet TDT 0.6B v3, int8, as sherpa-onnx publishes it.
final parakeetTdtV3 = SttModel(
  id: 'parakeet-tdt-0.6b-v3-int8',
  name: 'Parakeet TDT 0.6B v3',
  archive: Uri.parse(
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/'
    'sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2',
  ),
  sha256: 'a2bc508667e1016024d4a335627c1f3d866a0b9e70a2279fed299b18e756e3d1',
  bytes: 488251891,
  encoder: 'encoder.int8.onnx',
  decoder: 'decoder.int8.onnx',
  joiner: 'joiner.int8.onnx',
  tokens: 'tokens.txt',
  license: 'CC-BY-4.0',
  credit: 'Parakeet TDT 0.6B v3 by NVIDIA, converted by sherpa-onnx (k2-fsa)',
);

/// Hosts a model download may go through, redirects included.
const sttDownloadHosts = <String>{
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
};
