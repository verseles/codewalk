"""Claude Code session wiring copy: a copied session's title and file-only undo confirmation."""

NEW_KEYS = (
    "sessionCopyTitle",
    "turnRewindFilesTitle",
    "turnRewindBothTitle",
    "turnRewindBothMessage",
    "turnRewindBothConfirm",
    "turnRewindFilesMessage",
    "turnRewindFilesConfirm",
)

COPY = {
    "en": (
        "{title} (copy)",
        "Restore files?",
        "Files changed by this message and later turns return to how they were before it. The conversation stays as it is.",
        "Restore files",
    ),
    "pt": (
        "{title} (cópia)",
        "Restaurar arquivos?",
        "Os arquivos alterados por esta mensagem e pelas seguintes voltam ao estado anterior a ela. A conversa permanece como está.",
        "Restaurar arquivos",
    ),
    "es": (
        "{title} (copia)",
        "¿Restaurar archivos?",
        "Los archivos modificados por este mensaje y los siguientes vuelven a como estaban antes de él. La conversación permanece igual.",
        "Restaurar archivos",
    ),
    "fr": (
        "{title} (copie)",
        "Restaurer les fichiers ?",
        "Les fichiers modifiés par ce message et les suivants reviennent à leur état antérieur. La conversation reste telle quelle.",
        "Restaurer les fichiers",
    ),
    "de": (
        "{title} (Kopie)",
        "Dateien wiederherstellen?",
        "Von dieser und späteren Nachrichten geänderte Dateien kehren in ihren Zustand davor zurück. Die Unterhaltung bleibt unverändert.",
        "Dateien wiederherstellen",
    ),
    "it": (
        "{title} (copia)",
        "Ripristinare i file?",
        "I file modificati da questo messaggio e dai successivi tornano a com’erano prima. La conversazione resta invariata.",
        "Ripristina file",
    ),
    "ru": (
        "{title} (копия)",
        "Восстановить файлы?",
        "Файлы, изменённые этим и последующими сообщениями, вернутся к состоянию до него. Беседа останется как есть.",
        "Восстановить файлы",
    ),
    "ja": (
        "{title}（コピー）",
        "ファイルを復元しますか？",
        "このメッセージ以降で変更されたファイルが、このメッセージより前の状態に戻ります。会話はそのまま残ります。",
        "ファイルを復元",
    ),
    "ko": (
        "{title} (사본)",
        "파일을 복원하시겠습니까?",
        "이 메시지와 이후 턴에서 변경된 파일이 이 메시지 이전 상태로 돌아갑니다. 대화는 그대로 유지됩니다.",
        "파일 복원",
    ),
    "zh": (
        "{title}（副本）",
        "恢复文件？",
        "由这条消息及后续轮次更改的文件将恢复到这条消息之前的状态。对话内容保持不变。",
        "恢复文件",
    ),
    "hi": (
        "{title} (प्रतिलिपि)",
        "फ़ाइलें पुनर्स्थापित करें?",
        "इस संदेश और बाद के टर्न से बदली गई फ़ाइलें इससे पहले की स्थिति में लौट आएँगी। बातचीत वैसी ही रहेगी।",
        "फ़ाइलें पुनर्स्थापित करें",
    ),
    "ar": (
        "{title} (نسخة)",
        "استعادة الملفات؟",
        "تعود الملفات التي غيّرتها هذه الرسالة والرسائل التالية إلى حالتها قبلها. تبقى المحادثة كما هي.",
        "استعادة الملفات",
    ),
    "ur": (
        "{title} (نقل)",
        "فائلیں بحال کریں؟",
        "اس پیغام اور بعد کے موڑ سے بدلی ہوئی فائلیں اس سے پہلے کی حالت میں واپس آ جائیں گی۔ گفتگو ویسی ہی رہے گی۔",
        "فائلیں بحال کریں",
    ),
    "bn": (
        "{title} (কপি)",
        "ফাইলগুলি পুনরুদ্ধার করবেন?",
        "এই বার্তা এবং পরের ধাপে পরিবর্তিত ফাইলগুলি এর আগের অবস্থায় ফিরে আসবে। কথোপকথন অপরিবর্তিত থাকবে।",
        "ফাইল পুনরুদ্ধার করুন",
    ),
}
