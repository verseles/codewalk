"""Harness notices told in few words, localization catalog (#753)."""

NEW_KEYS = ("noticeInstructionsUpdated", "noticeResumed")

METADATA = {
    "noticeInstructionsUpdated": {
        "description": "Light timeline note when the instructions the agent follows changed; sources are file or setting names",
        "placeholders": {"sources": {"type": "String"}},
    },
    "noticeResumed": {
        "description": "Light timeline note when the agent went on with its work after its server restarted",
    },
}

COPY = {
    "en": (
        "Instructions updated: {sources}",
        "Continued after the server restarted",
    ),
    "pt": (
        "Instruções atualizadas: {sources}",
        "Continuou depois que o servidor reiniciou",
    ),
    "es": (
        "Instrucciones actualizadas: {sources}",
        "Continuó después de que el servidor se reiniciara",
    ),
    "fr": (
        "Instructions mises à jour : {sources}",
        "Reprise après le redémarrage du serveur",
    ),
    "de": (
        "Anweisungen aktualisiert: {sources}",
        "Nach dem Neustart des Servers fortgesetzt",
    ),
    "it": (
        "Istruzioni aggiornate: {sources}",
        "Ripreso dopo il riavvio del server",
    ),
    "ru": (
        "Инструкции обновлены: {sources}",
        "Работа продолжена после перезапуска сервера",
    ),
    "ja": (
        "指示を更新しました: {sources}",
        "サーバーの再起動後に再開しました",
    ),
    "ko": (
        "지침 업데이트됨: {sources}",
        "서버가 다시 시작된 후 계속했습니다",
    ),
    "zh": (
        "指令已更新：{sources}",
        "服务器重启后已继续",
    ),
    "hi": (
        "निर्देश अपडेट हुए: {sources}",
        "सर्वर के फिर से शुरू होने के बाद जारी रहा",
    ),
    "bn": (
        "নির্দেশনা আপডেট হয়েছে: {sources}",
        "সার্ভার পুনরায় চালু হওয়ার পর কাজ চলতে থাকে",
    ),
    "ar": (
        "تم تحديث التعليمات: {sources}",
        "استؤنف العمل بعد إعادة تشغيل الخادم",
    ),
    "ur": (
        "ہدایات اپ ڈیٹ ہوئیں: {sources}",
        "سرور کے دوبارہ شروع ہونے کے بعد کام جاری رہا",
    ),
}
