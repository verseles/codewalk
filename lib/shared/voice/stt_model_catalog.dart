/// The local speech-to-text models the app can download (#625, #640,
/// ADR-069, ADR-070).
library;

/// What runs a model.
enum SttEngineKind {
  /// sherpa-onnx with a NeMo transducer: writes when the user stops.
  sherpa,

  /// tinyasr: writes while the user speaks.
  tinyasr,
}

/// How a part is packed.
enum SttPacking { tarBz2, gzip }

/// One file to download: where it is, what it must hash to, and what it
/// installs.
final class SttModelPart {
  const SttModelPart({
    required this.url,
    required this.sha256,
    required this.bytes,
    required this.packing,
    required this.files,
  });

  final Uri url;

  /// The download's SHA-256, lowercase hex: nothing else is unpacked.
  final String sha256;
  final int bytes;
  final SttPacking packing;

  /// The files kept: by their names in an archive, or the one name a gzip
  /// file unpacks to.
  final List<String> files;
}

final class SttModel {
  const SttModel({
    required this.id,
    required this.name,
    required this.engine,
    required this.parts,
    required this.license,
    required this.credit,
    this.languages = const [],
    this.minMemoryKb = 0,
  });

  /// The folder it installs into.
  final String id;
  final String name;
  final SttEngineKind engine;
  final List<SttModelPart> parts;
  final String license;
  final String credit;

  /// The engine's codes of the languages a dictation picks one of; empty for
  /// a model that finds the language by itself.
  final List<String> languages;

  /// The memory a phone must report to be offered it, in kB.
  final int minMemoryKb;

  /// What it downloads.
  int get bytes => parts.fold(0, (sum, part) => sum + part.bytes);

  /// What it installs, in the order its engine reads them.
  List<String> get files => [for (final part in parts) ...part.files];
}

/// NVIDIA's Parakeet TDT 0.6B v3, int8, as sherpa-onnx publishes it.
final parakeetTdtV3 = SttModel(
  id: 'parakeet-tdt-0.6b-v3-int8',
  name: 'Parakeet TDT 0.6B v3',
  engine: SttEngineKind.sherpa,
  parts: [
    SttModelPart(
      url: Uri.parse(
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/'
        'sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8.tar.bz2',
      ),
      sha256:
          'a2bc508667e1016024d4a335627c1f3d866a0b9e70a2279fed299b18e756e3d1',
      bytes: 488251891,
      packing: SttPacking.tarBz2,
      files: const [
        'encoder.int8.onnx',
        'decoder.int8.onnx',
        'joiner.int8.onnx',
        'tokens.txt',
      ],
    ),
  ],
  license: 'CC-BY-4.0',
  credit: 'Parakeet TDT 0.6B v3 by NVIDIA, converted by sherpa-onnx (k2-fsa)',
  // It takes about 1 GB while it listens: a phone sold with less than 6 GB,
  // which reports a little less than it has, would close other apps or
  // this one.
  minMemoryKb: 5000000,
);

/// Hosts a model download may go through, redirects included.
const sttDownloadHosts = <String>{
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
  'raw.githubusercontent.com',
};
