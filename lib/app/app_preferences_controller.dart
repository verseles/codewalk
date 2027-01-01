import 'dart:convert';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, listEquals;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../platform/storage/metadata_store.dart';
import '../platform/storage/origin_lock.dart';
import '../platform/storage/storage_support.dart';
import '../shared/attention/attention.dart';
import '../shared/diagnostics/diagnostics_controller.dart';
import '../shared/l10n/l10n_bridge.dart';
import '../shared/shortcuts/shortcut_action.dart';
import '../shared/shortcuts/shortcut_binding_codec.dart';
import '../shared/theme/chat_appearance.dart';
import '../shared/theme/codewalk_palettes.dart';
import '../shared/theme/conversation_fonts.dart';
import '../shared/theme/opencode_theme_preferences.dart';
import '../shared/theme/theme_preferences.dart';

import 'app_bar_actions_codec.dart';

export 'app_bar_actions_codec.dart'
    show WorkspacePinnedAction, actionOfQuotaProvider, quotaProviderOfAction;

typedef _ActionsEdit = AppBarActionsState Function(AppBarActionsState state);

/// What closing the desktop window does: quit, or keep running minimized.
enum WindowCloseAction { close, minimize }

/// Appearance uses only the v2 metadata namespace; null locale follows the
/// device, while a chosen language code survives restarts.
class AppPreferencesController extends ChangeNotifier {
  AppPreferencesController({
    V2MetadataStore? store,
    DiagnosticsController? diagnostics,
  }) : _store = store,
       _diagnostics = diagnostics;

  final V2MetadataStore? _store;
  final DiagnosticsController? _diagnostics;
  bool _loggingEnabled = false;
  bool _loggingHydrated = false;
  bool get loggingEnabled => _loggingEnabled;

  void setLoggingEnabled(bool value) {
    if (_disposed || _loggingEnabled == value) return;
    _loggingEnabled = value;
    _diagnostics?.setEnabled(value);
    _changed('loggingEnabled');
  }

  ThemeMode _themeMode = ThemeMode.system;
  Locale? _locale;
  AppDensity _density = AppDensity.normal;
  OpenCodeThemePreset? _themePreset;
  int? _customColorSeed;
  double _contrastLevel = 0;
  bool _useAmoledDark = false;
  bool _useDynamicColor = true;
  bool _dynamicColorAvailable = false;
  bool _disposed = false;

  /// Keeps first-run defaults in memory without persisting them over old
  /// settings while macOS container data waits for a retry (#249).
  bool skipFirstRunDefaults = false;

  /// Records keys explicitly reset while old macOS data waits so Retry never
  /// restores values the user intentionally cleared (#249).
  static const clearedSettingsKey = 'cw2.containerMigration.cleared';
  final Set<String> _clearedKeys = {};
  Future<void> _clearedTail = Future.value();
  bool _loadFailed = false;
  bool _shortcutLoadFailed = false;
  static const defaultAppBarPins = <WorkspacePinnedAction>[
    WorkspacePinnedAction.contextUsage,
    WorkspacePinnedAction.newChat,
  ];
  bool _pinsLoaded = false;
  bool _pinsLoading = false;
  bool _pinsUnreadable = false;
  AppBarActionsState _actionsState = AppBarActionsState(
    pinsRaw: defaultAppBarPins.map((a) => a.name),
    legacyPins: legacyPinsMirror(defaultAppBarPins.map((a) => a.name)),
  );

  /// The edits not in storage yet, oldest first; each save applies them to
  /// what is stored then, which another tab may have changed (#767).
  final List<_ActionsEdit> _actionsEdits = [];
  Future<void> _actionsSaveTail = Future.value();
  bool _hasPhysicalKeyboard = false;
  Map<String, dynamic> _shortcutOverrides = {};

  /// The edits not in storage yet; each save applies them to what is stored
  /// then, which another tab may have changed (#788).
  final Map<String, String?> _shortcutEdits = {};
  final _shortcutSaves = KeySerialExecutor();
  Future<void>? _initialization;
  final Map<String, int> _revisions = {};
  final Set<String> _failedKeys = {};
  final Set<Future<void>> _pending = {};

  ThemeMode get themeMode => _themeMode;
  Locale? get locale => _locale;
  AppDensity get density => _density;
  OpenCodeThemePreset? get themePreset => _themePreset;
  int? get customColorSeed => _customColorSeed;
  double get contrastLevel => _contrastLevel;
  bool get useAmoledDark => _useAmoledDark;
  bool get useDynamicColor => _useDynamicColor;
  bool get dynamicColorAvailable => _dynamicColorAvailable;
  bool get hasPersistenceError =>
      _loadFailed ||
      _shortcutLoadFailed ||
      _pinsUnreadable ||
      _failedKeys.isNotEmpty;
  List<WorkspacePinnedAction> get appBarPins =>
      List.unmodifiable(_actionsState.pins);
  bool get canEditAppBarPins =>
      _store == null ||
      (_pinsLoaded && !_pinsLoading && !_pinsUnreadable && !_loadFailed);

  void setAppBarPinned(WorkspacePinnedAction action, bool pinned) {
    if (_disposed ||
        !canEditAppBarPins ||
        _actionsState.pinsRaw.contains(action.name) == pinned) {
      return;
    }
    _editActions((state) => state.withPin(action, pinned));
  }

  void _editActions(_ActionsEdit edit) {
    final next = edit(_actionsState);
    if (_sameActions(next, _actionsState)) return;
    _actionsState = next;
    if (_store != null) _actionsEdits.add(edit);
    _scheduleActionsSave();
    notifyListeners();
  }

  static bool _sameActions(AppBarActionsState a, AppBarActionsState b) =>
      listEquals(a.pinsRaw, b.pinsRaw) && listEquals(a.orderRaw, b.orderRaw);

  /// [state] with the edits storage does not have yet.
  AppBarActionsState _edited(AppBarActionsState state) =>
      _actionsEdits.fold(state, (state, edit) => edit(state));

  /// The order of the "More actions" menu and of the pins on the toolbar
  /// (#612): one order for both layouts. Until the user reorders, the pins
  /// come first as they were pinned, then the rest in the menu's own order.
  List<WorkspacePinnedAction> get appBarOrder => _orderOf(_actionsState);

  static List<WorkspacePinnedAction> _orderOf(AppBarActionsState state) {
    final order = state.order ?? state.pins;
    return List.unmodifiable([
      ...order,
      for (final action in defaultAppBarOrder)
        if (!order.contains(action)) action,
    ]);
  }

  /// The menu's order before any reordering.
  static const defaultAppBarOrder = [
    WorkspacePinnedAction.contextUsage,
    WorkspacePinnedAction.cacheUsage,
    WorkspacePinnedAction.newChat,
    WorkspacePinnedAction.settings,
    WorkspacePinnedAction.servers,
    WorkspacePinnedAction.files,
    WorkspacePinnedAction.changes,
    WorkspacePinnedAction.terminal,
    WorkspacePinnedAction.display,
    WorkspacePinnedAction.search,
    WorkspacePinnedAction.undo,
    WorkspacePinnedAction.redoNext,
    WorkspacePinnedAction.redoAll,
    WorkspacePinnedAction.compactContext,
    WorkspacePinnedAction.sideQuestions,
    WorkspacePinnedAction.myMessages,
    WorkspacePinnedAction.quotaChatGpt,
    WorkspacePinnedAction.quotaGithubCopilot,
    WorkspacePinnedAction.quotaOpenRouter,
    WorkspacePinnedAction.quotaAnthropic,
    WorkspacePinnedAction.quotaOpenCodeGo,
    WorkspacePinnedAction.quotaGemini,
  ];

  /// Moves [action] by [places] among the [shown] ones; the others keep their
  /// places in the one order (#612).
  void moveAppBarAction(
    WorkspacePinnedAction action,
    int places, {
    required List<WorkspacePinnedAction> shown,
  }) {
    if (_disposed || !canEditAppBarPins) return;
    final from = shown.indexOf(action);
    final to = from + places;
    if (from < 0 || places == 0 || to < 0 || to >= shown.length) return;
    // Kept as "past this one", which also holds in an order another tab
    // changed meanwhile.
    final passed = shown[to];
    final among = shown.toSet();
    _editActions((state) {
      final order = _orderOf(state);
      final next = [
        for (final other in order)
          if (among.contains(other) && other != action) other,
      ];
      next.insert(next.indexOf(passed) + (places > 0 ? 1 : 0), action);
      var i = 0;
      return state.withOrder([
        for (final other in order) among.contains(other) ? next[i++] : other,
      ]);
    });
  }

  /// The conversations pane beside the chat: its width stays within
  /// [sessionPaneMin]..[sessionPaneMax]; null is [sessionPaneDefault].
  static const sessionPaneMin = 160.0;
  static const sessionPaneMax = 500.0;
  static const sessionPaneDefault = 300.0;
  double? _sessionPaneWidth;
  bool _sessionPaneHidden = false;
  double? get sessionPaneWidth => _sessionPaneWidth;
  bool get sessionPaneHidden => _sessionPaneHidden;

  void setSessionPaneWidth(double? value) {
    if (value != null) {
      if (!value.isFinite) return;
      value = value.clamp(sessionPaneMin, sessionPaneMax).toDouble();
    }
    if (_disposed || _sessionPaneWidth == value) return;
    _sessionPaneWidth = value;
    _changed('sessionPaneWidth');
  }

  void setSessionPaneHidden(bool value) {
    if (_disposed || _sessionPaneHidden == value) return;
    _sessionPaneHidden = value;
    _changed('sessionPaneHidden');
  }

  /// The project files sidebar on a wide workspace (#588): its width stays
  /// within [filePaneMin]..[filePaneMax]; null is [filePaneDefault].
  static const filePaneMin = 160.0;
  static const filePaneMax = 500.0;
  static const filePaneDefault = 280.0;
  double? _filePaneWidth;
  bool _filePaneHidden = false;
  double? get filePaneWidth => _filePaneWidth;
  bool get filePaneHidden => _filePaneHidden;

  void setFilePaneWidth(double? value) {
    if (value != null) {
      if (!value.isFinite) return;
      value = value.clamp(filePaneMin, filePaneMax).toDouble();
      // Only a width other than the default is stored.
      if (value == filePaneDefault) value = null;
    }
    if (_disposed || _filePaneWidth == value) return;
    _filePaneWidth = value;
    _changed('filePaneWidth');
  }

  void setFilePaneHidden(bool value) {
    if (_disposed || _filePaneHidden == value) return;
    _filePaneHidden = value;
    _changed('filePaneHidden');
  }

  /// Inline terminal panel height (#291): persisted only on drag end (never on
  /// temporary keyboard-inset shrink).
  static const terminalPanelHeightMin = 120.0;
  static const terminalPanelHeightMax = 960.0;
  static const terminalPanelHeightDefault = 220.0;
  double? _terminalPanelHeight;
  double get terminalPanelHeight =>
      _terminalPanelHeight ?? terminalPanelHeightDefault;

  void setTerminalPanelHeight(double? value) {
    if (value != null) {
      if (!value.isFinite) return;
      value = value
          .clamp(terminalPanelHeightMin, terminalPanelHeightMax)
          .toDouble();
    }
    if (_disposed || _terminalPanelHeight == value) return;
    _terminalPanelHeight = value;
    _changed('terminalPanelHeight');
  }

  /// The terminal's letters (#773).
  static const terminalFontSizeMin = 8.0;
  static const terminalFontSizeMax = 28.0;
  static const terminalFontSizeDefault = 13.0;
  double? _terminalFontSize;
  double get terminalFontSize => _terminalFontSize ?? terminalFontSizeDefault;

  void setTerminalFontSize(double? value) {
    if (value != null) {
      if (!value.isFinite) return;
      value = value.clamp(terminalFontSizeMin, terminalFontSizeMax).toDouble();
    }
    if (_disposed || _terminalFontSize == value) return;
    _terminalFontSize = value;
    _changed('terminalFontSize');
  }

  /// How much of the extra desktop pane the timeline uses beyond its reading
  /// width (#578). Zero keeps the default; one uses the whole available lane.
  double _timelineWidth = 0;
  double get timelineWidth => _timelineWidth;

  void setTimelineWidth(double value) {
    if (!value.isFinite) return;
    value = value.clamp(0.0, 1.0).toDouble();
    if (_disposed || _timelineWidth == value) return;
    _timelineWidth = value;
    _changed('timelineWidth');
  }

  /// System and conversation text sizes stay within
  /// [textScaleMin]..[textScaleMax]; the conversation size multiplies the
  /// system size inside the chat timeline and composer only.
  static const textScaleMin = 0.8;
  static const textScaleMax = 1.6;
  static const conversationTextScaleDefault = 1.15;
  double _systemTextScale = 1;
  double _conversationTextScale = conversationTextScaleDefault;
  bool _mathRendering = true;
  double get systemTextScale => _systemTextScale;
  double get conversationTextScale => _conversationTextScale;
  bool get mathRendering => _mathRendering;

  void setSystemTextScale(double value) {
    if (!value.isFinite) return;
    value = value.clamp(textScaleMin, textScaleMax).toDouble();
    if (_disposed || _systemTextScale == value) return;
    _systemTextScale = value;
    _changed('systemTextScale');
  }

  void setConversationTextScale(double value) {
    if (!value.isFinite) return;
    value = value.clamp(textScaleMin, textScaleMax).toDouble();
    // Slider steps can land one IEEE-754 ulp away from 115%.
    if ((value - conversationTextScaleDefault).abs() < 1e-9) {
      value = conversationTextScaleDefault;
    }
    if (_disposed || _conversationTextScale == value) return;
    _conversationTextScale = value;
    _changed('conversationTextScale');
  }

  /// The fonts of the conversation's text and code (#714).
  ConversationTextFont _textFont = ConversationTextFont.robotoFlex;
  ConversationCodeFont _codeFont = ConversationCodeFont.monaspaceNeon;
  ConversationTextFont get textFont => _textFont;
  ConversationCodeFont get codeFont => _codeFont;

  void setTextFont(ConversationTextFont value) {
    if (_disposed || _textFont == value) return;
    _textFont = value;
    _changed('textFont');
  }

  void setCodeFont(ConversationCodeFont value) {
    if (_disposed || _codeFont == value) return;
    _codeFont = value;
    _changed('codeFont');
  }

  void setMathRendering(bool value) {
    if (_disposed || _mathRendering == value) return;
    _mathRendering = value;
    _changed('mathRendering');
  }

  /// Whether code blocks wrap their long lines; changed from a code block.
  bool _wrapCode = false;
  bool get wrapCode => _wrapCode;

  void setWrapCode(bool value) {
    if (_disposed || _wrapCode == value) return;
    _wrapCode = value;
    _changed('wrapCode');
  }

  /// How assistant responses reach the timeline, and whether reasoning,
  /// tool calls, and the session task list show; live and all shown by default.
  ChatRenderMode _chatRenderMode = ChatRenderMode.live;
  bool _showReasoning = true;
  bool _showToolCalls = true;
  // Each step of a stretch of work while it runs, instead of its summary;
  // off by default (#537).
  bool _expandedTools = false;
  bool _showTaskList = true;
  bool _taskListCollapsed = false;
  // On by default since #538: the final answer ends with its speed and time.
  bool _showTokensPerSecond = true;
  // On by default (#576): shows DeepSeek OFF-PEAK / PEAK 2x beside the chip.
  bool _showDeepSeekPricingWindow = true;
  // On by default (#748): shows website favicons beside external links.
  bool _showLinkFavicons = true;
  ChatRenderMode get chatRenderMode => _chatRenderMode;
  bool get showReasoning => _showReasoning;
  bool get showToolCalls => _showToolCalls;
  bool get expandedTools => _expandedTools;
  bool get showTaskList => _showTaskList;
  bool get taskListCollapsed => _taskListCollapsed;
  bool get showTokensPerSecond => _showTokensPerSecond;
  bool get showDeepSeekPricingWindow => _showDeepSeekPricingWindow;
  bool get showLinkFavicons => _showLinkFavicons;

  void setChatRenderMode(ChatRenderMode value) {
    if (_disposed || _chatRenderMode == value) return;
    _chatRenderMode = value;
    _changed('chatRenderMode');
  }

  void setShowReasoning(bool value) {
    if (_disposed || _showReasoning == value) return;
    _showReasoning = value;
    _changed('showReasoning');
  }

  void setShowToolCalls(bool value) {
    if (_disposed || _showToolCalls == value) return;
    _showToolCalls = value;
    _changed('showToolCalls');
  }

  void setExpandedTools(bool value) {
    if (_disposed || _expandedTools == value) return;
    _expandedTools = value;
    _changed('expandedTools');
  }

  void setShowTaskList(bool value) {
    if (_disposed || _showTaskList == value) return;
    _showTaskList = value;
    _changed('showTaskList');
  }

  void setTaskListCollapsed(bool value) {
    if (_disposed || _taskListCollapsed == value) return;
    _taskListCollapsed = value;
    _changed('taskListCollapsed');
  }

  void setShowTokensPerSecond(bool value) {
    if (_disposed || _showTokensPerSecond == value) return;
    _showTokensPerSecond = value;
    _changed('showTokensPerSecond');
  }

  void setShowDeepSeekPricingWindow(bool value) {
    if (_disposed || _showDeepSeekPricingWindow == value) return;
    _showDeepSeekPricingWindow = value;
    _changed('showDeepSeekPricingWindow');
  }

  void setShowLinkFavicons(bool value) {
    if (_disposed || _showLinkFavicons == value) return;
    _showLinkFavicons = value;
    _changed('showLinkFavicons');
  }

  /// Whether the composer uses the platform's native spell check,
  /// suggestions and autocorrection; on by default.
  bool _composerSpellCheck = true;
  bool get composerSpellCheck => _composerSpellCheck;

  void setComposerSpellCheck(bool value) {
    if (_disposed || _composerSpellCheck == value) return;
    _composerSpellCheck = value;
    _changed('composerSpellCheck');
  }

  /// Whether the provider quota bars are rows of blocks instead of
  /// continuous (#664); on by default, absent in storage while on.
  bool _quotaBarBlocks = true;
  bool get quotaBarBlocks => _quotaBarBlocks;

  void setQuotaBarBlocks(bool value) {
    if (_disposed || _quotaBarBlocks == value) return;
    _quotaBarBlocks = value;
    _changed('quotaBarBlocks');
  }

  /// Whether quotas show what is left instead of what was used (#665); off
  /// by default, absent in storage while off.
  bool _quotaShowRemaining = false;
  bool get quotaShowRemaining => _quotaShowRemaining;

  void setQuotaShowRemaining(bool value) {
    if (_disposed || _quotaShowRemaining == value) return;
    _quotaShowRemaining = value;
    _changed('quotaShowRemaining');
  }

  /// Whether a quota ring shows each window of its service, instead of only
  /// the most used one (#781); on by default, absent in storage while on.
  bool _quotaRingEveryWindow = true;
  bool get quotaRingEveryWindow => _quotaRingEveryWindow;

  void setQuotaRingEveryWindow(bool value) {
    if (_disposed || _quotaRingEveryWindow == value) return;
    _quotaRingEveryWindow = value;
    _changed('quotaRingEveryWindow');
  }

  /// Whether servers may notify this phone while the app is closed (#688,
  /// ADR-081); off by default, absent in storage while off.
  bool _attentionPush = false;
  bool get attentionPush => _attentionPush;

  void setAttentionPush(bool value) {
    if (_disposed || _attentionPush == value) return;
    _attentionPush = value;
    _changed('attentionPush');
  }

  /// Whether guarded experimental file writes in the Files browser are enabled
  /// (#290, ADR-067); on by default, absent in storage while on.
  bool _fileWrites = true;
  bool get fileWrites => _fileWrites;

  void setFileWrites(bool value) {
    if (_disposed || _fileWrites == value) return;
    _fileWrites = value;
    _changed('fileWrites');
  }

  /// Whether dirty file editor drafts autosave after 30 s and on focus/close
  /// (#290); off by default, absent in storage while off.
  bool _fileAutosave = false;
  bool get fileAutosave => _fileAutosave;

  void setFileAutosave(bool value) {
    if (_disposed || _fileAutosave == value) return;
    _fileAutosave = value;
    _changed('fileAutosave');
  }

  /// Whether Markdown project files open as their source instead of
  /// formatted (#689); off by default, absent in storage while off.
  bool _markdownSource = false;
  bool get markdownSource => _markdownSource;

  void setMarkdownSource(bool value) {
    if (_disposed || _markdownSource == value) return;
    _markdownSource = value;
    _changed('markdownSource');
  }

  /// Whether the Recent section shows above the projects; on by default
  /// (#610).
  bool _showRecentSessions = true;
  bool get showRecentSessions => _showRecentSessions;
  void setShowRecentSessions(bool value) {
    if (_disposed || _showRecentSessions == value) return;
    _showRecentSessions = value;
    _changed('showRecentSessions');
  }

  /// Whether the session tab strip shows; on by default.
  bool _showSessionTabs = true;
  bool _tabsGestureHintDismissed = false;
  bool get showSessionTabs => _showSessionTabs;
  bool get tabsGestureHintDismissed => _tabsGestureHintDismissed;

  void setShowSessionTabs(bool value) {
    if (_disposed || _showSessionTabs == value) return;
    _showSessionTabs = value;
    _changed('showSessionTabs');
  }

  /// The first-use hint explains the tab gestures once; dismissing it is kept.
  void setTabsGestureHintDismissed(bool value) {
    if (_disposed || _tabsGestureHintDismissed == value) return;
    _tabsGestureHintDismissed = value;
    _changed('tabsGestureHintDismissed');
  }

  /// On a desktop window: whether the session tabs and the window controls
  /// replace the system title bar (on by default), and what closing the
  /// window does (Close by default).
  bool _integratedWindowChrome = true;
  WindowCloseAction _windowCloseAction = WindowCloseAction.close;
  bool get integratedWindowChrome => _integratedWindowChrome;
  WindowCloseAction get windowCloseAction => _windowCloseAction;

  void setIntegratedWindowChrome(bool value) {
    if (_disposed || _integratedWindowChrome == value) return;
    _integratedWindowChrome = value;
    _changed('integratedWindowChrome');
  }

  void setWindowCloseAction(WindowCloseAction value) {
    if (_disposed || _windowCloseAction == value) return;
    _windowCloseAction = value;
    _changed('windowCloseAction');
  }

  /// Whether the composer's status slot rotates tips while the assistant
  /// works; on by default.
  bool _composerTips = true;
  bool get composerTips => _composerTips;

  void setComposerTips(bool value) {
    if (_disposed || _composerTips == value) return;
    _composerTips = value;
    _changed('composerTips');
  }

  /// Whether a prompt sent while the assistant works waits for the reply
  /// to finish (queue) instead of joining it (steer, the default, #470).
  bool _composerQueue = false;
  bool get composerQueue => _composerQueue;

  void setComposerQueue(bool value) {
    if (_disposed || _composerQueue == value) return;
    _composerQueue = value;
    _changed('composerQueue');
  }

  /// How each kind of notification arrives (#309); with sound by default.
  final Map<AttentionKind, AttentionMode> _attentionModes = {};
  AttentionMode attentionMode(AttentionKind kind) =>
      _attentionModes[kind] ?? AttentionMode.sound;

  static String _attentionKey(AttentionKind kind) => 'attention.${kind.name}';

  void setAttentionMode(AttentionKind kind, AttentionMode value) {
    if (_disposed || attentionMode(kind) == value) return;
    _attentionModes[kind] = value;
    _changed(_attentionKey(kind));
  }

  /// Whether notifications leave out titles and text, everywhere (#700).
  bool _attentionHideContent = false;
  bool get attentionHideContent => _attentionHideContent;

  void setAttentionHideContent(bool value) {
    if (_disposed || _attentionHideContent == value) return;
    _attentionHideContent = value;
    _changed('attentionHideContent');
  }

  /// Whether the system was asked for the permission to notify: it is asked
  /// once by itself.
  bool _attentionAsked = false;
  bool get attentionAsked => _attentionAsked;

  void setAttentionAsked() {
    if (_disposed || _attentionAsked) return;
    _attentionAsked = true;
    _changed('attentionAsked');
  }

  bool get isDisposed => _disposed;
  bool get hasPhysicalKeyboard => _hasPhysicalKeyboard;

  String shortcutBindingFor(ShortcutAction action) {
    if (!_shortcutOverrides.containsKey(action.key)) {
      return action.defaultBinding;
    }
    final value = _shortcutOverrides[action.key];
    return value is String ? value : '';
  }

  bool shortcutIsInvalid(ShortcutAction action) =>
      (_shortcutOverrides.containsKey(action.key) &&
          _shortcutOverrides[action.key] is! String) ||
      (shortcutBindingFor(action).isNotEmpty &&
          ShortcutBindingCodec.parse(shortcutBindingFor(action)) == null);

  ShortcutAction? shortcutConflict(ShortcutAction action, String binding) {
    final fingerprint = ShortcutBindingCodec.fingerprint(binding);
    if (fingerprint == null) return null;
    for (final other in ShortcutAction.values) {
      if (other != action &&
          fingerprint ==
              ShortcutBindingCodec.fingerprint(shortcutBindingFor(other))) {
        return other;
      }
    }
    return null;
  }

  /// Empty disables an action; null resets its override to the portable default.
  void setShortcutBinding(ShortcutAction action, String? binding) {
    if (_disposed) return;
    if (binding != null && binding.length > 128) {
      throw ArgumentError('Oversized shortcut');
    }
    final normalized = binding == null
        ? null
        : ShortcutBindingCodec.normalize(binding);
    if (normalized != null &&
        normalized.isNotEmpty &&
        (ShortcutBindingCodec.parse(normalized) == null ||
            shortcutConflict(action, normalized) != null)) {
      throw ArgumentError('Invalid or conflicting shortcut');
    }
    _shortcutEdits[action.key] = normalized;
    if (normalized == null) {
      _shortcutOverrides.remove(action.key);
    } else {
      _shortcutOverrides[action.key] = normalized;
    }
    _changed('shortcuts');
  }

  void resetAllShortcuts() {
    if (_disposed) return;
    for (final action in ShortcutAction.values) {
      _shortcutEdits[action.key] = null;
      _shortcutOverrides.remove(action.key);
    }
    _changed('shortcuts');
  }

  void observePhysicalKeyboard() {
    if (_disposed || _hasPhysicalKeyboard) return;
    _hasPhysicalKeyboard = true;
    notifyListeners();
  }

  Map<String, Object?> get _values => {
    'themeMode': _themeMode.name,
    'locale': _locale?.languageCode,
    'themePreset': _themePreset == null
        ? null
        : openCodeThemePresetKey(_themePreset!),
    'appDensity': switch (_density) {
      AppDensity.extraDense => 'extra_dense',
      AppDensity.extraSpacious => 'extra_spacious',
      _ => _density.name,
    },
    'customColorSeed': _customColorSeed,
    'contrastLevel': _contrastLevel,
    'useAmoledDark': _useAmoledDark,
    'useDynamicColor': _useDynamicColor,
    'loggingEnabled': _loggingEnabled,
    appBarActionsV2Key: encodeAppBarActionsV2(_actionsState),
    appBarPinsV1Key: encodeV1PinsMirror(
      legacyPinsMirror(_actionsState.pinsRaw),
    ),
    // Its own key, so a build without it keeps reading the pins (#612).
    appBarOrderV1Key: legacyOrderMirror(_actionsState.orderRaw) == null
        ? null
        : encodeV1OrderMirror(legacyOrderMirror(_actionsState.orderRaw)!),
    'sessionPaneWidth': _sessionPaneWidth,
    'sessionPaneHidden': _sessionPaneHidden ? true : null,
    'filePaneWidth': _filePaneWidth,
    'filePaneHidden': _filePaneHidden ? true : null,
    'terminalPanelHeight': _terminalPanelHeight,
    'terminalFontSize': _terminalFontSize,
    'timelineWidth': _timelineWidth == 0 ? null : _timelineWidth,
    'systemTextScale': _systemTextScale == 1 ? null : _systemTextScale,
    'conversationTextScale':
        (_conversationTextScale - conversationTextScaleDefault).abs() < 1e-9
        ? null
        : _conversationTextScale,
    'textFont': _textFont == ConversationTextFont.robotoFlex
        ? null
        : _textFont.name,
    'codeFont': _codeFont == ConversationCodeFont.monaspaceNeon
        ? null
        : _codeFont.name,
    'mathRendering': _mathRendering ? null : false,
    'wrapCode': _wrapCode ? true : null,
    'chatRenderMode': _chatRenderMode == ChatRenderMode.live
        ? null
        : _chatRenderMode.name,
    'showReasoning': _showReasoning ? null : false,
    'showToolCalls': _showToolCalls ? null : false,
    'expandedTools': _expandedTools ? true : null,
    'showTaskList': _showTaskList ? null : false,
    'taskListCollapsed': _taskListCollapsed ? true : null,
    'showTokensPerSecond': _showTokensPerSecond ? null : false,
    'showDeepSeekPricingWindow': _showDeepSeekPricingWindow ? null : false,
    'showLinkFavicons': _showLinkFavicons ? null : false,
    'composerSpellCheck': _composerSpellCheck ? null : false,
    'quotaBarBlocks': _quotaBarBlocks ? null : false,
    'quotaShowRemaining': _quotaShowRemaining ? true : null,
    'quotaRingEveryWindow': _quotaRingEveryWindow ? null : false,
    'fileWrites': _fileWrites ? null : false,
    'attentionPush': _attentionPush ? true : null,
    'fileAutosave': _fileAutosave ? true : null,
    'markdownSource': _markdownSource ? true : null,
    'composerTips': _composerTips ? null : false,
    'composerQueue': _composerQueue ? true : null,
    'showSessionTabs': _showSessionTabs ? null : false,
    'showRecentSessions': _showRecentSessions ? null : false,
    'tabsGestureHintDismissed': _tabsGestureHintDismissed ? true : null,
    'integratedWindowChrome': _integratedWindowChrome ? null : false,
    'windowCloseAction': _windowCloseAction == WindowCloseAction.close
        ? null
        : _windowCloseAction.name,
    for (final kind in AttentionKind.values)
      _attentionKey(kind): attentionMode(kind) == AttentionMode.sound
          ? null
          : attentionMode(kind).name,
    'attentionHideContent': _attentionHideContent ? true : null,
    'attentionAsked': _attentionAsked ? true : null,
    // Shortcut JSON is serialized after hydration, preserving unknown fields.
    'shortcuts': null,
  };

  Future<void> initialize() => _initialization ??= _load();

  /// Phones and tablets, where a new install starts without session tabs.
  static bool get _touchFirst => const {
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.fuchsia,
  }.contains(defaultTargetPlatform);

  Future<void> _load() async {
    final store = _store;
    if (store == null || _disposed) return;
    _shortcutLoadFailed = true;
    _pinsLoading = true;
    final revisions = Map<String, int>.of(_revisions);
    try {
      await store.ensureSchema();
      final values = <String, Object?>{};
      for (final key in _values.keys) {
        values[key] = await store.read('cw2.settings.$key');
      }
      // Accepted shortcut writes must still merge their snapshot after disposal.
      _hydrateShortcuts(values['shortcuts']);
      final migratedActions = _hydrateActions(values);
      _pinsLoading = false;
      if (_disposed) return;
      if (migratedActions && _revisions[appBarActionsV2Key] == null) {
        _scheduleActionsSave();
      }
      // A choice made while storage was loading always wins over the snapshot.
      Object? value(String key) =>
          revisions[key] == null && _revisions[key] == null
          ? values[key]
          : null;
      final mode = value('themeMode');
      if (mode is String) {
        _themeMode = ThemeMode.values.firstWhere(
          (m) => m.name == mode,
          orElse: () => ThemeMode.system,
        );
      }
      // Nothing saved yet either: storage that only lost its marker is no
      // new install. While old macOS data waits, keep missing Classic defaults
      // in memory across launches without persisting them over old settings.
      final newInstall =
          store.createdThisRun && values.values.every((value) => value == null);
      if (skipFirstRunDefaults) {
        final rawCleared = await store.read(clearedSettingsKey);
        if (rawCleared is List<String>) {
          _clearedKeys
            ..clear()
            ..addAll(rawCleared);
        }
      }
      // A new install starts on CodeWalk Classic, without the wallpaper's
      // colors (#553, #705), and, on a phone or tablet, without session tabs,
      // each saved so a later run keeps it;
      // an existing one keeps what it had.
      final firstRun = <Future<void>>[];
      void start(String key, void Function() apply) {
        final applies =
            newInstall ||
            (skipFirstRunDefaults &&
                values[key] == null &&
                !_clearedKeys.contains('cw2.settings.$key'));
        if (!applies || revisions[key] != null || _revisions[key] != null) {
          return;
        }
        apply();
        if (skipFirstRunDefaults) return;
        _revisions[key] = 0;
        // Written before the load ends, to narrow the moment a stop could
        // leave a marked storage without it; a write that fails is told
        // and retried like any other save.
        firstRun.add(_save(key, _values[key], 0));
      }

      final preset = value('themePreset');
      if (preset is String) {
        _themePreset = openCodeThemePresetFromKey(preset);
      }
      // Saved before the rest: a start cut short after any other write would
      // be an existing install, whose missing choice means wallpaper colors.
      start('useDynamicColor', () => _useDynamicColor = false);
      if (firstRun.isNotEmpty) {
        await Future.wait(firstRun);
        if (_disposed) return;
      }
      start(
        'customColorSeed',
        () => _customColorSeed = CodeWalkPalette.classic.seed,
      );
      if (_touchFirst) {
        start('showSessionTabs', () => _showSessionTabs = false);
      }
      // Only these writes: any other could be a shortcut save, which waits
      // for this load.
      if (firstRun.isNotEmpty) {
        await Future.wait(firstRun);
        if (_disposed) return;
      }
      final language = value('locale');
      if (language is String) _locale = localeForLanguageCode(language);
      final density = value('appDensity');
      if (density is String) {
        _density = switch (density) {
          'extra_dense' => AppDensity.extraDense,
          'extra_spacious' => AppDensity.extraSpacious,
          'dense' => AppDensity.dense,
          'spacious' => AppDensity.spacious,
          _ => AppDensity.normal,
        };
      }
      final seed = value('customColorSeed');
      if (seed is num && seed.isFinite && seed >= 0 && seed <= 0xFFFFFFFF) {
        _customColorSeed = seed.toInt();
      }
      final contrast = value('contrastLevel');
      if (contrast is num && contrast.isFinite) {
        _contrastLevel = contrast.toDouble().clamp(-1, 1);
      }
      final amoled = value('useAmoledDark');
      if (amoled is bool) _useAmoledDark = amoled;
      final dynamic = value('useDynamicColor');
      if (dynamic is bool) _useDynamicColor = dynamic;
      final logging = value('loggingEnabled');
      if (logging is bool) _loggingEnabled = logging;
      final paneWidth = value('sessionPaneWidth');
      if (paneWidth is num && paneWidth.isFinite) {
        _sessionPaneWidth = paneWidth.toDouble().clamp(
          sessionPaneMin,
          sessionPaneMax,
        );
      }
      final paneHidden = value('sessionPaneHidden');
      if (paneHidden is bool) _sessionPaneHidden = paneHidden;
      final filePaneWidth = value('filePaneWidth');
      if (filePaneWidth is num && filePaneWidth.isFinite) {
        _filePaneWidth = filePaneWidth.toDouble().clamp(
          filePaneMin,
          filePaneMax,
        );
      }
      final filePaneHidden = value('filePaneHidden');
      if (filePaneHidden is bool) _filePaneHidden = filePaneHidden;
      final terminalFont = value('terminalFontSize');
      if (terminalFont is num && terminalFont.isFinite) {
        _terminalFontSize = terminalFont.toDouble().clamp(
          terminalFontSizeMin,
          terminalFontSizeMax,
        );
      }
      final terminalHeight = value('terminalPanelHeight');
      if (terminalHeight is num && terminalHeight.isFinite) {
        _terminalPanelHeight = terminalHeight.toDouble().clamp(
          terminalPanelHeightMin,
          terminalPanelHeightMax,
        );
      }
      final timelineWidth = value('timelineWidth');
      if (timelineWidth is num && timelineWidth.isFinite) {
        _timelineWidth = timelineWidth.toDouble().clamp(0.0, 1.0);
      }
      // A stale or edited snapshot never hands the UI an illegal scale.
      double? scale(String key) {
        final stored = value(key);
        return stored is num && stored.isFinite
            ? stored.toDouble().clamp(textScaleMin, textScaleMax)
            : null;
      }

      _systemTextScale = scale('systemTextScale') ?? _systemTextScale;
      _conversationTextScale =
          scale('conversationTextScale') ?? _conversationTextScale;
      // An unknown stored font keeps the default.
      final textFont = value('textFont');
      _textFont =
          ConversationTextFont.values
              .where((f) => f.name == textFont)
              .firstOrNull ??
          _textFont;
      final codeFont = value('codeFont');
      _codeFont =
          ConversationCodeFont.values
              .where((f) => f.name == codeFont)
              .firstOrNull ??
          _codeFont;
      final math = value('mathRendering');
      if (math is bool) _mathRendering = math;
      final wrapCode = value('wrapCode');
      if (wrapCode is bool) _wrapCode = wrapCode;
      // An unknown stored mode keeps the default.
      final renderMode = value('chatRenderMode');
      _chatRenderMode =
          ChatRenderMode.values
              .where((m) => m.name == renderMode)
              .firstOrNull ??
          _chatRenderMode;
      final reasoning = value('showReasoning');
      if (reasoning is bool) _showReasoning = reasoning;
      final tools = value('showToolCalls');
      if (tools is bool) _showToolCalls = tools;
      final expanded = value('expandedTools');
      if (expanded is bool) _expandedTools = expanded;
      final taskList = value('showTaskList');
      if (taskList is bool) _showTaskList = taskList;
      final taskListCollapsed = value('taskListCollapsed');
      if (taskListCollapsed is bool) _taskListCollapsed = taskListCollapsed;
      final tps = value('showTokensPerSecond');
      if (tps is bool) _showTokensPerSecond = tps;
      final deepSeekPricing = value('showDeepSeekPricingWindow');
      if (deepSeekPricing is bool) {
        _showDeepSeekPricingWindow = deepSeekPricing;
      }
      final linkFavicons = value('showLinkFavicons');
      if (linkFavicons is bool) _showLinkFavicons = linkFavicons;
      final spellCheck = value('composerSpellCheck');
      if (spellCheck is bool) _composerSpellCheck = spellCheck;
      final quotaBarBlocks = value('quotaBarBlocks');
      if (quotaBarBlocks is bool) _quotaBarBlocks = quotaBarBlocks;
      final quotaShowRemaining = value('quotaShowRemaining');
      if (quotaShowRemaining is bool) _quotaShowRemaining = quotaShowRemaining;
      final everyWindow = value('quotaRingEveryWindow');
      if (everyWindow is bool) _quotaRingEveryWindow = everyWindow;
      final fileWrites = value('fileWrites');
      if (fileWrites is bool) _fileWrites = fileWrites;
      final attentionPush = value('attentionPush');
      if (attentionPush is bool) _attentionPush = attentionPush;
      final fileAutosave = value('fileAutosave');
      if (fileAutosave is bool) _fileAutosave = fileAutosave;
      final markdownSource = value('markdownSource');
      if (markdownSource is bool) _markdownSource = markdownSource;
      final tips = value('composerTips');
      if (tips is bool) _composerTips = tips;
      final queue = value('composerQueue');
      if (queue is bool) _composerQueue = queue;
      // Unknown names are skipped by the codec; new actions take default slots.
      final tabs = value('showSessionTabs');
      if (tabs is bool) _showSessionTabs = tabs;
      final recent = value('showRecentSessions');
      if (recent is bool) _showRecentSessions = recent;
      final hint = value('tabsGestureHintDismissed');
      if (hint is bool) _tabsGestureHintDismissed = hint;
      final chrome = value('integratedWindowChrome');
      if (chrome is bool) _integratedWindowChrome = chrome;
      // An unknown stored action keeps Close.
      final closeAction = value('windowCloseAction');
      _windowCloseAction =
          WindowCloseAction.values
              .where((a) => a.name == closeAction)
              .firstOrNull ??
          _windowCloseAction;
      for (final kind in AttentionKind.values) {
        final saved = value(_attentionKey(kind));
        final mode = AttentionMode.values
            .where((mode) => mode.name == saved)
            .firstOrNull;
        if (mode != null) _attentionModes[kind] = mode;
      }
      final hide = value('attentionHideContent');
      if (hide is bool) _attentionHideContent = hide;
      final asked = value('attentionAsked');
      if (asked is bool) _attentionAsked = asked;
      _loggingHydrated = true;
      _diagnostics?.setEnabled(_loggingEnabled);
      _loadFailed = false;
      _diagnostics?.record(
        DiagnosticOperation.preferencesLoad,
        DiagnosticOutcome.success,
      );
      notifyListeners();
    } catch (_) {
      _pinsLoading = false;
      if (_disposed) return;
      _loadFailed = true;
      // Cold failure grants no consent; a failed reload preserves known intent.
      if (!_loggingHydrated && !_revisions.containsKey('loggingEnabled')) {
        _loggingEnabled = false;
        _diagnostics?.setEnabled(false);
      }
      _diagnostics?.record(
        DiagnosticOperation.preferencesLoad,
        DiagnosticOutcome.failure,
        severity: DiagnosticSeverity.error,
      );
      notifyListeners();
    }
  }

  void _hydrateShortcuts(Object? raw) {
    try {
      _shortcutOverrides = _editedShortcuts(raw);
      _shortcutLoadFailed = false;
    } on FormatException {
      // Do not turn an unrelated edit into destruction of unreadable metadata.
      _shortcutLoadFailed = true;
    }
  }

  /// The stored shortcuts with the edits storage does not have yet.
  Map<String, dynamic> _editedShortcuts(Object? raw) {
    var loaded = <String, dynamic>{};
    if (raw != null) {
      if (raw is! String || raw.length > V2MetadataStore.maxPreferenceChars) {
        throw const FormatException('Invalid shortcut metadata');
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid shortcut metadata');
      }
      loaded = decoded;
    }
    for (final edit in _shortcutEdits.entries) {
      if (edit.value == null) {
        loaded.remove(edit.key);
      } else {
        loaded[edit.key] = edit.value;
      }
    }
    // Keys that another tab gave to another action are the later edit's.
    for (final binding in _shortcutEdits.values.nonNulls) {
      final keys = ShortcutBindingCodec.fingerprint(binding);
      for (final other in ShortcutAction.values) {
        if (keys == null || _shortcutEdits.containsKey(other.key)) continue;
        final held = loaded.containsKey(other.key)
            ? loaded[other.key]
            : other.defaultBinding;
        if (held is String && ShortcutBindingCodec.fingerprint(held) == keys) {
          loaded[other.key] = '';
        }
      }
    }
    return loaded;
  }

  static AppBarActionsHydration _decodeActions(Map<String, Object?> values) =>
      hydrateAppBarActions(
        rawV2: values[appBarActionsV2Key],
        rawV1Pins: values[appBarPinsV1Key],
        rawV1Order: values[appBarOrderV1Key],
        defaultPins: defaultAppBarPins
            .map((a) => a.name)
            .toList(growable: false),
      );

  bool _hydrateActions(Map<String, Object?> values) {
    final result = _decodeActions(values);
    if (!result.unreadable) _actionsState = _edited(result.state);
    _pinsLoaded = true;
    _pinsUnreadable = result.unreadable;
    return result.needsPersist;
  }

  /// Applies the edits to what is stored now, one tab at a time (#767), and
  /// writes `appBarActionsV2` with pending mirror markers first, then the
  /// pure v1 mirrors, then clears the markers so an interrupted write is never
  /// mistaken for a downgraded build's edit (#764).
  void _scheduleActionsSave() {
    final revision = (_revisions[appBarActionsV2Key] ?? 0) + 1;
    _revisions[appBarActionsV2Key] = revision;
    final store = _store;
    if (store == null) return;
    late final Future<void> pending;
    pending = _actionsSaveTail
        .then((_) async {
          if (_revisions[appBarActionsV2Key] != revision) return;
          await runExclusive(
            'cw2.settings.$appBarActionsV2Key',
            () => _saveActions(store),
          );
        })
        .then<void>(
          (_) {
            if (_disposed || _revisions[appBarActionsV2Key] != revision) return;
            _diagnostics?.record(
              DiagnosticOperation.preferencesSave,
              DiagnosticOutcome.success,
            );
            if (_failedKeys.remove(appBarActionsV2Key)) notifyListeners();
          },
          onError: (Object _, StackTrace _) {
            if (_disposed || _revisions[appBarActionsV2Key] != revision) return;
            _diagnostics?.record(
              DiagnosticOperation.preferencesSave,
              DiagnosticOutcome.failure,
              severity: DiagnosticSeverity.error,
            );
            if (_failedKeys.add(appBarActionsV2Key)) notifyListeners();
          },
        )
        .whenComplete(() => _pending.remove(pending));
    _actionsSaveTail = pending.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending.add(pending);
  }

  Future<void> _saveActions(V2MetadataStore store) async {
    final stored = _decodeActions({
      for (final key in [appBarActionsV2Key, appBarPinsV1Key, appBarOrderV1Key])
        key: await store.read('cw2.settings.$key'),
    });
    if (stored.unreadable) {
      throw const FormatException('Stored app bar actions are unreadable');
    }
    final edits = _actionsEdits.length;
    final merged = _edited(stored.state);
    if (edits > 0 || stored.needsPersist) {
      final legacyPins = legacyPinsMirror(merged.pinsRaw);
      final legacyOrder = legacyOrderMirror(merged.orderRaw);
      final staged = merged.copyWith(
        legacyPins: stored.onDiskLegacyPins,
        legacyOrder: stored.onDiskLegacyOrder,
        mirrorPending: true,
        pendingLegacyPins: legacyPins,
        pendingLegacyOrder: legacyOrder,
      );
      await _recordCleared(appBarActionsV2Key, cleared: false);
      await _recordCleared(appBarPinsV1Key, cleared: false);
      await store.write(
        'cw2.settings.$appBarActionsV2Key',
        encodeAppBarActionsV2(staged),
      );
      // Stored from here on: a retry only finishes the mirrors.
      _actionsEdits.removeRange(0, edits);
      _showActions(merged);
      await store.write(
        'cw2.settings.$appBarPinsV1Key',
        encodeV1PinsMirror(legacyPins),
      );
      if (legacyOrder == null) {
        await _recordCleared(appBarOrderV1Key, cleared: true);
        await store.remove('cw2.settings.$appBarOrderV1Key');
      } else {
        await _recordCleared(appBarOrderV1Key, cleared: false);
        await store.write(
          'cw2.settings.$appBarOrderV1Key',
          encodeV1OrderMirror(legacyOrder),
        );
      }
      await store.write(
        'cw2.settings.$appBarActionsV2Key',
        encodeAppBarActionsV2(
          merged.copyWith(legacyPins: legacyPins, legacyOrder: legacyOrder),
        ),
      );
    } else {
      _showActions(merged);
    }
  }

  /// Shows what is stored, with the edits made since.
  void _showActions(AppBarActionsState stored) {
    final next = _edited(stored);
    final changed = !_sameActions(next, _actionsState);
    _actionsState = next;
    if (changed && !_disposed) notifyListeners();
  }

  Future<void> _recordCleared(String key, {required bool cleared}) {
    final fullKey = 'cw2.settings.$key';
    final store = _store;
    if (store == null || !skipFirstRunDefaults) return Future<void>.value();
    final next = _clearedTail.then((_) async {
      final nextKeys = Set<String>.of(_clearedKeys);
      final changed = cleared
          ? nextKeys.add(fullKey)
          : nextKeys.remove(fullKey);
      if (!changed) return;
      if (nextKeys.isEmpty) {
        await store.remove(clearedSettingsKey);
      } else {
        await store.write(clearedSettingsKey, nextKeys.toList()..sort());
      }
      // Update memory only after the marker persists so retries still see it.
      _clearedKeys
        ..clear()
        ..addAll(nextKeys);
    });
    _clearedTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> _persistShortcuts() async {
    await initialize();
    const key = 'cw2.settings.shortcuts';
    await _shortcutSaves.exclusive(key, () async {
      final store = _store!;
      final edits = {..._shortcutEdits};
      final next = _editedShortcuts(await store.read(key));
      await _recordCleared('shortcuts', cleared: next.isEmpty);
      if (next.isEmpty) {
        await store.remove(key);
      } else {
        await store.write(key, jsonEncode(next));
      }
      // One changed again meanwhile has its own save.
      _shortcutEdits.removeWhere(
        (action, binding) =>
            edits.containsKey(action) && edits[action] == binding,
      );
      _shortcutLoadFailed = false;
      final shown = _editedShortcuts(jsonEncode(next));
      if (jsonEncode(shown) == jsonEncode(_shortcutOverrides)) return;
      _shortcutOverrides = shown;
      if (!_disposed) notifyListeners();
    });
  }

  void _changed(String key) {
    final revision = (_revisions[key] ?? 0) + 1;
    _revisions[key] = revision;
    _persist(key, _values[key], revision);
    notifyListeners();
  }

  void _persist(String key, Object? value, int revision) =>
      _save(key, value, revision);

  /// Starts one save and returns it, so a caller can await that save alone.
  Future<void> _save(String key, Object? value, int revision) {
    final store = _store;
    if (store == null) return Future<void>.value();
    final operation = key == 'shortcuts'
        ? _persistShortcuts()
        : value == null
        ? () async {
            if (revision > 0) await _recordCleared(key, cleared: true);
            return store.remove('cw2.settings.$key');
          }()
        : () async {
            if (revision > 0) await _recordCleared(key, cleared: false);
            return store.write('cw2.settings.$key', value);
          }();
    late final Future<void> pending;
    pending = operation
        .then<void>(
          (_) {
            if (_disposed || _revisions[key] != revision) return;
            _diagnostics?.record(
              DiagnosticOperation.preferencesSave,
              DiagnosticOutcome.success,
            );
            if (_failedKeys.remove(key)) notifyListeners();
          },
          onError: (Object _, StackTrace _) {
            if (_disposed || _revisions[key] != revision) return;
            _diagnostics?.record(
              DiagnosticOperation.preferencesSave,
              DiagnosticOutcome.failure,
              severity: DiagnosticSeverity.error,
            );
            if (_failedKeys.add(key)) notifyListeners();
          },
        )
        .whenComplete(() => _pending.remove(pending));
    _pending.add(pending);
    return pending;
  }

  Future<void> flush() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.toList());
    }
  }

  Future<void> retryPersistence() async {
    if (_disposed) return;
    if (_loadFailed || _shortcutLoadFailed || _pinsUnreadable) {
      _initialization = null;
      await initialize();
    }
    if (_disposed) return;
    for (final key in _failedKeys.toList()) {
      if (key == appBarActionsV2Key) {
        _scheduleActionsSave();
      } else {
        _persist(key, _values[key], _revisions[key] ?? 0);
      }
    }
    await flush();
  }

  void setThemeMode(ThemeMode value) {
    if (_disposed || _themeMode == value) return;
    _themeMode = value;
    _changed('themeMode');
  }

  void setLocale(Locale? value) {
    if (_disposed || _locale == value) return;
    _locale = value;
    _changed('locale');
  }

  void setDensity(AppDensity value) {
    if (_disposed || _density == value) return;
    _density = value;
    _changed('appDensity');
  }

  void setThemePreset(OpenCodeThemePreset? value) {
    if (_disposed || _themePreset == value) return;
    _themePreset = value;
    _changed('themePreset');
  }

  void setCustomColorSeed(int? value) {
    if (value != null && (value < 0 || value > 0xFFFFFFFF)) {
      throw ArgumentError.value(value);
    }
    if (_disposed || _customColorSeed == value) return;
    _customColorSeed = value;
    _changed('customColorSeed');
  }

  void setContrastLevel(double value) {
    if (!value.isFinite) throw ArgumentError.value(value);
    value = value.clamp(-1, 1);
    if (_disposed || _contrastLevel == value) return;
    _contrastLevel = value;
    _changed('contrastLevel');
  }

  void setUseAmoledDark(bool value) {
    if (_disposed || _useAmoledDark == value) return;
    _useAmoledDark = value;
    _changed('useAmoledDark');
  }

  void setUseDynamicColor(bool value) {
    if (_disposed || _useDynamicColor == value) return;
    _useDynamicColor = value;
    _changed('useDynamicColor');
  }

  void setDynamicColorAvailable(bool value) {
    if (_disposed || _dynamicColorAvailable == value) return;
    _dynamicColorAvailable = value;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }
}
