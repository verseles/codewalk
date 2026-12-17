/// tinyasr's models (#640, ADR-070): one per group of languages, each
/// loaded and tried before it was listed here.
library;

import 'stt_model_catalog.dart';

/// The commit the tinyasr library in `third_party/tinyasr` equals: its
/// models come from the same one, and both change together.
const _commit = 'fe093cb214523821999dc66caca0a5ba0d87c07e';

SttModelPart _file(String name, String output, int bytes, String sha256) =>
    SttModelPart(
      url: Uri.parse(
        'https://raw.githubusercontent.com/dkaraush/tinyasr/$_commit/'
        'models/$name',
      ),
      sha256: sha256,
      bytes: bytes,
      packing: SttPacking.gzip,
      files: [output],
    );

typedef _Group = ({SttModel model, Map<String, String> languages});

_Group _group(
  String group,
  int bytes,
  String sha256,
  Map<String, String> languages,
) => (
  model: SttModel(
    // Another commit installs beside this one, never mixed with it.
    id: 'tinyasr-${_commit.substring(0, 7)}-$group',
    name: 'tinyasr',
    engine: SttEngineKind.tinyasr,
    parts: [
      _file('$group.tzf.gz', 'recognizer.tzf', bytes, sha256),
      _file(
        'silero_vad.onnx.gz',
        'silero_vad.onnx',
        1936861,
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
      ),
    ],
    languages: [...languages.keys],
    license: 'GPL-3.0-or-later',
    credit:
        'tinyasr by dkaraush, trained with YODAS v3 (CC BY 3.0); '
        'voice detection by Silero VAD (MIT)',
  ),
  languages: languages,
);

/// Each group's languages are the engine's codes for them, with the name
/// their speakers give them. A language in two groups is listed in the one
/// that writes it better: English with Russian, not with Portuguese.
final _groups = <_Group>[
  _group(
    'am',
    36730123,
    '51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827',
    const {'am': 'አማርኛ'},
  ),
  _group(
    'ar',
    31288207,
    '5fe1ead077de58c3ad899b9ca8f25bf64797872ca8f8a380d41a8ed927e8cbb4',
    const {'ar': 'العربية'},
  ),
  _group(
    'be',
    36771925,
    '550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744',
    const {'be': 'Беларуская'},
  ),
  _group(
    'bg-sr-hr-bs-sl-mk',
    36792926,
    '633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9',
    const {
      'bg': 'Български',
      'sr': 'Српски',
      'sr_latn': 'Srpski',
      'hr': 'Hrvatski',
      'bs': 'Bosanski',
      'sl': 'Slovenščina',
      'mk': 'Македонски',
    },
  ),
  _group(
    'bn',
    35834382,
    'acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791',
    const {'bn': 'বাংলা'},
  ),
  _group(
    'el',
    35845004,
    'd3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361',
    const {'el': 'Ελληνικά'},
  ),
  _group(
    'en-es-it-pt',
    32201841,
    '7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20',
    const {'es': 'Español', 'it': 'Italiano', 'pt': 'Português'},
  ),
  _group(
    'en-km',
    30127841,
    '3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590',
    const {'km': 'ខ្មែរ'},
  ),
  _group(
    'en-ru-uk',
    33400935,
    '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53',
    const {'en': 'English', 'ru': 'Русский', 'uk': 'Українська'},
  ),
  _group(
    'fa',
    35815700,
    'aaec798b1752cac92070a21f76ade1eb5773d118990345006f92891978a81514',
    const {'fa': 'فارسی'},
  ),
  _group(
    'fr-de',
    32274593,
    'bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226',
    const {'fr': 'Français', 'de': 'Deutsch'},
  ),
  _group(
    'gu-bn-pa-si-or-as',
    38290793,
    '5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d',
    const {
      'gu': 'ગુજરાતી',
      'pa': 'ਪੰਜਾਬੀ',
      'si': 'සිංහල',
      'or': 'ଓଡ଼ିଆ',
      'as': 'অসমীয়া',
    },
  ),
  _group(
    'he',
    37799563,
    'dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365',
    const {'he': 'עברית'},
  ),
  _group(
    'hi-mr-ur',
    31845599,
    '5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840',
    const {'hi': 'हिन्दी', 'mr': 'मराठी', 'ur': 'اردو'},
  ),
  _group(
    'hu-fi-et',
    37774766,
    '1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353',
    const {'hu': 'Magyar', 'fi': 'Suomi', 'et': 'Eesti'},
  ),
  _group(
    'id-ms',
    31307751,
    '6182c427226c7ac59e92690fb86cde8414eba8ecb41af1d048bfb19d0e552756',
    const {'id': 'Bahasa Indonesia', 'ms': 'Bahasa Melayu'},
  ),
  _group(
    'ja',
    38764152,
    'a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7',
    const {'ja': '日本語'},
  ),
  _group(
    'ka-hy',
    36813389,
    '28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b',
    const {'ka': 'ქართული', 'hy': 'Հայերեն'},
  ),
  _group(
    'kk-ky',
    37766871,
    '8cebf29c2f128fbbeed46a93681f47303dc80d0418a723671ba56fe2c2da1f06',
    const {'kk': 'Қазақша', 'ky': 'Кыргызча'},
  ),
  _group(
    'ko',
    37771646,
    '90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0',
    const {'ko': '한국어'},
  ),
  _group(
    'ku',
    36787172,
    '9036cad19914bbdef6e57e75632c397bfea8a38fa2c247ac07098deb73e4b04a',
    const {'ku-Kurmanji': 'Kurdî (Kurmancî)', 'ku-Sorani': 'کوردی (سۆرانی)'},
  ),
  _group(
    'lt-lv',
    36807639,
    '908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991',
    const {'lt': 'Lietuvių', 'lv': 'Latviešu'},
  ),
  _group(
    'mn',
    36715471,
    '4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295',
    const {'mn': 'Монгол'},
  ),
  _group(
    'my',
    35838550,
    'd0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce',
    const {'my': 'မြန်မာ'},
  ),
  _group(
    'nl-sv-no-da-is-af',
    38278216,
    'f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234',
    const {
      'nl': 'Nederlands',
      'sv': 'Svenska',
      'no-Bokmål': 'Norsk bokmål',
      'no-Nynorsk': 'Norsk nynorsk',
      'da': 'Dansk',
      'is': 'Íslenska',
      'af': 'Afrikaans',
    },
  ),
  _group(
    'pl-cs-sk',
    31813790,
    '571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849',
    const {'pl': 'Polski', 'cs': 'Čeština', 'sk': 'Slovenčina'},
  ),
  _group(
    'ro-sq',
    36809390,
    '3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91',
    const {'ro': 'Română', 'sq': 'Shqip'},
  ),
  _group(
    'ta-te-kn-ml',
    38749394,
    '650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853',
    const {'ta': 'தமிழ்', 'te': 'తెలుగు', 'kn': 'ಕನ್ನಡ', 'ml': 'മലയാളം'},
  ),
  _group(
    'tg',
    36742404,
    '33eaf337b15c98673606e8865be06aa5847c329aed16fd623ac80cdf46592785',
    const {'tg': 'Тоҷикӣ'},
  ),
  _group(
    'th-lo',
    36804890,
    'eb8454822468b5d6b84846cd51ad92b1714278d435cefb818f8b43de68916e5c',
    const {'th': 'ไทย', 'lo': 'ລາວ'},
  ),
  _group(
    'tk',
    36778359,
    '17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967',
    const {'tk': 'Türkmençe'},
  ),
  _group(
    'tr-az',
    31313514,
    '84120b4649fa4d0d44888ef149d03cac9e4cdfd895d3dd17739f07cc63c85f67',
    const {'tr': 'Türkçe', 'az': 'Azərbaycanca'},
  ),
  _group(
    'tt-ba',
    37754690,
    'ef115fb5378a2dfed47504c39383fb64a57561fdc417044e1732a2959b7feb7c',
    const {'tt': 'Татарча', 'ba': 'Башҡортса'},
  ),
  _group(
    'uz',
    34192850,
    '525696fb30a35ca5adb5615faec55553f451b9c2aa5401b33fa15bec2ae833b6',
    const {'uz-Latn': 'Oʻzbekcha', 'uz-Cyrl': 'Ўзбекча'},
  ),
  _group(
    'vi',
    36794081,
    '3181dd5e2382c447fb09e204b90dd43f5cf93d44dab32ee20bb2b162cee139bb',
    const {'vi': 'Tiếng Việt'},
  ),
  _group(
    'yue',
    39728127,
    '8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e',
    const {'yue': '粵語'},
  ),
  _group(
    'zh',
    37248441,
    '5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea',
    const {'zh-Hans': '简体中文', 'zh-Hant': '繁體中文'},
  ),
];

/// tinyasr's models, one per group of languages.
final tinyasrModels = <SttModel>[for (final group in _groups) group.model];

/// The languages tinyasr can be asked for, by its codes, with their names,
/// in the names' order.
final tinyasrLanguages = Map<String, String>.fromEntries(
  [for (final group in _groups) ...group.languages.entries]
    ..sort((a, b) => a.value.compareTo(b.value)),
);

final _byLanguage = <String, SttModel>{
  for (final group in _groups)
    for (final code in group.languages.keys) code: group.model,
};

/// The model that writes [language], one of [tinyasrLanguages]'s codes.
SttModel? tinyasrModelFor(String language) => _byLanguage[language];

/// The code for a BCP 47 [tag] such as `pt-BR`, or null without one.
String? tinyasrLanguageFor(String tag) {
  final parts = tag.toLowerCase().split(RegExp('[-_]'));
  // Languages the engine names by their script or variety, and Java's old
  // codes, which Android may still report.
  final code = switch (parts.first) {
    'no' || 'nb' => 'no-Bokmål',
    'nn' => 'no-Nynorsk',
    'sr' when parts.contains('latn') => 'sr_latn',
    'uz' => parts.contains('cyrl') ? 'uz-Cyrl' : 'uz-Latn',
    'ckb' => 'ku-Sorani',
    'ku' => parts.contains('arab') ? 'ku-Sorani' : 'ku-Kurmanji',
    'iw' => 'he',
    'in' => 'id',
    _ => null,
  };
  if (code != null) return code;
  if (parts.first == 'zh') {
    return parts.any(const {'hant', 'tw', 'hk', 'mo'}.contains)
        ? 'zh-Hant'
        : 'zh-Hans';
  }
  return _byLanguage.containsKey(parts.first) ? parts.first : null;
}
