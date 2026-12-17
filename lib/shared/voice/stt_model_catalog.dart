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

/// The commit the tinyasr library in `third_party/tinyasr` equals: its
/// models come from the same one, and both change together.
const _tinyasrCommit = 'fe093cb214523821999dc66caca0a5ba0d87c07e';

SttModelPart _tinyasrFile(String name, String output, int bytes, String sha) =>
    SttModelPart(
      url: Uri.parse(
        'https://raw.githubusercontent.com/dkaraush/tinyasr/$_tinyasrCommit/'
        'models/$name',
      ),
      sha256: sha,
      bytes: bytes,
      packing: SttPacking.gzip,
      files: [output],
    );

SttModel _tinyasr(
  String group,
  List<String> languages,
  int bytes,
  String sha,
) => SttModel(
  // Another commit installs beside this one, never mixed with it.
  id: 'tinyasr-${_tinyasrCommit.substring(0, 7)}-$group',
  name: 'tinyasr',
  engine: SttEngineKind.tinyasr,
  parts: [
    _tinyasrFile('$group.tzf.gz', 'recognizer.tzf', bytes, sha),
    _tinyasrFile(
      'silero_vad.onnx.gz',
      'silero_vad.onnx',
      1936861,
      '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
    ),
  ],
  languages: languages,
  license: 'GPL-3.0-or-later',
  credit:
      'tinyasr by dkaraush, trained with YODAS v3 (CC BY 3.0); '
      'voice detection by Silero VAD (MIT)',
);

/// tinyasr's models, one per group of languages.
final tinyasrModels = <SttModel>[
  _tinyasr(
    'en-es-it-pt',
    const ['en', 'es', 'it', 'pt'],
    32201841,
    '7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20',
  ),
  _tinyasr(
    'en-ru-uk',
    const ['en', 'ru', 'uk'],
    33400935,
    '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53',
  ),
  _tinyasr(
    'fr-de',
    const ['fr', 'de'],
    32274593,
    'bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226',
  ),
  _tinyasr(
    'hi-mr-ur',
    const ['hi', 'mr', 'ur'],
    31845599,
    '5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840',
  ),
  _tinyasr(
    'ar',
    const ['ar'],
    31288207,
    '5fe1ead077de58c3ad899b9ca8f25bf64797872ca8f8a380d41a8ed927e8cbb4',
  ),
  _tinyasr(
    'bn',
    const ['bn'],
    35834382,
    'acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791',
  ),
  _tinyasr(
    'ja',
    const ['ja'],
    38764152,
    'a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7',
  ),
  _tinyasr(
    'ko',
    const ['ko'],
    37771646,
    '90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0',
  ),
  _tinyasr(
    'zh',
    const ['zh-Hans', 'zh-Hant'],
    37248441,
    '5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea',
  ),
];

/// Hosts a model download may go through, redirects included.
const sttDownloadHosts = <String>{
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
  'raw.githubusercontent.com',
};
