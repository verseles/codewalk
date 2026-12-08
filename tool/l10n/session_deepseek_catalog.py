"""DeepSeek peak/off-peak indicator localization catalog (#576)."""

NEW_KEYS = (
    "settingsAppearanceDeepSeekPricingWindow",
    "composerDeepSeekOffPeakTooltip",
    "composerDeepSeekPeakTooltip",
)

METADATA = {
    "settingsAppearanceDeepSeekPricingWindow": {
        "description": "Display menu toggle label for showing the DeepSeek peak/off-peak indicator beside the composer model chip",
    },
    "composerDeepSeekOffPeakTooltip": {
        "description": "Tooltip and spoken description when DeepSeek is in the off-peak window",
    },
    "composerDeepSeekPeakTooltip": {
        "description": "Tooltip and spoken description when DeepSeek is in the 2x peak window",
    },
}

COPY = {
    "en": (
        "DeepSeek peak hours",
        "DeepSeek off-peak window. Fixed schedule: Mon–Fri 01:00–04:00 and 06:00–10:00 UTC are peak 2x; provider pricing may differ.",
        "DeepSeek peak 2x window. Fixed schedule: Mon–Fri 01:00–04:00 and 06:00–10:00 UTC; provider pricing may differ.",
    ),
    "pt": (
        "Horário de pico DeepSeek",
        "DeepSeek fora de pico. Horário fixo: seg–sex 01:00–04:00 e 06:00–10:00 UTC são pico 2x; o preço do provedor pode variar.",
        "DeepSeek em horário de pico 2x. Horário fixo: seg–sex 01:00–04:00 e 06:00–10:00 UTC; o preço do provedor pode variar.",
    ),
    "es": (
        "Horario pico DeepSeek",
        "DeepSeek fuera de pico. Horario fijo: lun–vie 01:00–04:00 y 06:00–10:00 UTC son pico 2x; el precio del proveedor puede variar.",
        "DeepSeek en horario pico 2x. Horario fijo: lun–vie 01:00–04:00 y 06:00–10:00 UTC; el precio del proveedor puede variar.",
    ),
    "fr": (
        "Heures de pointe DeepSeek",
        "DeepSeek hors pointe. Horaire fixe : lun–ven 01:00–04:00 et 06:00–10:00 UTC sont en pointe 2x ; le tarif du fournisseur peut différer.",
        "DeepSeek en heure de pointe 2x. Horaire fixe : lun–ven 01:00–04:00 et 06:00–10:00 UTC ; le tarif du fournisseur peut différer.",
    ),
    "de": (
        "DeepSeek-Spitzenzeiten",
        "DeepSeek außerhalb der Spitzenzeit. Fester Zeitplan: Mo–Fr 01:00–04:00 und 06:00–10:00 UTC sind Spitzenzeit 2x; Anbieterpreise können abweichen.",
        "DeepSeek-Spitzenzeit 2x. Fester Zeitplan: Mo–Fr 01:00–04:00 und 06:00–10:00 UTC; Anbieterpreise können abweichen.",
    ),
    "it": (
        "Ore di punta DeepSeek",
        "DeepSeek fuori punta. Orario fisso: lun–ven 01:00–04:00 e 06:00–10:00 UTC sono punta 2x; il prezzo del provider può variare.",
        "DeepSeek in ora di punta 2x. Orario fisso: lun–ven 01:00–04:00 e 06:00–10:00 UTC; il prezzo del provider può variare.",
    ),
    "ru": (
        "Часы пик DeepSeek",
        "DeepSeek вне часов пик. Фиксированное расписание: пн–пт 01:00–04:00 и 06:00–10:00 UTC — пик 2x; тариф провайдера может отличаться.",
        "DeepSeek в часы пик 2x. Фиксированное расписание: пн–пт 01:00–04:00 и 06:00–10:00 UTC; тариф провайдера может отличаться.",
    ),
    "ja": (
        "DeepSeek ピーク時間帯",
        "DeepSeek オフピーク時間帯。固定スケジュール：月〜金 01:00–04:00 および 06:00–10:00 UTC がピーク 2x（プロバイダー料金は異なる場合があります）。",
        "DeepSeek ピーク 2x 時間帯。固定スケジュール：月〜金 01:00–04:00 および 06:00–10:00 UTC（プロバイダー料金は異なる場合があります）。",
    ),
    "ko": (
        "DeepSeek 피크 시간대",
        "DeepSeek 오프피크 시간대. 고정 일정: 월–금 01:00–04:00 및 06:00–10:00 UTC는 피크 2x이며 제공업체 요금은 다를 수 있습니다.",
        "DeepSeek 피크 2x 시간대. 고정 일정: 월–금 01:00–04:00 및 06:00–10:00 UTC이며 제공업체 요금은 다를 수 있습니다.",
    ),
    "zh": (
        "DeepSeek 高峰时段",
        "DeepSeek 非高峰时段。固定时段：周一至周五 01:00–04:00 和 06:00–10:00 UTC 为 2x 高峰；不同提供商价格可能有所不同。",
        "DeepSeek 2x 高峰时段。固定时段：周一至周五 01:00–04:00 和 06:00–10:00 UTC；不同提供商价格可能有所不同。",
    ),
    "hi": (
        "DeepSeek पीक समय",
        "DeepSeek ऑफ-पीक समय। निश्चित समय: सोम–शुक्र 01:00–04:00 और 06:00–10:00 UTC पीक 2x हैं; प्रदाता की कीमत भिन्न हो सकती है।",
        "DeepSeek पीक 2x समय। निश्चित समय: सोम–शुक्र 01:00–04:00 और 06:00–10:00 UTC; प्रदाता की कीमत भिन्न हो सकती है।",
    ),
    "bn": (
        "DeepSeek পিক সময়",
        "DeepSeek অফ-পিক সময়। নির্ধারিত সূচি: সোম–শুক্র 01:00–04:00 এবং 06:00–10:00 UTC পিক 2x; প্রদানকারীর মূল্য ভিন্ন হতে পারে।",
        "DeepSeek পিক 2x সময়। নির্ধারিত সূচি: সোম–শুক্র 01:00–04:00 এবং 06:00–10:00 UTC; প্রদানকারীর মূল্য ভিন্ন হতে পারে।",
    ),
    "ar": (
        "ساعات ذروة DeepSeek",
        "DeepSeek خارج أوقات الذروة. الجدول الثابت: الاثنين–الجمعة 01:00–04:00 و06:00–10:00 UTC ذروة 2x؛ قد يختلف تسعير المزوّد.",
        "DeepSeek في وقت الذروة 2x. الجدول الثابت: الاثنين–الجمعة 01:00–04:00 و06:00–10:00 UTC؛ قد يختلف تسعير المزوّد.",
    ),
    "ur": (
        "DeepSeek پیک اوقات",
        "DeepSeek آف پیک وقت۔ مقررہ شیڈول: پیر تا جمعہ 01:00–04:00 اور 06:00–10:00 UTC پیک 2x ہیں؛ فراہم کنندہ کی قیمت مختلف ہو سکتی ہے۔",
        "DeepSeek پیک 2x وقت۔ مقررہ شیڈول: پیر تا جمعہ 01:00–04:00 اور 06:00–10:00 UTC؛ فراہم کنندہ کی قیمت مختلف ہو سکتی ہے۔",
    ),
}
