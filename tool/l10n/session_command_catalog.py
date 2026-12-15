"""V2 local `/` commands in the composer (#137), ported from the v1 picker."""

PORT_KEYS = {
    "chatSlashCommandNew",
    "chatSlashCommandModels",
    "chatSlashCommandSessions",
    "chatSlashCommandAgent",
    "chatSlashCommandHelp",
    "chatSlashCommandCompact",
    "chatSlashCommandThinking",
    "chatSlashCommandUndo",
    "chatSlashCommandRedo",
}

NEW_KEYS = (
    "commandsTitle",
    "commandsHint",
    "commandNotYetAvailable",
    "commandNeedsConversation",
    "commandUnavailableHere",
    "commandThinkingShown",
    "commandThinkingHidden",
    "composerCommandNotFound",
    "composerCommandUnavailable",
    "composerCommandUncertain",
    "composerCommandRejected",
    "composerCommandCatalogFailed",
    "composerCommandSourceLocal",
    "composerCommandSourceServer",
    "composerMentionsTitle",
    "composerMentionsFiles",
    "composerMentionsAgents",
    "composerMentionsSkills",
    "chatSlashCommandBtw",
    "sideQuestionTitle",
    "sideQuestionHint",
    "sideQuestionFailed",
    "sideQuestionNeedsText",
    "sideQuestionUnavailable",
)

COPY = {
 "en": (
     "Commands", "Type / in the message field to pick a command.", "This command is not available in this version yet.", "This command works inside a conversation. Send a first message to start one.", "This command is not available for this conversation.", "Thinking shown", "Thinking hidden",
     "Command not found on the server.", "Commands are unavailable right now.", "Command outcome could not be confirmed. Check the conversation before sending again.", "The server rejected this command.", "Could not load server commands. Your typed command was kept.", "Local", "Server", "Mentions", "Files", "Agents", "Skills",
     "Ask a quick side question that stays out of the conversation", "Side questions", "Ask about this conversation", "No answer. Try again.", "Write the question after /btw.", "This server does not answer side questions.",
 ),
 "pt": (
     "Comandos", "Digite / no campo de mensagem para escolher um comando.", "Este comando ainda não está disponível nesta versão.", "Este comando funciona dentro de uma conversa. Envie uma primeira mensagem para começar uma.", "Este comando não está disponível para esta conversa.", "Raciocínio exibido", "Raciocínio oculto",
     "Comando não encontrado no servidor.", "Comandos indisponíveis no momento.", "Não foi possível confirmar o resultado do comando. Verifique a conversa antes de enviar novamente.", "O servidor recusou este comando.", "Não foi possível carregar os comandos do servidor. Seu comando digitado foi mantido.", "Local", "Servidor", "Menções", "Arquivos", "Agentes", "Skills",
     "Faça uma pergunta rápida que fica fora da conversa", "Perguntas paralelas", "Pergunte sobre esta conversa", "Sem resposta. Tente de novo.", "Escreva a pergunta depois de /btw.", "Este servidor não responde perguntas paralelas.",
 ),
 "es": (
     "Comandos", "Escribe / en el campo de mensaje para elegir un comando.", "Este comando aún no está disponible en esta versión.", "Este comando funciona dentro de una conversación. Envía un primer mensaje para iniciar una.", "Este comando no está disponible para esta conversación.", "Razonamiento visible", "Razonamiento oculto",
     "Comando no encontrado en el servidor.", "Los comandos no están disponibles ahora.", "No se pudo confirmar el resultado del comando. Revisa la conversación antes de enviarlo de nuevo.", "El servidor rechazó este comando.", "No se pudieron cargar los comandos del servidor. Se mantuvo el comando escrito.", "Local", "Servidor", "Menciones", "Archivos", "Agentes", "Skills",
     "Haz una pregunta rápida que queda fuera de la conversación", "Preguntas paralelas", "Pregunta sobre esta conversación", "Sin respuesta. Inténtalo de nuevo.", "Escribe la pregunta después de /btw.", "Este servidor no responde preguntas paralelas.",
 ),
 "fr": (
     "Commandes", "Tapez / dans le champ de message pour choisir une commande.", "Cette commande n’est pas encore disponible dans cette version.", "Cette commande fonctionne dans une conversation. Envoyez un premier message pour en démarrer une.", "Cette commande n’est pas disponible pour cette conversation.", "Raisonnement affiché", "Raisonnement masqué",
     "Commande introuvable sur le serveur.", "Les commandes sont indisponibles pour le moment.", "Le résultat de la commande n’a pas pu être confirmé. Vérifiez la conversation avant de renvoyer.", "Le serveur a refusé cette commande.", "Impossible de charger les commandes du serveur. La commande saisie a été conservée.", "Local", "Serveur", "Mentions", "Fichiers", "Agents", "Skills",
     "Posez une question rapide qui reste hors de la conversation", "Questions annexes", "Posez une question sur cette conversation", "Pas de réponse. Réessayez.", "Écrivez la question après /btw.", "Ce serveur ne répond pas aux questions annexes.",
 ),
 "de": (
     "Befehle", "Gib / in das Nachrichtenfeld ein, um einen Befehl zu wählen.", "Dieser Befehl ist in dieser Version noch nicht verfügbar.", "Dieser Befehl funktioniert in einer Unterhaltung. Sende eine erste Nachricht, um eine zu beginnen.", "Dieser Befehl ist für diese Unterhaltung nicht verfügbar.", "Denkprozess eingeblendet", "Denkprozess ausgeblendet",
     "Befehl auf dem Server nicht gefunden.", "Befehle sind derzeit nicht verfügbar.", "Das Ergebnis des Befehls konnte nicht bestätigt werden. Prüfe die Unterhaltung vor einem erneuten Senden.", "Der Server hat diesen Befehl abgelehnt.", "Serverbefehle konnten nicht geladen werden. Deine Eingabe wurde behalten.", "Lokal", "Server", "Erwähnungen", "Dateien", "Agenten", "Skills",
     "Eine kurze Nebenfrage stellen, die nicht in die Unterhaltung kommt", "Nebenfragen", "Frage zu dieser Unterhaltung", "Keine Antwort. Erneut versuchen.", "Schreibe die Frage nach /btw.", "Dieser Server beantwortet keine Nebenfragen.",
 ),
 "it": (
     "Comandi", "Digita / nel campo del messaggio per scegliere un comando.", "Questo comando non è ancora disponibile in questa versione.", "Questo comando funziona all’interno di una conversazione. Invia un primo messaggio per iniziarne una.", "Questo comando non è disponibile per questa conversazione.", "Ragionamento visibile", "Ragionamento nascosto",
     "Comando non trovato sul server.", "I comandi non sono disponibili al momento.", "Impossibile confermare l’esito del comando. Controlla la conversazione prima di inviarlo di nuovo.", "Il server ha rifiutato questo comando.", "Impossibile caricare i comandi del server. Il comando digitato è stato mantenuto.", "Locale", "Server", "Menzioni", "File", "Agenti", "Skill",
     "Fai una domanda veloce che resta fuori dalla conversazione", "Domande a margine", "Chiedi di questa conversazione", "Nessuna risposta. Riprova.", "Scrivi la domanda dopo /btw.", "Questo server non risponde alle domande a margine.",
 ),
 "ru": (
     "Команды", "Введите / в поле сообщения, чтобы выбрать команду.", "Эта команда пока недоступна в этой версии.", "Эта команда работает внутри беседы. Отправьте первое сообщение, чтобы начать её.", "Эта команда недоступна для этой беседы.", "Рассуждения показаны", "Рассуждения скрыты",
     "Команда не найдена на сервере.", "Команды сейчас недоступны.", "Не удалось подтвердить результат команды. Проверьте беседу перед повторной отправкой.", "Сервер отклонил эту команду.", "Не удалось загрузить команды сервера. Введённая команда сохранена.", "Локально", "Сервер", "Упоминания", "Файлы", "Агенты", "Навыки",
     "Задать быстрый побочный вопрос, который не попадёт в беседу", "Побочные вопросы", "Спросите об этой беседе", "Нет ответа. Попробуйте снова.", "Напишите вопрос после /btw.", "Этот сервер не отвечает на побочные вопросы.",
 ),
 "ja": (
     "コマンド", "メッセージ欄に / を入力してコマンドを選びます。", "このコマンドはこのバージョンではまだ使えません。", "このコマンドは会話の中で使えます。最初のメッセージを送って会話を始めてください。", "このコマンドはこの会話では使えません。", "思考を表示しました", "思考を非表示にしました",
     "サーバーにコマンドが見つかりません。", "現在コマンドは利用できません。", "コマンドの結果を確認できませんでした。再送する前に会話を確認してください。", "サーバーがこのコマンドを拒否しました。", "サーバーのコマンドを読み込めませんでした。入力したコマンドは保持されました。", "ローカル", "サーバー", "メンション", "ファイル", "エージェント", "スキル",
     "会話に残らない簡単な質問をする", "サイド質問", "この会話について質問", "回答がありません。もう一度お試しください。", "/btw の後に質問を書いてください。", "このサーバーはサイド質問に回答しません。",
 ),
 "ko": (
     "명령", "메시지 입력란에 /를 입력해 명령을 선택하세요.", "이 명령은 이 버전에서 아직 사용할 수 없습니다.", "이 명령은 대화 안에서 작동합니다. 첫 메시지를 보내 대화를 시작하세요.", "이 명령은 이 대화에서 사용할 수 없습니다.", "사고 과정 표시됨", "사고 과정 숨겨짐",
     "서버에서 명령을 찾을 수 없습니다.", "지금은 명령을 사용할 수 없습니다.", "명령 결과를 확인할 수 없습니다. 다시 보내기 전에 대화를 확인하세요.", "서버가 이 명령을 거부했습니다.", "서버 명령을 불러오지 못했습니다. 입력한 명령은 유지되었습니다.", "로컬", "서버", "멘션", "파일", "에이전트", "스킬",
     "대화에 남지 않는 짧은 질문하기", "곁가지 질문", "이 대화에 대해 질문하기", "답변이 없습니다. 다시 시도하세요.", "/btw 뒤에 질문을 적으세요.", "이 서버는 곁가지 질문에 답하지 않습니다.",
 ),
 "zh": (
     "命令", "在消息框中输入 / 以选择命令。", "此版本尚不支持该命令。", "该命令需在对话中使用。发送第一条消息以开始对话。", "该命令不适用于此对话。", "已显示思考过程", "已隐藏思考过程",
     "服务器上未找到该命令。", "当前无法使用命令。", "无法确认命令执行结果。重新发送前请先检查对话。", "服务器拒绝了此命令。", "无法加载服务器命令。已保留你输入的命令。", "本地", "服务器", "提及", "文件", "代理", "技能",
     "提一个不进入对话的快速问题", "附带问题", "就此对话提问", "没有回答。请重试。", "请在 /btw 后写下问题。", "此服务器不回答附带问题。",
 ),
 "hi": (
     "कमांड", "कमांड चुनने के लिए संदेश फ़ील्ड में / लिखें।", "यह कमांड इस संस्करण में अभी उपलब्ध नहीं है।", "यह कमांड बातचीत के अंदर काम करती है। बातचीत शुरू करने के लिए पहला संदेश भेजें।", "यह कमांड इस बातचीत के लिए उपलब्ध नहीं है।", "सोच दिखाई गई", "सोच छिपाई गई",
     "सर्वर पर कमांड नहीं मिला।", "कमांड अभी उपलब्ध नहीं हैं।", "कमांड के परिणाम की पुष्टि नहीं हो सकी। दोबारा भेजने से पहले बातचीत जाँचें।", "सर्वर ने इस कमांड को अस्वीकार कर दिया।", "सर्वर कमांड लोड नहीं हो सके। आपका टाइप किया कमांड सुरक्षित रखा गया है।", "स्थानीय", "सर्वर", "उल्लेख", "फ़ाइलें", "एजेंट", "स्किल्स",
     "एक छोटा अलग सवाल पूछें जो बातचीत में नहीं जुड़ता", "अलग सवाल", "इस बातचीत के बारे में पूछें", "कोई जवाब नहीं। फिर से कोशिश करें।", "/btw के बाद सवाल लिखें।", "यह सर्वर अलग सवालों के जवाब नहीं देता।",
 ),
 "bn": (
     "কমান্ড", "কমান্ড বেছে নিতে বার্তার ঘরে / লিখুন।", "এই কমান্ড এই সংস্করণে এখনও উপলব্ধ নয়।", "এই কমান্ড কথোপকথনের ভেতরে কাজ করে। একটি শুরু করতে প্রথম বার্তা পাঠান।", "এই কথোপকথনের জন্য এই কমান্ড উপলব্ধ নয়।", "চিন্তা দেখানো হচ্ছে", "চিন্তা লুকানো হয়েছে",
     "সার্ভারে কমান্ড পাওয়া যায়নি।", "এই মুহূর্তে কমান্ড উপলব্ধ নয়।", "কমান্ডের ফলাফল নিশ্চিত করা যায়নি। আবার পাঠানোর আগে কথোপকথন দেখুন।", "সার্ভার এই কমান্ডটি প্রত্যাখ্যান করেছে।", "সার্ভার কমান্ড লোড করা যায়নি। আপনার লেখা কমান্ড রাখা হয়েছে।", "স্থানীয়", "সার্ভার", "উল্লেখ", "ফাইল", "এজেন্ট", "স্কিল",
     "একটি দ্রুত পার্শ্ব প্রশ্ন করুন যা কথোপকথনে যোগ হয় না", "পার্শ্ব প্রশ্ন", "এই কথোপকথন নিয়ে জিজ্ঞাসা করুন", "কোনো উত্তর নেই। আবার চেষ্টা করুন।", "/btw-এর পরে প্রশ্নটি লিখুন।", "এই সার্ভার পার্শ্ব প্রশ্নের উত্তর দেয় না।",
 ),
 "ar": (
     "الأوامر", "اكتب / في حقل الرسالة لاختيار أمر.", "هذا الأمر غير متاح بعد في هذا الإصدار.", "يعمل هذا الأمر داخل محادثة. أرسل رسالة أولى لبدء محادثة.", "هذا الأمر غير متاح لهذه المحادثة.", "تم إظهار التفكير", "تم إخفاء التفكير",
     "لم يتم العثور على الأمر على الخادم.", "الأوامر غير متاحة حالياً.", "تعذّر تأكيد نتيجة الأمر. تحقّق من المحادثة قبل الإرسال مجدداً.", "رفض الخادم هذا الأمر.", "تعذّر تحميل أوامر الخادم. تم الاحتفاظ بالأمر الذي كتبته.", "محلي", "خادم", "إشارات", "ملفات", "وكلاء", "مهارات",
     "اطرح سؤالًا جانبيًا سريعًا يبقى خارج المحادثة", "أسئلة جانبية", "اسأل عن هذه المحادثة", "لا توجد إجابة. حاول مرة أخرى.", "اكتب السؤال بعد ‎/btw.", "هذا الخادم لا يجيب عن الأسئلة الجانبية.",
 ),
 "ur": (
     "کمانڈز", "کمانڈ چننے کے لیے پیغام کے خانے میں / لکھیں۔", "یہ کمانڈ اس ورژن میں ابھی دستیاب نہیں ہے۔", "یہ کمانڈ گفتگو کے اندر کام کرتی ہے۔ گفتگو شروع کرنے کے لیے پہلا پیغام بھیجیں۔", "یہ کمانڈ اس گفتگو کے لیے دستیاب نہیں ہے۔", "سوچ دکھائی گئی", "سوچ چھپائی گئی",
     "سرور پر کمانڈ نہیں ملا۔", "کمانڈز اس وقت دستیاب نہیں ہیں۔", "کمانڈ کے نتیجے کی تصدیق نہ ہو سکی۔ دوبارہ بھیجنے سے پہلے گفتگو دیکھیں۔", "سرور نے یہ کمانڈ مسترد کر دی۔", "سرور کمانڈز لوڈ نہ ہو سکیں۔ آپ کا لکھا ہوا کمانڈ محفوظ رکھا گیا ہے۔", "مقامی", "سرور", "حوالہ جات", "فائلیں", "ایجنٹس", "اسکلز",
     "ایک فوری ضمنی سوال پوچھیں جو گفتگو میں شامل نہیں ہوتا", "ضمنی سوالات", "اس گفتگو کے بارے میں پوچھیں", "کوئی جواب نہیں۔ دوبارہ کوشش کریں۔", "‎/btw کے بعد سوال لکھیں۔", "یہ سرور ضمنی سوالات کا جواب نہیں دیتا۔",
 ),
}
