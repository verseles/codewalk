"""Approval choices a harness offers beyond once, project and reject (ADR-072)."""

NEW_KEYS = (
    "livePermissionAllowSession", "livePermissionAllowRule",
    "livePermissionReject",
)
COPY = {
    "en": ("Allow in this conversation", "Always allow this", "Reject"),
    "pt": ("Permitir nesta conversa", "Permitir isto sempre", "Rejeitar"),
    "es": ("Permitir en esta conversación", "Permitir esto siempre", "Rechazar"),
    "fr": ("Autoriser dans cette conversation", "Toujours autoriser ceci", "Refuser"),
    "de": ("In dieser Unterhaltung erlauben", "Dies immer erlauben", "Ablehnen"),
    "it": ("Consenti in questa conversazione", "Consenti sempre questo", "Rifiuta"),
    "ru": ("Разрешить в этом разговоре", "Всегда разрешать это", "Отклонить"),
    "ja": ("この会話では許可", "これを常に許可", "拒否"),
    "ko": ("이 대화에서 허용", "항상 허용", "거부"),
    "zh": ("在此对话中允许", "始终允许此项", "拒绝"),
    "hi": ("इस बातचीत में अनुमति दें", "इसे हमेशा अनुमति दें", "अस्वीकार करें"),
    "bn": ("এই কথোপকথনে অনুমতি দিন", "এটি সবসময় অনুমতি দিন", "প্রত্যাখ্যান করুন"),
    "ar": ("السماح في هذه المحادثة", "السماح بهذا دائمًا", "رفض"),
    "ur": ("اس گفتگو میں اجازت دیں", "اس کی ہمیشہ اجازت دیں", "مسترد کریں"),
}
