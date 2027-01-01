// GENERATED CODE with Flutter gen-l10n from lib/shared/l10n/arb. Do not edit.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'v2_localizations_ar.dart';
import 'v2_localizations_bn.dart';
import 'v2_localizations_de.dart';
import 'v2_localizations_en.dart';
import 'v2_localizations_es.dart';
import 'v2_localizations_fr.dart';
import 'v2_localizations_hi.dart';
import 'v2_localizations_it.dart';
import 'v2_localizations_ja.dart';
import 'v2_localizations_ko.dart';
import 'v2_localizations_pt.dart';
import 'v2_localizations_ru.dart';
import 'v2_localizations_ur.dart';
import 'v2_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of V2Localizations
/// returned by `V2Localizations.of(context)`.
///
/// Applications need to include `V2Localizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/v2_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: V2Localizations.localizationsDelegates,
///   supportedLocales: V2Localizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the V2Localizations.supportedLocales
/// property.
abstract class V2Localizations {
  V2Localizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static V2Localizations of(BuildContext context) {
    return Localizations.of<V2Localizations>(context, V2Localizations)!;
  }

  static const LocalizationsDelegate<V2Localizations> delegate =
      _V2LocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        // ignore: deprecated_member_use
        GlobalMaterialLocalizations.delegate,
        // ignore: deprecated_member_use
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ar'),
    Locale('bn'),
    Locale('de'),
    Locale('es'),
    Locale('fr'),
    Locale('hi'),
    Locale('it'),
    Locale('ja'),
    Locale('ko'),
    Locale('pt'),
    Locale('ru'),
    Locale('ur'),
    Locale('zh'),
  ];

  /// No description provided for @permissionPolicyAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask'**
  String get permissionPolicyAsk;

  /// No description provided for @permissionPolicyAcceptEdits.
  ///
  /// In en, this message translates to:
  /// **'Accept edits'**
  String get permissionPolicyAcceptEdits;

  /// No description provided for @permissionPolicyPlan.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get permissionPolicyPlan;

  /// No description provided for @permissionPolicyAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get permissionPolicyAuto;

  /// No description provided for @reportCount.
  ///
  /// In en, this message translates to:
  /// **'{count} subagent replies'**
  String reportCount(int count);

  /// No description provided for @reportFailures.
  ///
  /// In en, this message translates to:
  /// **'Failed: {count}'**
  String reportFailures(int count);

  /// No description provided for @reportUnnamed.
  ///
  /// In en, this message translates to:
  /// **'Subagent reply'**
  String get reportUnnamed;

  /// No description provided for @reportBy.
  ///
  /// In en, this message translates to:
  /// **'{agent} replied'**
  String reportBy(String agent);

  /// No description provided for @reportOpenChild.
  ///
  /// In en, this message translates to:
  /// **'Open sub-conversation'**
  String get reportOpenChild;

  /// No description provided for @liveSubagentsTitle.
  ///
  /// In en, this message translates to:
  /// **'Sub-agents'**
  String get liveSubagentsTitle;

  /// No description provided for @liveSubagentsActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get liveSubagentsActive;

  /// No description provided for @liveSubagentsCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get liveSubagentsCompleted;

  /// Accessible label for the subagent capsule; counts executing or awaiting a human reply.
  ///
  /// In en, this message translates to:
  /// **'{count} active sub-agents'**
  String liveSubagentsCount(int count);

  /// No description provided for @liveSubagentsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No sub-agents here.'**
  String get liveSubagentsEmpty;

  /// No description provided for @liveSubagentsUnknown.
  ///
  /// In en, this message translates to:
  /// **'Status unconfirmed'**
  String get liveSubagentsUnknown;

  /// No description provided for @liveSubagentsCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get liveSubagentsCancelled;

  /// No description provided for @liveSubagentsRecent.
  ///
  /// In en, this message translates to:
  /// **'Recent sub-conversations'**
  String get liveSubagentsRecent;

  /// CodeWalk UI string — chatAddServerToStart
  ///
  /// In en, this message translates to:
  /// **'Add a server to start chatting.'**
  String get chatAddServerToStart;

  /// CodeWalk UI string — chatConversation
  ///
  /// In en, this message translates to:
  /// **'Conversation'**
  String get chatConversation;

  /// CodeWalk UI string — chatConversations
  ///
  /// In en, this message translates to:
  /// **'Conversations'**
  String get chatConversations;

  /// CodeWalk UI string — commonCancel
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// CodeWalk UI string — onboardingConnectRunningServer
  ///
  /// In en, this message translates to:
  /// **'Connect to a running server'**
  String get onboardingConnectRunningServer;

  /// CodeWalk UI string — serversCopy
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get serversCopy;

  /// CodeWalk UI string — settingsBack
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get settingsBack;

  /// CodeWalk UI string — settingsServersTitle
  ///
  /// In en, this message translates to:
  /// **'Servers'**
  String get settingsServersTitle;

  /// CodeWalk UI string — settingsTitle
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// Shown when CodeWalk cannot resolve an incoming navigation link.
  ///
  /// In en, this message translates to:
  /// **'This link is not supported.'**
  String get unsupportedLink;

  /// CodeWalk UI string — chatRetry
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get chatRetry;

  /// CodeWalk UI string — settingsAppearanceAmoledDark
  ///
  /// In en, this message translates to:
  /// **'AMOLED dark mode'**
  String get settingsAppearanceAmoledDark;

  /// CodeWalk UI string — settingsAppearanceAmoledDarkActive
  ///
  /// In en, this message translates to:
  /// **'Use pure black surfaces while dark mode is active.'**
  String get settingsAppearanceAmoledDarkActive;

  /// CodeWalk UI string — settingsAppearanceAmoledDarkInactive
  ///
  /// In en, this message translates to:
  /// **'Switch to dark mode to enable AMOLED surfaces.'**
  String get settingsAppearanceAmoledDarkInactive;

  /// CodeWalk UI string — settingsAppearanceBrandColor
  ///
  /// In en, this message translates to:
  /// **'Brand color'**
  String get settingsAppearanceBrandColor;

  /// CodeWalk UI string — settingsAppearanceBrandColorDynamicBlocked
  ///
  /// In en, this message translates to:
  /// **'Disable wallpaper colors to pick a brand color.'**
  String get settingsAppearanceBrandColorDynamicBlocked;

  /// CodeWalk UI string — settingsAppearanceBrandColorNormal
  ///
  /// In en, this message translates to:
  /// **'Pick a color palette for the app.'**
  String get settingsAppearanceBrandColorNormal;

  /// CodeWalk UI string — settingsAppearanceBrandColorPresetBlocked
  ///
  /// In en, this message translates to:
  /// **'Switch to CodeWalk Classic to pick a brand color.'**
  String get settingsAppearanceBrandColorPresetBlocked;

  /// CodeWalk UI string — settingsAppearanceCodeWalkClassic
  ///
  /// In en, this message translates to:
  /// **'CodeWalk Classic'**
  String get settingsAppearanceCodeWalkClassic;

  /// CodeWalk UI string — settingsAppearanceContrast
  ///
  /// In en, this message translates to:
  /// **'Contrast'**
  String get settingsAppearanceContrast;

  /// CodeWalk UI string — settingsAppearanceContrastDynamicBlocked
  ///
  /// In en, this message translates to:
  /// **'Disable wallpaper colors to adjust contrast.'**
  String get settingsAppearanceContrastDynamicBlocked;

  /// CodeWalk UI string — settingsAppearanceContrastHigh
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get settingsAppearanceContrastHigh;

  /// CodeWalk UI string — settingsAppearanceContrastLow
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get settingsAppearanceContrastLow;

  /// CodeWalk UI string — settingsAppearanceContrastMedium
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get settingsAppearanceContrastMedium;

  /// CodeWalk UI string — settingsAppearanceContrastMediumHigh
  ///
  /// In en, this message translates to:
  /// **'Medium High'**
  String get settingsAppearanceContrastMediumHigh;

  /// CodeWalk UI string — settingsAppearanceContrastNormal
  ///
  /// In en, this message translates to:
  /// **'Adjust the contrast level of the color scheme.'**
  String get settingsAppearanceContrastNormal;

  /// CodeWalk UI string — settingsAppearanceContrastPresetBlocked
  ///
  /// In en, this message translates to:
  /// **'Switch to CodeWalk Classic to adjust contrast.'**
  String get settingsAppearanceContrastPresetBlocked;

  /// CodeWalk UI string — settingsAppearanceContrastReduced
  ///
  /// In en, this message translates to:
  /// **'Reduced'**
  String get settingsAppearanceContrastReduced;

  /// CodeWalk UI string — settingsAppearanceContrastStandard
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get settingsAppearanceContrastStandard;

  /// CodeWalk UI string — settingsAppearanceDark
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get settingsAppearanceDark;

  /// CodeWalk UI string — settingsAppearanceDensity
  ///
  /// In en, this message translates to:
  /// **'Density'**
  String get settingsAppearanceDensity;

  /// CodeWalk UI string — settingsAppearanceDensityDense
  ///
  /// In en, this message translates to:
  /// **'Dense'**
  String get settingsAppearanceDensityDense;

  /// CodeWalk UI string — settingsAppearanceDensityDescription
  ///
  /// In en, this message translates to:
  /// **'Apply spacing and component density across the app.'**
  String get settingsAppearanceDensityDescription;

  /// CodeWalk UI string — settingsAppearanceDensityExtraDense
  ///
  /// In en, this message translates to:
  /// **'Extra Dense'**
  String get settingsAppearanceDensityExtraDense;

  /// CodeWalk UI string — settingsAppearanceDensityExtraSpacious
  ///
  /// In en, this message translates to:
  /// **'Extra Spacious'**
  String get settingsAppearanceDensityExtraSpacious;

  /// CodeWalk UI string — settingsAppearanceDensityNormal
  ///
  /// In en, this message translates to:
  /// **'Normal'**
  String get settingsAppearanceDensityNormal;

  /// CodeWalk UI string — settingsAppearanceDensitySpacious
  ///
  /// In en, this message translates to:
  /// **'Spacious'**
  String get settingsAppearanceDensitySpacious;

  /// CodeWalk UI string — settingsAppearanceLight
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get settingsAppearanceLight;

  /// CodeWalk UI string — settingsAppearanceNoPresets
  ///
  /// In en, this message translates to:
  /// **'No preset palettes found'**
  String get settingsAppearanceNoPresets;

  /// CodeWalk UI string — settingsAppearanceOpenCodePresets
  ///
  /// In en, this message translates to:
  /// **'OpenCode Presets'**
  String get settingsAppearanceOpenCodePresets;

  /// CodeWalk UI string — settingsAppearancePresetHelper
  ///
  /// In en, this message translates to:
  /// **'Mirrors the official OpenCode Web built-in theme list.'**
  String get settingsAppearancePresetHelper;

  /// CodeWalk UI string — settingsAppearancePresetPalette
  ///
  /// In en, this message translates to:
  /// **'Preset palette'**
  String get settingsAppearancePresetPalette;

  /// CodeWalk UI string — settingsAppearanceSearchPreset
  ///
  /// In en, this message translates to:
  /// **'Search preset palette'**
  String get settingsAppearanceSearchPreset;

  /// CodeWalk UI string — settingsAppearanceSystem
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsAppearanceSystem;

  /// CodeWalk UI string — settingsAppearanceTheme
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get settingsAppearanceTheme;

  /// CodeWalk UI string — settingsAppearanceThemeDescription
  ///
  /// In en, this message translates to:
  /// **'Choose light, dark, or system mode, then keep the CodeWalk classic palette or switch to an OpenCode preset.'**
  String get settingsAppearanceThemeDescription;

  /// CodeWalk UI string — settingsAppearanceWallpaperColors
  ///
  /// In en, this message translates to:
  /// **'Use wallpaper colors'**
  String get settingsAppearanceWallpaperColors;

  /// CodeWalk UI string — settingsAppearanceWallpaperNormal
  ///
  /// In en, this message translates to:
  /// **'Extract color scheme from your device wallpaper.'**
  String get settingsAppearanceWallpaperNormal;

  /// CodeWalk UI string — settingsAppearanceWallpaperPresetBlocked
  ///
  /// In en, this message translates to:
  /// **'Switch to CodeWalk Classic to use wallpaper colors.'**
  String get settingsAppearanceWallpaperPresetBlocked;

  /// Appearance persistence failure; settings may be temporary
  ///
  /// In en, this message translates to:
  /// **'Appearance settings could not be loaded or saved. Changes remain temporary until retry succeeds.'**
  String get appearanceStorageError;

  /// CodeWalk UI string — settingsAppearanceDescription
  ///
  /// In en, this message translates to:
  /// **'Choose themes, colors, text size, and chat display'**
  String get settingsAppearanceDescription;

  /// CodeWalk UI string — settingsAppearanceTitle
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearanceTitle;

  /// CodeWalk UI string — settingsNavigationGroupExperience
  ///
  /// In en, this message translates to:
  /// **'Experience'**
  String get settingsNavigationGroupExperience;

  /// CodeWalk UI string — settingsNavigationGroupInput
  ///
  /// In en, this message translates to:
  /// **'Input'**
  String get settingsNavigationGroupInput;

  /// CodeWalk UI string — settingsNavigationGroupSetup
  ///
  /// In en, this message translates to:
  /// **'Setup'**
  String get settingsNavigationGroupSetup;

  /// CodeWalk UI string — settingsNavigationNoResults
  ///
  /// In en, this message translates to:
  /// **'No settings found'**
  String get settingsNavigationNoResults;

  /// CodeWalk UI string — settingsNavigationSearchHint
  ///
  /// In en, this message translates to:
  /// **'Search settings'**
  String get settingsNavigationSearchHint;

  /// CodeWalk UI string — settingsProvenanceCodeWalkLocal
  ///
  /// In en, this message translates to:
  /// **'CodeWalk-local'**
  String get settingsProvenanceCodeWalkLocal;

  /// CodeWalk UI string — settingsShortcutsDescription
  ///
  /// In en, this message translates to:
  /// **'Find and customize keyboard shortcuts'**
  String get settingsShortcutsDescription;

  /// CodeWalk UI string — settingsShortcutsEdit
  ///
  /// In en, this message translates to:
  /// **'Edit shortcut'**
  String get settingsShortcutsEdit;

  /// CodeWalk UI string — settingsShortcutsReset
  ///
  /// In en, this message translates to:
  /// **'Reset shortcut'**
  String get settingsShortcutsReset;

  /// CodeWalk UI string — settingsShortcutsSearch
  ///
  /// In en, this message translates to:
  /// **'Search shortcuts'**
  String get settingsShortcutsSearch;

  /// CodeWalk UI string — settingsShortcutsTitle
  ///
  /// In en, this message translates to:
  /// **'Shortcuts'**
  String get settingsShortcutsTitle;

  /// CodeWalk UI string — shortcutCloseApp
  ///
  /// In en, this message translates to:
  /// **'Close tab/application'**
  String get shortcutCloseApp;

  /// CodeWalk UI string — shortcutCloseAppDesc
  ///
  /// In en, this message translates to:
  /// **'Close the current session tab when available, otherwise close the app using platform behavior'**
  String get shortcutCloseAppDesc;

  /// CodeWalk UI string — shortcutFocusCloseDrawer
  ///
  /// In en, this message translates to:
  /// **'Focus/close drawer'**
  String get shortcutFocusCloseDrawer;

  /// CodeWalk UI string — shortcutFocusCloseDrawerDesc
  ///
  /// In en, this message translates to:
  /// **'Focus composer by default, or close drawer when open'**
  String get shortcutFocusCloseDrawerDesc;

  /// CodeWalk UI string — shortcutFocusInput
  ///
  /// In en, this message translates to:
  /// **'Focus input'**
  String get shortcutFocusInput;

  /// CodeWalk UI string — shortcutFocusInputDesc
  ///
  /// In en, this message translates to:
  /// **'Move focus to the prompt input'**
  String get shortcutFocusInputDesc;

  /// CodeWalk UI string — shortcutGroupApplication
  ///
  /// In en, this message translates to:
  /// **'Application'**
  String get shortcutGroupApplication;

  /// CodeWalk UI string — shortcutGroupGeneral
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get shortcutGroupGeneral;

  /// CodeWalk UI string — shortcutGroupModelAndAgent
  ///
  /// In en, this message translates to:
  /// **'Model and agent'**
  String get shortcutGroupModelAndAgent;

  /// CodeWalk UI string — shortcutGroupNavigation
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get shortcutGroupNavigation;

  /// CodeWalk UI string — shortcutGroupPrompt
  ///
  /// In en, this message translates to:
  /// **'Prompt'**
  String get shortcutGroupPrompt;

  /// CodeWalk UI string — shortcutGroupSession
  ///
  /// In en, this message translates to:
  /// **'Session'**
  String get shortcutGroupSession;

  /// CodeWalk UI string — shortcutNewConversation
  ///
  /// In en, this message translates to:
  /// **'New conversation'**
  String get shortcutNewConversation;

  /// CodeWalk UI string — shortcutNewConversationDesc
  ///
  /// In en, this message translates to:
  /// **'Create a new chat session'**
  String get shortcutNewConversationDesc;

  /// CodeWalk UI string — shortcutNextAgent
  ///
  /// In en, this message translates to:
  /// **'Next agent'**
  String get shortcutNextAgent;

  /// CodeWalk UI string — shortcutNextAgentDesc
  ///
  /// In en, this message translates to:
  /// **'Cycle to next available agent'**
  String get shortcutNextAgentDesc;

  /// CodeWalk UI string — shortcutNextRecentModel
  ///
  /// In en, this message translates to:
  /// **'Next recent model'**
  String get shortcutNextRecentModel;

  /// CodeWalk UI string — shortcutNextRecentModelDesc
  ///
  /// In en, this message translates to:
  /// **'Cycle through recently used models'**
  String get shortcutNextRecentModelDesc;

  /// CodeWalk UI string — shortcutNextTab
  ///
  /// In en, this message translates to:
  /// **'Next tab'**
  String get shortcutNextTab;

  /// CodeWalk UI string — shortcutNextTabDesc
  ///
  /// In en, this message translates to:
  /// **'Show the tab switcher and cycle to the next tab'**
  String get shortcutNextTabDesc;

  /// CodeWalk UI string — shortcutNextVariant
  ///
  /// In en, this message translates to:
  /// **'Next variant'**
  String get shortcutNextVariant;

  /// CodeWalk UI string — shortcutNextVariantDesc
  ///
  /// In en, this message translates to:
  /// **'Cycle through available model variants'**
  String get shortcutNextVariantDesc;

  /// CodeWalk UI string — shortcutOpenSettings
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get shortcutOpenSettings;

  /// CodeWalk UI string — shortcutOpenSettingsDesc
  ///
  /// In en, this message translates to:
  /// **'Open settings page'**
  String get shortcutOpenSettingsDesc;

  /// CodeWalk UI string — shortcutPreviousAgent
  ///
  /// In en, this message translates to:
  /// **'Previous agent'**
  String get shortcutPreviousAgent;

  /// CodeWalk UI string — shortcutPreviousAgentDesc
  ///
  /// In en, this message translates to:
  /// **'Cycle to previous available agent'**
  String get shortcutPreviousAgentDesc;

  /// CodeWalk UI string — shortcutPreviousTab
  ///
  /// In en, this message translates to:
  /// **'Previous tab'**
  String get shortcutPreviousTab;

  /// CodeWalk UI string — shortcutPreviousTabDesc
  ///
  /// In en, this message translates to:
  /// **'Show the tab switcher and cycle to the previous tab'**
  String get shortcutPreviousTabDesc;

  /// CodeWalk UI string — shortcutQuickOpenFiles
  ///
  /// In en, this message translates to:
  /// **'Quick open files'**
  String get shortcutQuickOpenFiles;

  /// CodeWalk UI string — shortcutQuickOpenFilesDesc
  ///
  /// In en, this message translates to:
  /// **'Open file quick search'**
  String get shortcutQuickOpenFilesDesc;

  /// CodeWalk UI string — shortcutQuitApp
  ///
  /// In en, this message translates to:
  /// **'Quit application'**
  String get shortcutQuitApp;

  /// CodeWalk UI string — shortcutQuitAppDesc
  ///
  /// In en, this message translates to:
  /// **'Force-exit the app'**
  String get shortcutQuitAppDesc;

  /// CodeWalk UI string — shortcutRefreshData
  ///
  /// In en, this message translates to:
  /// **'Refresh data'**
  String get shortcutRefreshData;

  /// CodeWalk UI string — shortcutRefreshDataDesc
  ///
  /// In en, this message translates to:
  /// **'Refresh current chat data'**
  String get shortcutRefreshDataDesc;

  /// CodeWalk UI string — shortcutToggleVoiceInput
  ///
  /// In en, this message translates to:
  /// **'Toggle voice input'**
  String get shortcutToggleVoiceInput;

  /// CodeWalk UI string — shortcutToggleVoiceInputDesc
  ///
  /// In en, this message translates to:
  /// **'Start or stop speech-to-text in the composer'**
  String get shortcutToggleVoiceInputDesc;

  /// CodeWalk UI string — shortcutsApply
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get shortcutsApply;

  /// CodeWalk UI string — shortcutsConflictConflict
  ///
  /// In en, this message translates to:
  /// **'Conflict with {conflict}'**
  String shortcutsConflictConflict(String conflict);

  /// CodeWalk UI string — shortcutsErrorConflict
  ///
  /// In en, this message translates to:
  /// **'Conflicts with \"{conflict}\"'**
  String shortcutsErrorConflict(String conflict);

  /// CodeWalk UI string — shortcutsErrorInvalid
  ///
  /// In en, this message translates to:
  /// **'Invalid shortcut'**
  String get shortcutsErrorInvalid;

  /// CodeWalk UI string — shortcutsErrorUnsupportedKey
  ///
  /// In en, this message translates to:
  /// **'Unsupported shortcut key'**
  String get shortcutsErrorUnsupportedKey;

  /// CodeWalk UI string — shortcutsPressKeyCombination
  ///
  /// In en, this message translates to:
  /// **'Press the key combination now'**
  String get shortcutsPressKeyCombination;

  /// CodeWalk UI string — shortcutsReset
  ///
  /// In en, this message translates to:
  /// **'Reset all'**
  String get shortcutsReset;

  /// CodeWalk UI string — shortcutsSearchEditBindings
  ///
  /// In en, this message translates to:
  /// **'Search, edit bindings, and resolve conflicts before saving.'**
  String get shortcutsSearchEditBindings;

  /// CodeWalk UI string — shortcutsSetShortcutWidget
  ///
  /// In en, this message translates to:
  /// **'Set shortcut: {label}'**
  String shortcutsSetShortcutWidget(String label);

  /// CodeWalk UI string — shortcutsTheseBindingsStored
  ///
  /// In en, this message translates to:
  /// **'These bindings are stored in CodeWalk for the current app runtime and do not edit OpenCode `tui.json` keybinds.'**
  String get shortcutsTheseBindingsStored;

  /// V2 local settings and shortcut UI
  ///
  /// In en, this message translates to:
  /// **'Unassigned'**
  String get shortcutsUnassigned;

  /// V2 local settings and shortcut UI
  ///
  /// In en, this message translates to:
  /// **'Unassign'**
  String get shortcutsUnassign;

  /// V2 local settings and shortcut UI
  ///
  /// In en, this message translates to:
  /// **'This action is unavailable in this version.'**
  String get shortcutsUnavailable;

  /// V2 local settings and shortcut UI
  ///
  /// In en, this message translates to:
  /// **'Settings could not be loaded or saved. Retry; changes may be temporary.'**
  String get settingsStorageError;

  /// V2 local settings and shortcut UI
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get settingsSearchClear;

  /// CodeWalk UI string — commonDelete
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get commonDelete;

  /// CodeWalk UI string — commonSave
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// CodeWalk UI string — onboardingCouldNotVerify
  ///
  /// In en, this message translates to:
  /// **'Could not verify the server connection.'**
  String get onboardingCouldNotVerify;

  /// CodeWalk UI string — onboardingFailed
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get onboardingFailed;

  /// CodeWalk UI string — onboardingInvalidUrl
  ///
  /// In en, this message translates to:
  /// **'Invalid URL'**
  String get onboardingInvalidUrl;

  /// CodeWalk UI string — onboardingLabel
  ///
  /// In en, this message translates to:
  /// **'Label (optional)'**
  String get onboardingLabel;

  /// CodeWalk UI string — onboardingNotAvailable
  ///
  /// In en, this message translates to:
  /// **'not available'**
  String get onboardingNotAvailable;

  /// CodeWalk UI string — onboardingPassword
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get onboardingPassword;

  /// CodeWalk UI string — onboardingPasswordRequired
  ///
  /// In en, this message translates to:
  /// **'Enter password'**
  String get onboardingPasswordRequired;

  /// CodeWalk UI string — onboardingReady
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get onboardingReady;

  /// CodeWalk UI string — onboardingServerUrl
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get onboardingServerUrl;

  /// CodeWalk UI string — onboardingStarting
  ///
  /// In en, this message translates to:
  /// **'Starting'**
  String get onboardingStarting;

  /// CodeWalk UI string — onboardingStopping
  ///
  /// In en, this message translates to:
  /// **'Stopping'**
  String get onboardingStopping;

  /// CodeWalk UI string — serversAddServer
  ///
  /// In en, this message translates to:
  /// **'Add Server'**
  String get serversAddServer;

  /// V2 add-server flow
  ///
  /// In en, this message translates to:
  /// **'Harness'**
  String get serversHarness;

  /// V2 add-server flow
  ///
  /// In en, this message translates to:
  /// **'Coming soon'**
  String get serversComingSoon;

  /// V2 add-server flow
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get serversMethodManual;

  /// V2 add-server flow
  ///
  /// In en, this message translates to:
  /// **'Save anyway'**
  String get hostsSaveAnyway;

  /// V2 add-server flow
  ///
  /// In en, this message translates to:
  /// **'The server is saved as Offline and checked again automatically.'**
  String get hostsSaveAnywayHint;

  /// V2 server list: a saved server asked to wait until a time
  ///
  /// In en, this message translates to:
  /// **'The server asked to wait until {time}.'**
  String serversWaitUntil(String time);

  /// V2 server list: a saved server asked to wait more than a day
  ///
  /// In en, this message translates to:
  /// **'The server asked to wait more than a day. It is checked again when CodeWalk restarts.'**
  String get serversWaitNoEnd;

  /// CodeWalk UI string — serversNoServersFound
  ///
  /// In en, this message translates to:
  /// **'No servers found'**
  String get serversNoServersFound;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'This server runs OpenCode 1. CodeWalk 2 needs OpenCode 2.'**
  String get hostsLegacyExplanation;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Run opencode upgrade on your server. Minimum: 2.0.20. CodeWalk does not install or change your server.'**
  String get hostsUpgradeInstructions;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Download CodeWalk 1'**
  String get hostsLegacyDownload;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Server upgrade required'**
  String get hostsUpgradeRequired;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Check the URL, TLS and VPN connection.'**
  String get hostsTransportHelp;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'This browser blocks plain HTTP from a secure page. Use an https:// address for this server, or the CodeWalk app for Android, Linux, Windows or macOS.'**
  String get hostsBrowserNeedsHttps;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'The browser could not reach the server. Check the address, that the server is running, and that it allows this site: opencode service set cors {origin}'**
  String hostsWebUnreachable(String origin);

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Check the server password or pairing credentials.'**
  String get hostsAuthRequired;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Could not load or save profiles. Retry to reconcile the saved state.'**
  String get hostsProfileStorageError;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'The server requested a delay. Retry after the indicated time; no automatic retry is running.'**
  String get hostsRetryLater;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Check connection'**
  String get hostsCheckConnection;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Pair a server'**
  String get pairingTitle;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Scan QR'**
  String get pairingScanQr;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Open QR image'**
  String get pairingImageQr;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Pairing link'**
  String get pairingLink;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Confirm and pair'**
  String get pairingConfirm;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'This link is invalid, expired or already used. Generate a new link.'**
  String get pairingRejected;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'The pairing outcome is unknown. Generate a new link; this request will not be repeated.'**
  String get pairingUncertain;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Could not read this QR. Use a PNG/JPEG image or paste the link.'**
  String get pairingCaptureError;

  /// How to get a pairing link or QR code; {command} is what to run on the server
  ///
  /// In en, this message translates to:
  /// **'On the server, run {command}, then scan the QR code it shows or paste one of its links.'**
  String pairingCommandHint(String command);

  /// Above the addresses a pairing QR code offers for one server
  ///
  /// In en, this message translates to:
  /// **'This server has several addresses. The first one that answers will be used.'**
  String get pairingAddresses;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Renew token'**
  String get pairingRenew;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Pair again'**
  String get pairingAgain;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Declared token expiry'**
  String get pairingExpires;

  /// V2 pairing and credential lifecycle
  ///
  /// In en, this message translates to:
  /// **'Paired'**
  String get pairingPaired;

  /// CodeWalk UI string — chatLoadMore
  ///
  /// In en, this message translates to:
  /// **'Load more'**
  String get chatLoadMore;

  /// CodeWalk UI string — chatRefresh
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get chatRefresh;

  /// CodeWalk UI string — commonCopiedToClipboard
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get commonCopiedToClipboard;

  /// CodeWalk UI string — logsAppLogs
  ///
  /// In en, this message translates to:
  /// **'App Logs'**
  String get logsAppLogs;

  /// CodeWalk UI string — logsClear
  ///
  /// In en, this message translates to:
  /// **'Clear logs'**
  String get logsClear;

  /// CodeWalk UI string — logsCopyFiltered
  ///
  /// In en, this message translates to:
  /// **'Copy filtered logs'**
  String get logsCopyFiltered;

  /// CodeWalk UI string — logsEnableLogging
  ///
  /// In en, this message translates to:
  /// **'Enable app logging'**
  String get logsEnableLogging;

  /// CodeWalk UI string — logsEnableLoggingDescription
  ///
  /// In en, this message translates to:
  /// **'Collect in-memory diagnostic logs. Keep this off unless you are troubleshooting.'**
  String get logsEnableLoggingDescription;

  /// CodeWalk UI string — logsFilterAll
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get logsFilterAll;

  /// CodeWalk UI string — logsLevel
  ///
  /// In en, this message translates to:
  /// **'Level'**
  String get logsLevel;

  /// CodeWalk UI string — logsLoggingDisabledDescription
  ///
  /// In en, this message translates to:
  /// **'CodeWalk is not collecting detailed app logs. Enable logging only when you need diagnostics.'**
  String get logsLoggingDisabledDescription;

  /// CodeWalk UI string — logsLoggingDisabledTitle
  ///
  /// In en, this message translates to:
  /// **'Logging is disabled'**
  String get logsLoggingDisabledTitle;

  /// CodeWalk UI string — logsNoLogsYet
  ///
  /// In en, this message translates to:
  /// **'No logs captured yet.'**
  String get logsNoLogsYet;

  /// CodeWalk UI string — logsNoMatchingLogs
  ///
  /// In en, this message translates to:
  /// **'No logs match the current filters.'**
  String get logsNoMatchingLogs;

  /// CodeWalk UI string — logsTaskStatusCanceled
  ///
  /// In en, this message translates to:
  /// **'canceled'**
  String get logsTaskStatusCanceled;

  /// CodeWalk UI string — logsTaskStatusError
  ///
  /// In en, this message translates to:
  /// **'error'**
  String get logsTaskStatusError;

  /// CodeWalk UI string — logsTaskStatusOk
  ///
  /// In en, this message translates to:
  /// **'ok'**
  String get logsTaskStatusOk;

  /// About release history entry subtitle
  ///
  /// In en, this message translates to:
  /// **'Recent announcements and changelogs'**
  String get releaseHistoryDescription;

  /// No cached changelog available after a failed fetch
  ///
  /// In en, this message translates to:
  /// **'Unable to load release history. Check your connection and try again.'**
  String get releaseHistoryLoadError;

  /// Cached release notes remain readable after a failed refresh
  ///
  /// In en, this message translates to:
  /// **'Showing a saved copy. Refresh failed; newer notes may be missing.'**
  String get releaseHistoryStale;

  /// Permanent release history entry and page title
  ///
  /// In en, this message translates to:
  /// **'Release history'**
  String get releaseHistoryTitle;

  /// CodeWalk UI string — settingsGroupHelp
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get settingsGroupHelp;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Load host catalog'**
  String get diagnosticsHostCatalog;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Check host'**
  String get diagnosticsHostProbe;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Save profile'**
  String get diagnosticsProfileSave;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Remove profile'**
  String get diagnosticsProfileRemove;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Load preferences'**
  String get diagnosticsPreferencesLoad;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Save preferences'**
  String get diagnosticsPreferencesSave;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Load release history'**
  String get diagnosticsArchiveLoad;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Save release history'**
  String get diagnosticsArchiveSave;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Information'**
  String get diagnosticsInfo;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Warning'**
  String get diagnosticsWarning;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get diagnosticsError;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Unable to copy logs.'**
  String get diagnosticsCopyFailed;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Logs copied; the copy was limited to 64 KiB.'**
  String get diagnosticsCopyTruncated;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Memory only: operation, outcome, severity, UTC time, bounded duration, category, counts and opaque per-run link numbers. No content, credentials, commands, paths or addresses are collected.'**
  String get diagnosticsPrivacy;

  /// CodeWalk UI string — logsPerformanceDuration
  ///
  /// In en, this message translates to:
  /// **'{elapsedMs} ms'**
  String logsPerformanceDuration(int elapsedMs);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Select a saved profile'**
  String get sessionsSelectProfile;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'No sessions in the loaded results.'**
  String get sessionsEmpty;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Loading sessions…'**
  String get sessionsLoading;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Previous results; refresh has not succeeded yet.'**
  String get sessionsPreviousResults;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Local limit reached (200 sessions or 10 pages). These results may be incomplete.'**
  String get sessionsLimit;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Read-only details. Conversation history is unavailable in this preview.'**
  String get sessionsHistoryUnavailable;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Session reading is unavailable on this platform.'**
  String get sessionsUnavailable;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Could not read sessions. Refresh or retry loading the next page manually.'**
  String get sessionsReadFailed;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Session reading timed out. Retry manually.'**
  String get sessionsTimeout;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Invalid continuation. Refresh to start a new list.'**
  String get sessionsInvalidCursor;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The server limited requests. Wait before retrying manually.'**
  String get sessionsRateLimited;

  /// CodeWalk UI string — sessionExportUntitled
  ///
  /// In en, this message translates to:
  /// **'Untitled session'**
  String get sessionExportUntitled;

  /// CodeWalk UI string — chatMessageMessagePartUnavailable
  ///
  /// In en, this message translates to:
  /// **'Message part unavailable'**
  String get chatMessageMessagePartUnavailable;

  /// CodeWalk UI string — chatMessageThinkingProcess
  ///
  /// In en, this message translates to:
  /// **'Thinking Process'**
  String get chatMessageThinkingProcess;

  /// CodeWalk UI string — chatMessageYou
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get chatMessageYou;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'View history'**
  String get historyOpen;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'Read-only history'**
  String get historyReadOnly;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'Live state and delivery are not verified.'**
  String get historyUnverified;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'No history items in this page.'**
  String get historyEmpty;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'Local history limit reached; more items may exist.'**
  String get historyLimit;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'The server version changed. Refresh to start again.'**
  String get historySourceChanged;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'History could not be read. Check the server and try again.'**
  String get historyUnavailable;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'Sending is unavailable in this read-only preview.'**
  String get historySendUnavailable;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'Assistant'**
  String get historyAssistant;

  /// V2 auxiliary read-only history preview
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get historyDetails;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Open live'**
  String get liveOpen;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Live session (read-only)'**
  String get liveReadOnly;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get liveConnecting;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Loading the latest state…'**
  String get liveHydrating;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get liveLive;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Reconnecting…'**
  String get liveReconnecting;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Not up to date; showing the last synced state.'**
  String get liveStale;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Last synced'**
  String get liveLastSynced;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'This session could not be kept up to date.'**
  String get liveDegraded;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'This session no longer exists on the server.'**
  String get liveEvicted;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'This server version is not supported for the live view.'**
  String get liveIncompatible;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Interrupted; continuation not confirmed'**
  String get liveResuming;

  /// An observed interrupted assistant step, not a terminal turn outcome
  ///
  /// In en, this message translates to:
  /// **'Response interrupted.'**
  String get liveStepInterrupted;

  /// A previously observed execution is inactive without a new confirmed outcome
  ///
  /// In en, this message translates to:
  /// **'The execution is not active; its outcome is unconfirmed.'**
  String get liveExecutionUnconfirmed;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get liveRunning;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get liveIdle;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Last turn succeeded'**
  String get liveOutcomeSucceeded;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Last turn failed'**
  String get liveOutcomeFailed;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Last turn interrupted'**
  String get liveOutcomeInterrupted;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Waiting for your answer'**
  String get liveNeedsYou;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Too many live sessions are open for this server.'**
  String get liveCapacity;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'The live view could not be opened. Check the server and try again.'**
  String get liveUnavailable;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Prompt sending is unavailable in this view.'**
  String get liveSendUnavailable;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get liveRetry;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Live session'**
  String get composerLiveSession;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get composerHint;

  /// V2 live session composer (#484)
  ///
  /// In en, this message translates to:
  /// **'Type / for commands'**
  String get composerHintCommands;

  /// V2 live session composer (#484)
  ///
  /// In en, this message translates to:
  /// **'Attachments and canned answers are coming soon'**
  String get composerAttachSoon;

  /// V2 composer voice input, native recognizer (#307)
  ///
  /// In en, this message translates to:
  /// **'Voice input'**
  String get composerVoice;

  /// V2 composer voice input, native recognizer (#307)
  ///
  /// In en, this message translates to:
  /// **'Stop voice input'**
  String get composerVoiceStop;

  /// V2 composer voice input, native recognizer (#307)
  ///
  /// In en, this message translates to:
  /// **'Voice input isn’t available on this device'**
  String get composerVoiceUnavailable;

  /// V2 composer voice input, native recognizer (#307)
  ///
  /// In en, this message translates to:
  /// **'Allow microphone access to use voice input'**
  String get composerVoiceDenied;

  /// V2 composer voice input, native recognizer (#307)
  ///
  /// In en, this message translates to:
  /// **'Voice input stopped unexpectedly'**
  String get composerVoiceFailed;

  /// V2 message bubble options (#492)
  ///
  /// In en, this message translates to:
  /// **'Copy all text'**
  String get messageCopyAll;

  /// V2 message action bar (#539)
  ///
  /// In en, this message translates to:
  /// **'Message actions'**
  String get messageActions;

  /// V2 message action bar (#539)
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get messageMoreActions;

  /// V2 message action bar (#539)
  ///
  /// In en, this message translates to:
  /// **'The fork may have been created. Check your conversations.'**
  String get messageForkUncertain;

  /// V2 message image sharing (#540)
  ///
  /// In en, this message translates to:
  /// **'Share as image'**
  String get messageShareImage;

  /// V2 message image sharing (#540)
  ///
  /// In en, this message translates to:
  /// **'Save as image'**
  String get messageSaveImage;

  /// V2 message image sharing (#540)
  ///
  /// In en, this message translates to:
  /// **'Too long to share as an image'**
  String get messageImageTooLong;

  /// V2 message image sharing (#540)
  ///
  /// In en, this message translates to:
  /// **'The image could not be made'**
  String get messageImageFailed;

  /// V2 message image sharing (#540)
  ///
  /// In en, this message translates to:
  /// **'Image saved'**
  String get messageImageSaved;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Read aloud'**
  String get readAloudTitle;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Read aloud'**
  String get readAloudEnable;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Offer Read aloud in the message bar'**
  String get readAloudEnableDescription;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Voice service'**
  String get readAloudProvider;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Microsoft Edge (experimental)'**
  String get readAloudProviderEdge;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Device voice'**
  String get readAloudProviderSystem;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'OpenAI-compatible'**
  String get readAloudProviderOpenAi;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'ElevenLabs'**
  String get readAloudProviderElevenLabs;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'NVIDIA NIM'**
  String get readAloudProviderNim;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Experimental: uses Microsoft Edge\'\'s unofficial read-aloud service. The message text goes to Microsoft.'**
  String get readAloudEdgeNotice;

  /// V2 read aloud with the device's own voice (#554)
  ///
  /// In en, this message translates to:
  /// **'Offline: only voices installed on this device are offered, so the message text never leaves it.'**
  String get readAloudSystemNotice;

  /// V2 read aloud: pitch slider, device voice only (#554)
  ///
  /// In en, this message translates to:
  /// **'Pitch'**
  String get readAloudPitch;

  /// V2 read aloud: snackbar action when Edge is unreachable and the device voice is available (#554)
  ///
  /// In en, this message translates to:
  /// **'Use the device voice'**
  String get readAloudUseDeviceVoice;

  /// V2 Group 8 #555/#554
  ///
  /// In en, this message translates to:
  /// **'Open Android speech settings'**
  String get readAloudDeviceSettings;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'The message text goes to {service}.'**
  String readAloudCloudNotice(String service);

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get readAloudVoice;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Default for your language'**
  String get readAloudVoiceDefault;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Could not load the voices'**
  String get readAloudVoicesFailed;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get readAloudModel;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get readAloudBaseUrl;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Use https for addresses outside this device or network'**
  String get readAloudBaseUrlInsecure;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Forward'**
  String get messageForward;

  /// V2 forward a message: server-wide search group (#555)
  ///
  /// In en, this message translates to:
  /// **'Other projects'**
  String get messageForwardOtherProjects;

  /// V2 forward a message: leave the multi-message selection (#555)
  ///
  /// In en, this message translates to:
  /// **'Cancel selection'**
  String get messageSelectionCancel;

  /// V2 Group 8 #555/#554
  ///
  /// In en, this message translates to:
  /// **'Only conversations in open projects are searched.'**
  String get messageForwardSearchScope;

  /// V2 Group 8 #555/#554
  ///
  /// In en, this message translates to:
  /// **'Attachments not forwarded: {count}'**
  String messageForwardAttachmentsOmitted(Object count);

  /// V2 Group 8 #555/#554
  ///
  /// In en, this message translates to:
  /// **'Forwarded'**
  String get messageForwarded;

  /// What a screen reader says for the mark of a dictated message (#659)
  ///
  /// In en, this message translates to:
  /// **'Dictated'**
  String get messageDictated;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Forward to…'**
  String get messageForwardTitle;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Forwarded from: {origin}'**
  String messageForwardFrom(String origin);

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Search conversations'**
  String get messageForwardSearch;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'{count} selected'**
  String messageForwardSelected(int count);

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'No open projects'**
  String get messageForwardNoProjects;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'No other conversations in your open projects'**
  String get messageForwardNoSessions;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'No conversations match'**
  String get messageForwardNoMatch;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'The conversations could not be loaded'**
  String get messageForwardLoadFailed;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'The server is offline'**
  String get messageForwardOffline;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get messageForwardStop;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get messageForwardSending;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get messageForwardQueued;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get messageForwardSent;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not confirmed: open it to check. It is never sent again on its own.'**
  String get messageForwardUnconfirmed;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Stopped before sending'**
  String get messageForwardStopped;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not sent: the conversation is gone or archived'**
  String get messageForwardMissGone;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not sent: the conversation stayed busy'**
  String get messageForwardMissBusy;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not sent: too many conversations are open'**
  String get messageForwardMissCapacity;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not sent: this conversation cannot receive it'**
  String get messageForwardMissUnavailable;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not sent: the server refused it'**
  String get messageForwardMissRefused;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Not sent: the server is offline'**
  String get messageForwardMissOffline;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Forwarded to 1 conversation} other{Forwarded to {count} conversations}}'**
  String messageForwardDone(int count);

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'Sent to {done} of {total}'**
  String messageForwardPartial(int done, int total);

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get messageForwardNow;

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'{count} min'**
  String messageForwardMinutes(int count);

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'{count} h'**
  String messageForwardHours(int count);

  /// V2 forward a message (#542)
  ///
  /// In en, this message translates to:
  /// **'{count} d'**
  String messageForwardDays(int count);

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get readAloudApiKey;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'A key is saved on this device'**
  String get readAloudApiKeySaved;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get readAloudSave;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get readAloudClear;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get readAloudSpeed;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Test phrase'**
  String get readAloudTestPhrase;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Hello! This is how messages will sound.'**
  String get readAloudTestPhraseDefault;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Test voice'**
  String get readAloudTest;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Read aloud'**
  String get readAloudAction;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Stop reading'**
  String get readAloudStop;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get readAloudPause;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get readAloudResume;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Preparing audio…'**
  String get readAloudPreparing;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get readAloudSettings;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Could not reach the voice service'**
  String get readAloudFailOffline;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'The voice service refused the key'**
  String get readAloudFailUnauthorized;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'The voice service is busy; try again later'**
  String get readAloudFailRateLimited;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Too long to read aloud'**
  String get readAloudFailTooLong;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Nothing to read aloud'**
  String get readAloudFailNoAudio;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'The voice service refused the request'**
  String get readAloudFailRejected;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Set up read aloud first'**
  String get readAloudFailNotConfigured;

  /// V2 read aloud (#541)
  ///
  /// In en, this message translates to:
  /// **'Read aloud is unavailable here'**
  String get readAloudFailUnavailable;

  /// V2 read aloud: another app or a call holds the sound (#667)
  ///
  /// In en, this message translates to:
  /// **'A call or another app is using the sound; try again after it'**
  String get readAloudFailBusy;

  /// V2 read aloud: the service refused the key for this voice or model (#733)
  ///
  /// In en, this message translates to:
  /// **'The voice service did not accept this key for this voice. The key may be wrong, or its account may not have this voice service. Check the key, or use another service or a server of your own.'**
  String get readAloudFailNoAccess;

  /// V2 read aloud: why the voice list may differ, after the reason its list could not be read (#733)
  ///
  /// In en, this message translates to:
  /// **'These are the voices the service documents for this model.'**
  String get readAloudVoicesDocumented;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Car mode'**
  String get voiceModeCar;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Voice mode'**
  String get voiceModeVoice;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Voice mode on: I will listen to your answers instead of reading them. Answer in plain running text, short and easy to follow by ear, without lists, tables, code blocks, links or emojis, unless I ask for them. If you need a decision, ask one question at a time, with simple options.'**
  String get voiceModeInstructionOn;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Voice mode off: you can go back to answering in the normal format, as before.'**
  String get voiceModeInstructionOff;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'The answer is on the screen.'**
  String get voiceModeOnScreen;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'The rest is on the screen.'**
  String get voiceModeRestOnScreen;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Answer on the screen.'**
  String get voiceModeAnswerThere;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'The agent asks for permission: {title}'**
  String voiceModePermission(String title);

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'The agent asks: {title}'**
  String voiceModeQuestion(String title);

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Options: {options}.'**
  String voiceModeOptions(String options);

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'A plan is waiting for your approval.'**
  String get voiceModePlan;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Read aloud is off, so nothing will be read.'**
  String get voiceModeNothingRead;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Turn on'**
  String get voiceModeTurnOn;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'You can choose a word that sends what you dictate.'**
  String get voiceModeSendWordHint;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Choose'**
  String get voiceModeChoose;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get voiceModeNotNow;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Talk and listen: larger text, and answers read aloud as they arrive'**
  String get voiceModeDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Offer this mode'**
  String get voiceModeEnable;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Turned off, its button never shows and the mode ends'**
  String get voiceModeEnableDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Always show the button'**
  String get voiceModeAlwaysShow;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'In every conversation, above the message field, to turn the mode on and off'**
  String get voiceModeAlwaysShowDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Detect when you are driving'**
  String get voiceModeDetect;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Only while the app is open, and only to show the button: you turn the mode on'**
  String get voiceModeDetectDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Economical: physical activity'**
  String get voiceModeDetectActivity;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Android tells the app when you are in a vehicle. Little battery, no location.'**
  String get voiceModeDetectActivityDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Needs Google Play services, which this phone does not have'**
  String get voiceModeDetectActivityMissing;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'To notice that you are in a vehicle, the app needs Android’s physical activity permission. It uses little battery and no location.'**
  String get voiceModeDetectWhy;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get voiceModeDetectAllow;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Android no longer asks for this permission. Allow physical activity in the app’s system settings.'**
  String get voiceModeDetectBlocked;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'GPS: your speed'**
  String get voiceModeDetectGps;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Uses your location and much more battery while the app is open'**
  String get voiceModeDetectGpsDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'To read your speed, the app needs your precise location while it is open. The location stays on this phone and is not kept. GPS uses much more battery.'**
  String get voiceModeDetectGpsWhy;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Precise location was not allowed, so nothing changed.'**
  String get voiceModeDetectGpsRefused;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'My car'**
  String get voiceModeMyCar;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'The button shows while this Bluetooth audio device is connected. Android Auto needs no choice.'**
  String get voiceModeMyCarDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get voiceModeMyCarNone;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Connect the phone to your car’s Bluetooth, then choose it here.'**
  String get voiceModeMyCarConnect;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Do you talk to the app while driving? It can show the car mode button when you are in a vehicle. For that it needs Android’s physical activity permission: little battery and no location. You can change this in Settings.'**
  String get voiceModeDetectOffer;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Text size in this mode'**
  String get voiceModeTextSize;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Large microphone'**
  String get voiceModeLargeMic;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'One large button speaks and sends, with the message field always open. What you dictate goes after 3 seconds, unless you cancel.'**
  String get voiceModeLargeMicDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Read answers aloud'**
  String get voiceModeRead;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Final answers, questions and permission requests of the open conversation. Only a tap answers them.'**
  String get voiceModeReadDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'Sounds'**
  String get voiceModeSounds;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'A short one when a message was sent, and another when something failed'**
  String get voiceModeSoundsDescription;

  /// V2 car and voice mode (#667)
  ///
  /// In en, this message translates to:
  /// **'None yet'**
  String get voiceModeNoSendWords;

  /// V2 waiting messages (#486)
  ///
  /// In en, this message translates to:
  /// **'Send now'**
  String get composerSendNow;

  /// V2 waiting messages (#486)
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get composerWaitingEdit;

  /// V2 model and agent switches in the conversation (#426)
  ///
  /// In en, this message translates to:
  /// **'Model switched to {name}'**
  String liveSwitchedModel(String name);

  /// V2 model and agent switches in the conversation (#426)
  ///
  /// In en, this message translates to:
  /// **'Agent switched to {name}'**
  String liveSwitchedAgent(String name);

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'Search conversation'**
  String get liveSearch;

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String liveSearchCount(int current, int total);

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get liveSearchNone;

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'Older match'**
  String get liveSearchOlder;

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'Newer match'**
  String get liveSearchNewer;

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'Close search'**
  String get liveSearchClose;

  /// V2 Group 8 #555/#554
  ///
  /// In en, this message translates to:
  /// **'Forward selected messages'**
  String get shortcutForwardMessages;

  /// V2 Group 8 #555/#554
  ///
  /// In en, this message translates to:
  /// **'Forward the selected messages as one combined prompt'**
  String get shortcutForwardMessagesDesc;

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'Search conversation'**
  String get shortcutSearchConversation;

  /// V2 conversation search (#462)
  ///
  /// In en, this message translates to:
  /// **'Find text in the open conversation; F3 and Shift+F3 move between matches'**
  String get shortcutSearchConversationDesc;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get composerSend;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Steer'**
  String get composerSteer;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get composerQueue;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Steering'**
  String get composerSteering;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get composerQueued;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get composerCancel;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Steer now'**
  String get composerMoveToSteer;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Move to queue'**
  String get composerMoveToQueue;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Joins the reply in progress'**
  String get composerSteerHint;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Waits until the reply finishes'**
  String get composerQueueHint;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Tip: Hold Send to choose between steering and queueing'**
  String get composerTipHoldSend;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get composerCheckAgain;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Send again (may duplicate)'**
  String get composerSendAgain;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get composerDiscard;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get composerSending;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Delivery not confirmed'**
  String get composerNotConfirmed;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Cancellation not confirmed yet'**
  String get composerCancelling;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get composerNotSent;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'This message could not be saved on this device, so it was not sent.'**
  String get composerNoticeNotSaved;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Too many unsent messages are kept on this device. Discard one to send more.'**
  String get composerNoticeFull;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The saved messages could not be read; sending is unavailable.'**
  String get composerNoticeUnreadable;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'This message cannot be sent here.'**
  String get composerNoticeUnavailable;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The server refused this message because the session changed. Your text was kept.'**
  String get composerNoticeConflict;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Another message already uses this message’s identity; it was not sent again.'**
  String get composerNoticeIdentity;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The server did not accept this message. Your text was kept.'**
  String get composerNoticeRejected;

  /// A message refused because the session's folder was deleted or moved on the server
  ///
  /// In en, this message translates to:
  /// **'This conversation’s folder no longer exists on the server. Your text was kept. Restore the folder or start a new conversation in another project.'**
  String get composerNoticeFolderMissing;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Message cancelled.'**
  String get composerNoticeCancelled;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The message was delivered before it could be cancelled.'**
  String get composerNoticeDeliveredFirst;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Delivery changed.'**
  String get composerNoticeSwitched;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Delivery could not be changed; the message was already delivered.'**
  String get composerNoticeSwitchNotApplied;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The change could not be confirmed.'**
  String get composerNoticeChangeFailed;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The server version changed; this message cannot be changed here.'**
  String get composerNoticeVersionChanged;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Sending resumes when the live view is up to date.'**
  String get composerOffline;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'From another client'**
  String get composerOtherClient;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'Waiting messages'**
  String get composerInbox;

  /// V2 explicit execution stop control
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get liveStop;

  /// V2 explicit execution stop control
  ///
  /// In en, this message translates to:
  /// **'Stop requested…'**
  String get liveStopping;

  /// V2 explicit execution stop control
  ///
  /// In en, this message translates to:
  /// **'No active execution was interrupted.'**
  String get liveStopIdle;

  /// V2 explicit execution stop control
  ///
  /// In en, this message translates to:
  /// **'Stop not confirmed. Follow the live execution state.'**
  String get liveStopUnconfirmed;

  /// V2 explicit execution stop control
  ///
  /// In en, this message translates to:
  /// **'The stop request was refused.'**
  String get liveStopFailed;

  /// V2 explicit execution stop control
  ///
  /// In en, this message translates to:
  /// **'Press Escape again to stop.'**
  String get liveStopEscapeHint;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Allow once'**
  String get livePermissionAllowOnce;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Always for this project'**
  String get livePermissionAlwaysProject;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Persists for this project'**
  String get livePermissionProjectHint;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Reject with note'**
  String get livePermissionRejectNote;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Reject and stop'**
  String get livePermissionRejectStop;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Note (required to send this rejection)'**
  String get livePermissionNoteHint;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Rejecting also settles the other pending requests in this session.'**
  String get livePermissionBatchScope;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Sending reply…'**
  String get livePermissionSending;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Reply sent. Follow the live state.'**
  String get livePermissionSent;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Reply not confirmed. Follow the live state.'**
  String get livePermissionUnconfirmed;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'The reply was refused.'**
  String get livePermissionRefused;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Send rejection with note'**
  String get livePermissionRejectSend;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Permission mode unavailable'**
  String get livePermissionModeUnavailable;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Could not save the permission mode.'**
  String get livePermissionModeFailed;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'The session rules were not changed.'**
  String get liveUnrestrictedRefused;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'The rules change was not confirmed. Refresh to check.'**
  String get liveUnrestrictedUnconfirmed;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'The session rules changed elsewhere. CodeWalk did not overwrite them.'**
  String get liveUnrestrictedChangedElsewhere;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Takes effect with your next message after the current turn.'**
  String get livePermissionAccessNextMessage;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'The agent cannot run without asking here. CodeWalk answers its requests while this conversation is open.'**
  String get livePermissionAccessAnsweredHere;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Not sent: the agent could still act without asking you. If a turn is running, wait for it to end or stop it, then send again.'**
  String get composerNoticePermissionsUnsettled;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Sub-agent'**
  String get livePermissionChildBadge;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Rejecting also settles this sub-agent’s other pending requests.'**
  String get livePermissionChildBatchScope;

  /// V2 manual permission cards
  ///
  /// In en, this message translates to:
  /// **'Already answered elsewhere or no longer pending. Follow the live state.'**
  String get livePermissionAnsweredElsewhere;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get liveFormSubmit;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get liveFormDismiss;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Submitting form…'**
  String get liveFormSending;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Dismissing form…'**
  String get liveFormDismissing;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Form submitted. Follow the live state.'**
  String get liveFormSent;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Submission not confirmed. Follow the live state.'**
  String get liveFormUnconfirmed;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'The submission was refused.'**
  String get liveFormRefused;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'This field is required.'**
  String get liveFormRequiredField;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Please enter a valid number.'**
  String get liveFormInvalidNumber;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Please enter a valid integer.'**
  String get liveFormInvalidInteger;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Open external link'**
  String get liveFormOpenLink;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Toggle secret visibility'**
  String get liveFormSecretToggle;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Select an option'**
  String get liveFormSelectOption;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Custom answer'**
  String get liveFormCustomAnswer;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Choose at least {count}.'**
  String liveFormMinSelections(int count);

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Choose at most {count}.'**
  String liveFormMaxSelections(int count);

  /// CodeWalk UI string — chatMessageLargeMessageTruncated
  ///
  /// In en, this message translates to:
  /// **'Large message preview truncated for app stability.'**
  String get chatMessageLargeMessageTruncated;

  /// CodeWalk UI string — chatMessageToolStatusInProgress
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get chatMessageToolStatusInProgress;

  /// CodeWalk UI string — chatMessageTruncatedChars
  ///
  /// In en, this message translates to:
  /// **'[truncated {count} chars] {reason}'**
  String chatMessageTruncatedChars(int count, String reason);

  /// CodeWalk UI string — mathExpressionLabel
  ///
  /// In en, this message translates to:
  /// **'Math'**
  String get mathExpressionLabel;

  /// CodeWalk UI string — mermaidCopySourceTooltip
  ///
  /// In en, this message translates to:
  /// **'Copy source'**
  String get mermaidCopySourceTooltip;

  /// CodeWalk UI string — mermaidDiagramLabel
  ///
  /// In en, this message translates to:
  /// **'Mermaid Diagram'**
  String get mermaidDiagramLabel;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Sessions without a reported project'**
  String get sessionsUnknownProject;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Live shared'**
  String get sessionsOwnershipLiveShared;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Owned by this host'**
  String get sessionsOwnershipHostOwned;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Saved history'**
  String get sessionsOwnershipSavedHistory;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Running elsewhere'**
  String get sessionsOwnershipRunningElsewhere;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Ownership unknown'**
  String get sessionsOwnershipUnknown;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Actions'**
  String get sessionsActionsMenu;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Mark as viewed'**
  String get sessionsActionMarkViewed;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get sessionsActionRename;

  /// No description provided for @sessionMoveAction.
  ///
  /// In en, this message translates to:
  /// **'Move to…'**
  String get sessionMoveAction;

  /// No description provided for @sessionMoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Move this conversation?'**
  String get sessionMoveTitle;

  /// No description provided for @sessionMoveBody.
  ///
  /// In en, this message translates to:
  /// **'It continues in {folder}. No files are moved, and an open terminal stays in the old folder.'**
  String sessionMoveBody(String folder);

  /// No description provided for @sessionMoveConfirm.
  ///
  /// In en, this message translates to:
  /// **'Move'**
  String get sessionMoveConfirm;

  /// No description provided for @sessionMoveChoose.
  ///
  /// In en, this message translates to:
  /// **'Use this folder'**
  String get sessionMoveChoose;

  /// No description provided for @sessionMoveSame.
  ///
  /// In en, this message translates to:
  /// **'The conversation is already in this folder.'**
  String get sessionMoveSame;

  /// No description provided for @sessionMoveProgress.
  ///
  /// In en, this message translates to:
  /// **'Moving the conversation…'**
  String get sessionMoveProgress;

  /// No description provided for @sessionMoveDone.
  ///
  /// In en, this message translates to:
  /// **'Conversation moved to {folder}.'**
  String sessionMoveDone(String folder);

  /// No description provided for @sessionMoveBusy.
  ///
  /// In en, this message translates to:
  /// **'The conversation or one of its sub-agents is running. Wait for it to finish, then move it.'**
  String get sessionMoveBusy;

  /// No description provided for @sessionMoveQueued.
  ///
  /// In en, this message translates to:
  /// **'A message is still waiting on the server. Move the conversation after it is delivered.'**
  String get sessionMoveQueued;

  /// No description provided for @sessionMoveMoving.
  ///
  /// In en, this message translates to:
  /// **'This conversation is already being moved.'**
  String get sessionMoveMoving;

  /// No description provided for @sessionMoveUnsent.
  ///
  /// In en, this message translates to:
  /// **'A message from this device is not confirmed yet. Check it again before moving the conversation.'**
  String get sessionMoveUnsent;

  /// No description provided for @sessionMoveUnchecked.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t check whether the conversation can move. Nothing was changed.'**
  String get sessionMoveUnchecked;

  /// No description provided for @sessionMoveRefused.
  ///
  /// In en, this message translates to:
  /// **'The server can’t use this folder. The conversation was not moved.'**
  String get sessionMoveRefused;

  /// No description provided for @sessionMoveNotYet.
  ///
  /// In en, this message translates to:
  /// **'The server accepted the move but hasn’t applied it yet.'**
  String get sessionMoveNotYet;

  /// No description provided for @sessionMoveUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Couldn’t confirm the move. Check the conversation’s folder before you try again.'**
  String get sessionMoveUnconfirmed;

  /// No description provided for @worktreeMarkRemoved.
  ///
  /// In en, this message translates to:
  /// **'{name} (removed)'**
  String worktreeMarkRemoved(String name);

  /// No description provided for @worktreeMarkLabel.
  ///
  /// In en, this message translates to:
  /// **'Worktree: {name}'**
  String worktreeMarkLabel(String name);

  /// No description provided for @worktreeNew.
  ///
  /// In en, this message translates to:
  /// **'New worktree'**
  String get worktreeNew;

  /// No description provided for @worktreeCheckFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t check whether this folder can use worktrees.'**
  String get worktreeCheckFailed;

  /// No description provided for @worktreeStart.
  ///
  /// In en, this message translates to:
  /// **'Starts from {branch}'**
  String worktreeStart(String branch);

  /// No description provided for @worktreeStartCommit.
  ///
  /// In en, this message translates to:
  /// **'Starts from the current commit'**
  String get worktreeStartCommit;

  /// No description provided for @worktreePickBranch.
  ///
  /// In en, this message translates to:
  /// **'Start the worktree from'**
  String get worktreePickBranch;

  /// No description provided for @worktreeNoCommits.
  ///
  /// In en, this message translates to:
  /// **'This repository has no commits yet, so it can\'\'t have a worktree.'**
  String get worktreeNoCommits;

  /// No description provided for @worktreeBranchesFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t read the branches.'**
  String get worktreeBranchesFailed;

  /// No description provided for @worktreePreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing the worktree… This can take several minutes.'**
  String get worktreePreparing;

  /// No description provided for @worktreeReady.
  ///
  /// In en, this message translates to:
  /// **'Worktree ready: {name}'**
  String worktreeReady(String name);

  /// No description provided for @worktreeFound.
  ///
  /// In en, this message translates to:
  /// **'The worktree {name} exists, but its setup may be unfinished or have failed.'**
  String worktreeFound(String name);

  /// No description provided for @worktreeMissing.
  ///
  /// In en, this message translates to:
  /// **'The server doesn\'\'t list the worktree {name}.'**
  String worktreeMissing(String name);

  /// No description provided for @worktreeUnread.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t confirm whether the worktree {name} was made.'**
  String worktreeUnread(String name);

  /// No description provided for @worktreeUse.
  ///
  /// In en, this message translates to:
  /// **'Use it'**
  String get worktreeUse;

  /// No description provided for @worktreeCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get worktreeCheckAgain;

  /// No description provided for @worktreeDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get worktreeDiscard;

  /// No description provided for @worktreeGone.
  ///
  /// In en, this message translates to:
  /// **'The worktree made for this chat is no longer on the server. Send again to make another.'**
  String get worktreeGone;

  /// No description provided for @worktreeRefused.
  ///
  /// In en, this message translates to:
  /// **'The server couldn\'\'t make the worktree.'**
  String get worktreeRefused;

  /// No description provided for @worktreesTitle.
  ///
  /// In en, this message translates to:
  /// **'Worktrees'**
  String get worktreesTitle;

  /// No description provided for @worktreesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No worktrees'**
  String get worktreesEmpty;

  /// No description provided for @worktreesFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t read the worktrees.'**
  String get worktreesFailed;

  /// No description provided for @worktreeRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove worktree'**
  String get worktreeRemove;

  /// No description provided for @worktreeRemoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove {name}?'**
  String worktreeRemoveTitle(String name);

  /// No description provided for @worktreeRemoveBody.
  ///
  /// In en, this message translates to:
  /// **'Its folder is deleted from the server, ignored files included. Its conversations stay in the list.'**
  String get worktreeRemoveBody;

  /// No description provided for @worktreeRemoveDetached.
  ///
  /// In en, this message translates to:
  /// **'Commits that are on no branch will be lost.'**
  String get worktreeRemoveDetached;

  /// No description provided for @worktreeForceTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard uncommitted changes?'**
  String get worktreeForceTitle;

  /// No description provided for @worktreeForceBody.
  ///
  /// In en, this message translates to:
  /// **'This worktree has files that were changed or added and not committed. They will be lost.'**
  String get worktreeForceBody;

  /// No description provided for @worktreeForce.
  ///
  /// In en, this message translates to:
  /// **'Discard and remove'**
  String get worktreeForce;

  /// No description provided for @worktreeRemoveRunning.
  ///
  /// In en, this message translates to:
  /// **'A conversation is running there. Wait for it to end or stop it.'**
  String get worktreeRemoveRunning;

  /// No description provided for @worktreeRemoveUnchecked.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t check the worktree, so nothing was removed.'**
  String get worktreeRemoveUnchecked;

  /// No description provided for @worktreeRemoveRefused.
  ///
  /// In en, this message translates to:
  /// **'The server couldn\'\'t remove the worktree.'**
  String get worktreeRemoveRefused;

  /// No description provided for @worktreeRemoveUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t confirm the removal. Refresh the list.'**
  String get worktreeRemoveUnconfirmed;

  /// No description provided for @worktreeRemoved.
  ///
  /// In en, this message translates to:
  /// **'{name} removed'**
  String worktreeRemoved(String name);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Fork from here'**
  String get sessionsActionFork;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Hide in CodeWalk'**
  String get sessionsActionHide;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Show in CodeWalk'**
  String get sessionsActionUnhide;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get sessionsActionDelete;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Rename the session'**
  String get sessionsActionRenameTitle;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'New title'**
  String get sessionsActionRenameLabel;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get sessionsActionRenameSave;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Previous title'**
  String get sessionsActionRenamePrevious;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Restore the previous title: {title}'**
  String sessionsActionRenameRestore(Object title);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Suggest new title'**
  String get sessionsActionSuggestTitle;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Suggesting a title…'**
  String get sessionsActionSuggestingTitle;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'No new title this time. The current one stays.'**
  String get sessionsTitleUnchanged;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The server did not confirm. The title may have changed.'**
  String get sessionsTitleUncertain;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Delete the session'**
  String get sessionsActionDeleteTitle;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This deletes \"{title}\" for good. A running turn is stopped.'**
  String sessionsActionDeleteBody(Object title);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This deletes \"{title}\" for good. It is refused while the session is in use, here or elsewhere.'**
  String sessionsActionDeleteBodyInUse(Object title);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This also deletes {count} child sessions and everything below them.'**
  String sessionsActionDeleteChildren(Object count);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This also deletes at least {count} child sessions and everything below them.'**
  String sessionsActionDeleteChildrenAtLeast(Object count);

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Any child sessions and everything below them are deleted too.'**
  String get sessionsActionDeleteChildrenUnknown;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Counting the child sessions…'**
  String get sessionsActionDeleteCounting;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The endpoint\'\'s version is not verified.'**
  String get sessionsActionUnavailableVersion;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This platform cannot reach the endpoint.'**
  String get sessionsActionUnavailablePlatform;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The endpoint refused the credential.'**
  String get sessionsActionUnavailableAuth;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Syncing conversations; try again in a moment.'**
  String get sessionsActionUnavailableList;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Another command is running for this session.'**
  String get sessionsActionUnavailableBusy;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This session has nothing to mark as viewed.'**
  String get sessionsActionUnavailableMarker;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The endpoint is unavailable.'**
  String get sessionsActionUnavailableServer;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get sessionsActionUnread;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get sessionsActionPending;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The command did not go through.'**
  String get sessionsActionFailed;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get sessionsFilterActive;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Hidden'**
  String get sessionsFilterHidden;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get sessionsFilterAll;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The hidden list could not be read.'**
  String get sessionsActionUnavailableStore;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'New session'**
  String get sessionsCreateNew;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Create a session'**
  String get sessionsCreateTitle;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Project'**
  String get sessionsCreateProject;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Other directory…'**
  String get sessionsCreateOtherDirectory;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The absolute path of the directory'**
  String get sessionsCreateDirectoryHint;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get sessionsCreateConfirm;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The path must be absolute'**
  String get sessionsCreateDirectoryAbsolute;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'The path is too long'**
  String get sessionsCreateDirectoryTooLong;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Child session'**
  String get sessionsChildSession;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Child session · parent not shown here'**
  String get sessionsChildParentElsewhere;

  /// CodeWalk UI string — chatGoToLatest
  ///
  /// In en, this message translates to:
  /// **'Go to latest message'**
  String get chatGoToLatest;

  /// CodeWalk UI string — chatGoToFirst
  ///
  /// In en, this message translates to:
  /// **'Go to first message'**
  String get chatGoToFirst;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Loading older messages…'**
  String get liveOlderLoading;

  /// CodeWalk UI string — chatMessageDetails
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get chatMessageDetails;

  /// CodeWalk UI string — chatMessageShowLess
  ///
  /// In en, this message translates to:
  /// **'Show less'**
  String get chatMessageShowLess;

  /// CodeWalk UI string — chatMessageShowMore
  ///
  /// In en, this message translates to:
  /// **'Show more'**
  String get chatMessageShowMore;

  /// CodeWalk UI string — chatMessageToolCommand
  ///
  /// In en, this message translates to:
  /// **'Command'**
  String get chatMessageToolCommand;

  /// CodeWalk UI string — chatMessageToolInput
  ///
  /// In en, this message translates to:
  /// **'Input'**
  String get chatMessageToolInput;

  /// CodeWalk UI string — chatMessageToolOutputTruncated
  ///
  /// In en, this message translates to:
  /// **'Large tool output preview truncated for app stability.'**
  String get chatMessageToolOutputTruncated;

  /// CodeWalk UI string — statusFailed
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get statusFailed;

  /// CodeWalk UI string — toolRunning
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get toolRunning;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Output'**
  String get liveToolOutput;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get liveToolDone;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Interrupted'**
  String get liveToolInterrupted;

  /// Notice shown in tool details when a tool output was shortened locally.
  ///
  /// In en, this message translates to:
  /// **'The output was shortened.'**
  String get liveToolValueShortened;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Exit code'**
  String get liveShellExitCode;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Timed out'**
  String get liveShellTimedOut;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Killed'**
  String get liveShellKilled;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'The server kept more output than shown here.'**
  String get liveShellOutputPartial;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This link points to a server that is not saved on this device.'**
  String get sessionLinkUnknownServer;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'This session no longer exists on its server.'**
  String get sessionLinkNotFound;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Could not open this session. Retry.'**
  String get sessionLinkUnreadable;

  /// CodeWalk UI string — chatClose
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get chatClose;

  /// CodeWalk UI string — chatSessionTabsToggle
  ///
  /// In en, this message translates to:
  /// **'Session tabs'**
  String get chatSessionTabsToggle;

  /// Snackbar shown after closing a session tab
  ///
  /// In en, this message translates to:
  /// **'Tab \"{title}\" closed'**
  String sessionTabClosedMessage(String title);

  /// CodeWalk UI string — sessionTabSwitcherHint
  ///
  /// In en, this message translates to:
  /// **'Release Ctrl to switch, Esc to cancel'**
  String get sessionTabSwitcherHint;

  /// CodeWalk UI string — sessionTabSwitcherTitle
  ///
  /// In en, this message translates to:
  /// **'Switch tab'**
  String get sessionTabSwitcherTitle;

  /// Snackbar action that restores a closed session tab
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get sessionTabUndo;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Tabs of sessions that no longer exist were closed.'**
  String get sessionTabsRemoved;

  /// V2 bounded read-only session catalog
  ///
  /// In en, this message translates to:
  /// **'Too many open tabs. Close one to open another.'**
  String get sessionTabsFull;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Retrying'**
  String get liveRetrying;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'Retrying in {time}'**
  String liveRetryingIn(Object time);

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Model and agent'**
  String get liveSelection;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get liveSelectionModel;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Agent'**
  String get liveSelectionAgent;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get liveSelectionDefault;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Not offered here'**
  String get liveSelectionNotOffered;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Reading models and agents…'**
  String get liveSelectionLoading;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'This session has no location to list models and agents for.'**
  String get liveSelectionLocationUnknown;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'This server does not list models and agents.'**
  String get liveSelectionRouteAbsent;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Authentication is required to list models and agents.'**
  String get liveSelectionAuthRequired;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'The list could not be read right now.'**
  String get liveSelectionServiceUnavailable;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'The list from the server could not be understood.'**
  String get liveSelectionUnreadable;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Nothing to choose at this location.'**
  String get liveSelectionEmpty;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Switching…'**
  String get liveSelectionPending;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'The server refused the change.'**
  String get liveSelectionRefused;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'The change was not applied.'**
  String get liveSelectionNotApplied;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Changed by another client.'**
  String get liveSelectionChangedElsewhere;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Change not confirmed. Sending waits for it.'**
  String get liveSelectionUnconfirmed;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get liveSelectionCheckAgain;

  /// V2 live session model and agent selection (#485)
  ///
  /// In en, this message translates to:
  /// **'Waiting for the server to confirm the switch.'**
  String get liveSelectionAwaitingReport;

  /// V2 live session model and agent selection (#485)
  ///
  /// In en, this message translates to:
  /// **'Waiting for you: {count}'**
  String liveSelectionPermissionsWaiting(int count);

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Provider access denied'**
  String get liveErrorAuth;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The provider refused the credentials or plan for this model.'**
  String get liveErrorAuthDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Too many requests'**
  String get liveErrorRateLimit;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The provider is limiting requests. Wait a moment before sending again.'**
  String get liveErrorRateLimitDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Usage limit reached'**
  String get liveErrorQuota;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The provider account has reached its usage limit.'**
  String get liveErrorQuotaDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Conversation too long'**
  String get liveErrorContext;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The conversation could not be compacted to fit the model.'**
  String get liveErrorContextDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Provider error'**
  String get liveErrorProvider;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The provider could not complete the request.'**
  String get liveErrorProviderDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Provider unreachable'**
  String get liveErrorNetwork;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The server could not reach the provider in time.'**
  String get liveErrorNetworkDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Blocked by content policy'**
  String get liveErrorContentFilter;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The provider blocked this request.'**
  String get liveErrorContentFilterDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Server version not supported'**
  String get liveErrorVersion;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'CodeWalk does not support this server version.'**
  String get liveErrorVersionDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Unexpected error'**
  String get liveErrorUnknown;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The turn ended with an error.'**
  String get liveErrorUnknownDetail;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'No details were reported.'**
  String get liveErrorNoDetails;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'The message was shortened.'**
  String get liveErrorShortened;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Available again: {time}'**
  String liveErrorAvailableAgain(String time);

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Choose another model'**
  String get liveErrorChooseModel;

  /// V2 typed error cards
  ///
  /// In en, this message translates to:
  /// **'Open servers'**
  String get liveErrorOpenServers;

  /// CodeWalk UI string — settingsAboutCheckForUpdates
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get settingsAboutCheckForUpdates;

  /// CodeWalk UI string — settingsAboutUpdateAvailable
  ///
  /// In en, this message translates to:
  /// **'Update available: v{version}'**
  String settingsAboutUpdateAvailable(String version);

  /// CodeWalk UI string — settingsGroupVersionUpdates
  ///
  /// In en, this message translates to:
  /// **'Version and updates'**
  String get settingsGroupVersionUpdates;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Check for new CodeWalk versions'**
  String get updatesDescription;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Update channel'**
  String get updatesChannel;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Stable'**
  String get updatesChannelStable;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Beta'**
  String get updatesChannelBeta;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Beta versions are previews and may have problems.'**
  String get updatesBetaHint;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Installed version'**
  String get updatesInstalledVersion;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'CodeWalk is up to date.'**
  String get updatesUpToDate;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Unable to check for updates. Check your connection and try again.'**
  String get updatesCheckFailed;

  /// V2 update check: GitHub answered, but the answer could not be read
  ///
  /// In en, this message translates to:
  /// **'GitHub sent an update answer CodeWalk could not read. Try again later.'**
  String get updatesCheckUnreadable;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get updatesDownload;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Run this command to install this exact version:'**
  String get updatesLinuxInstallHint;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Copy command'**
  String get updatesCopyCommand;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Command copied'**
  String get updatesCommandCopied;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Updates on this platform are not available yet.'**
  String get updatesUnsupported;

  /// CodeWalk UI string — chatNewChat
  ///
  /// In en, this message translates to:
  /// **'New Chat'**
  String get chatNewChat;

  /// CodeWalk UI string — chatNoServerYet
  ///
  /// In en, this message translates to:
  /// **'No server configured yet'**
  String get chatNoServerYet;

  /// CodeWalk UI string — chatSetUpServer
  ///
  /// In en, this message translates to:
  /// **'Set up server'**
  String get chatSetUpServer;

  /// CodeWalk UI string — chatSelectOrCreate
  ///
  /// In en, this message translates to:
  /// **'Select or create a conversation to start chatting'**
  String get chatSelectOrCreate;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Session creation is unconfirmed. Your text was kept; a session may already exist.'**
  String get workspaceDraftUncertain;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Discard attempt and keep text'**
  String get workspaceDraftReset;

  /// CodeWalk UI string — chatAppBarMoreActions
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get chatAppBarMoreActions;

  /// CodeWalk UI string — chatAppBarPinAction
  ///
  /// In en, this message translates to:
  /// **'Pin to app bar'**
  String get chatAppBarPinAction;

  /// CodeWalk UI string — chatAppBarUnpinAction
  ///
  /// In en, this message translates to:
  /// **'Unpin from app bar'**
  String get chatAppBarUnpinAction;

  /// CodeWalk UI string — chatBadgeConversationError
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" has an error.'**
  String chatBadgeConversationError(String title);

  /// CodeWalk UI string — chatBadgeConversationNeedsInput
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" needs your input.'**
  String chatBadgeConversationNeedsInput(String title);

  /// CodeWalk UI string — chatBadgeConversationNewReply
  ///
  /// In en, this message translates to:
  /// **'\"{title}\" has a new reply.'**
  String chatBadgeConversationNewReply(String title);

  /// CodeWalk UI string — chatBadgeServerNeedsAttention
  ///
  /// In en, this message translates to:
  /// **'Server connection needs attention.'**
  String get chatBadgeServerNeedsAttention;

  /// CodeWalk UI string — chatBadgeSyncing
  ///
  /// In en, this message translates to:
  /// **'Syncing conversations...'**
  String get chatBadgeSyncing;

  /// CodeWalk UI string — serversSearchActiveHint
  ///
  /// In en, this message translates to:
  /// **'Search active server'**
  String get serversSearchActiveHint;

  /// CodeWalk UI string — serversSetActive
  ///
  /// In en, this message translates to:
  /// **'Set Active'**
  String get serversSetActive;

  /// CodeWalk UI string — statusDelayed
  ///
  /// In en, this message translates to:
  /// **'Delayed'**
  String get statusDelayed;

  /// CodeWalk UI string — statusChecking
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get statusChecking;

  /// CodeWalk UI string — statusOffline
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get statusOffline;

  /// CodeWalk UI string — statusOnline
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get statusOnline;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'This server has no saved credential. Pair again or enter its password.'**
  String get healthCredentialMissing;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'The saved credential could not be read. Open Servers to recover access.'**
  String get healthCredentialUnreadable;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'The saved pairing credential has expired. Pair again or renew it in Servers.'**
  String get healthCredentialExpired;

  /// CodeWalk UI string — serversActive
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get serversActive;

  /// CodeWalk UI string — serversClearDefault
  ///
  /// In en, this message translates to:
  /// **'Clear Default'**
  String get serversClearDefault;

  /// CodeWalk UI string — serversDefault
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get serversDefault;

  /// CodeWalk UI string — serversEdit
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get serversEdit;

  /// CodeWalk UI string — serversSetDefault
  ///
  /// In en, this message translates to:
  /// **'Set Default'**
  String get serversSetDefault;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'This message belongs to an earlier server connection. You can inspect or discard its local copy.'**
  String get composerSourceChanged;

  /// V2 live session composer
  ///
  /// In en, this message translates to:
  /// **'The original server connection could not be verified. You can inspect or discard this local message.'**
  String get composerSourceUnknown;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Enter a valid server name (1–160 characters).'**
  String get hostsEditInvalidLabel;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'The profile changed or the save could not be confirmed. Reload to compare the saved profile before saving again.'**
  String get hostsEditChanged;

  /// V2 endpoint profile and compatibility UI
  ///
  /// In en, this message translates to:
  /// **'Saved profile'**
  String get hostsEditSavedProfile;

  /// V2 live read-only session view
  ///
  /// In en, this message translates to:
  /// **'The server connection changed. Reopen this conversation to use the current server settings.'**
  String get liveSourceChanged;

  /// CodeWalk UI string — chatCloseProject
  ///
  /// In en, this message translates to:
  /// **'Close {project}'**
  String chatCloseProject(String project);

  /// CodeWalk UI string — chatFilterSessions
  ///
  /// In en, this message translates to:
  /// **'Filter sessions'**
  String get chatFilterSessions;

  /// CodeWalk UI string — chatNoConversationsInProject
  ///
  /// In en, this message translates to:
  /// **'No conversations in this project.'**
  String get chatNoConversationsInProject;

  /// CodeWalk UI string — chatOpenProjectToLoad
  ///
  /// In en, this message translates to:
  /// **'Open project to load conversations.'**
  String get chatOpenProjectToLoad;

  /// Project drawer: lists every conversation of the shown project (#534)
  ///
  /// In en, this message translates to:
  /// **'Show more'**
  String get chatProjectShowMoreSessions;

  /// Project drawer: back to the shown project's first five conversations (#534)
  ///
  /// In en, this message translates to:
  /// **'Show less'**
  String get chatProjectShowFewerSessions;

  /// Sidebar: title of the Recent section above the projects (#610)
  ///
  /// In en, this message translates to:
  /// **'Recent sessions'**
  String get chatRecentSessions;

  /// CodeWalk UI string — chatSearchConversations
  ///
  /// In en, this message translates to:
  /// **'Search conversations'**
  String get chatSearchConversations;

  /// Section of the session list search: matches on the rest of the server
  ///
  /// In en, this message translates to:
  /// **'Elsewhere on this server'**
  String get sessionsSearchElsewhere;

  /// Spoken label while the session list search asks the server
  ///
  /// In en, this message translates to:
  /// **'Searching the rest of this server'**
  String get sessionsSearchElsewhereLoading;

  /// Session list search: the server search failed; followed by Retry
  ///
  /// In en, this message translates to:
  /// **'The rest of this server could not be searched'**
  String get sessionsSearchElsewhereFailed;

  /// CodeWalk UI string — chatSortOldest
  ///
  /// In en, this message translates to:
  /// **'Oldest'**
  String get chatSortOldest;

  /// CodeWalk UI string — chatSortRecent
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get chatSortRecent;

  /// CodeWalk UI string — chatSortSessions
  ///
  /// In en, this message translates to:
  /// **'Sort sessions'**
  String get chatSortSessions;

  /// CodeWalk UI string — chatSortTitle
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get chatSortTitle;

  /// CodeWalk UI string — projectProviderErrorAtLeastOneContext
  ///
  /// In en, this message translates to:
  /// **'At least one context must remain open'**
  String get projectProviderErrorAtLeastOneContext;

  /// CodeWalk UI string — sessionPin
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get sessionPin;

  /// CodeWalk UI string — sessionUnpin
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get sessionUnpin;

  /// CodeWalk UI string — workspaceOpenProjects
  ///
  /// In en, this message translates to:
  /// **'Open projects'**
  String get workspaceOpenProjects;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'The open projects or pins reached their limit. Close a project or unpin a session first.'**
  String get projectsCapacity;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Projects could not be read or saved. Try again.'**
  String get projectsUnavailable;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Filter: {filter}. Sort: {sort}.'**
  String sessionsListState(Object filter, Object sort);

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get sessionsPinnedMark;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Unsent draft'**
  String get sessionsDraftMark;

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Conversations: {count}'**
  String projectsSessionCount(Object count);

  /// V2 chat-first workspace
  ///
  /// In en, this message translates to:
  /// **'Conversations: {count} or more'**
  String projectsSessionCountAtLeast(Object count);

  /// CodeWalk UI string — chatChooseDirectory
  ///
  /// In en, this message translates to:
  /// **'Choose Directory'**
  String get chatChooseDirectory;

  /// CodeWalk UI string — chatChooseFolderOpen
  ///
  /// In en, this message translates to:
  /// **'Choose a folder to open as project context.'**
  String get chatChooseFolderOpen;

  /// CodeWalk UI string — chatFailedToLoadDirectories
  ///
  /// In en, this message translates to:
  /// **'Failed to load directories'**
  String get chatFailedToLoadDirectories;

  /// CodeWalk UI string — workspaceBrowseDirs
  ///
  /// In en, this message translates to:
  /// **'Browse directories'**
  String get workspaceBrowseDirs;

  /// CodeWalk UI string — workspaceCurrentDirectory
  ///
  /// In en, this message translates to:
  /// **'Current directory: {path}'**
  String workspaceCurrentDirectory(String path);

  /// CodeWalk UI string — workspaceFailedToOpenProjectContext
  ///
  /// In en, this message translates to:
  /// **'Failed to open project context: {directory}'**
  String workspaceFailedToOpenProjectContext(String directory);

  /// CodeWalk UI string — workspaceFilterDirs
  ///
  /// In en, this message translates to:
  /// **'Filter directories'**
  String get workspaceFilterDirs;

  /// CodeWalk UI string — workspaceOpenFolder
  ///
  /// In en, this message translates to:
  /// **'Open folder'**
  String get workspaceOpenFolder;

  /// CodeWalk UI string — workspaceProjectHint
  ///
  /// In en, this message translates to:
  /// **'/repo/my-project'**
  String get workspaceProjectHint;

  /// CodeWalk UI string — workspaceRemoveFromHistory
  ///
  /// In en, this message translates to:
  /// **'Remove {name} from history'**
  String workspaceRemoveFromHistory(String name);

  /// Action that opens the icon picker for a session tab
  ///
  /// In en, this message translates to:
  /// **'Change icon'**
  String get sessionTabChangeIconAction;

  /// Title for the session tab icon picker
  ///
  /// In en, this message translates to:
  /// **'Choose tab icon'**
  String get sessionTabIconPickerTitle;

  /// Label for the Bug tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Bug'**
  String get sessionTabIconPresetBug;

  /// Label for the Cloud tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get sessionTabIconPresetCloud;

  /// Label for the Code tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get sessionTabIconPresetCode;

  /// Label for the Data tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get sessionTabIconPresetData;

  /// Label for the Design tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Design'**
  String get sessionTabIconPresetDesign;

  /// Label for the Idea tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Idea'**
  String get sessionTabIconPresetIdea;

  /// Label for the Launch tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Launch'**
  String get sessionTabIconPresetLaunch;

  /// Label for the Research tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Research'**
  String get sessionTabIconPresetResearch;

  /// Label for the Security tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get sessionTabIconPresetSecurity;

  /// Label for the Tasks tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get sessionTabIconPresetTasks;

  /// Label for the Terminal tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Terminal'**
  String get sessionTabIconPresetTerminal;

  /// Label for the Tools tab icon preset
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get sessionTabIconPresetTools;

  /// Snackbar shown when a tab icon cannot be saved
  ///
  /// In en, this message translates to:
  /// **'Tab icon could not be saved.'**
  String get sessionTabIconSaveFailed;

  /// Option that removes a session tab icon override
  ///
  /// In en, this message translates to:
  /// **'Use project icon'**
  String get sessionTabIconUseProjectIcon;

  /// Snackbar shown when undo cannot restore a closed session tab
  ///
  /// In en, this message translates to:
  /// **'Tab could not be restored.'**
  String get sessionTabRestoreFailed;

  /// CodeWalk UI string — chatEffortLockedSubConversation
  ///
  /// In en, this message translates to:
  /// **'Effort locked in sub-conversation'**
  String get chatEffortLockedSubConversation;

  /// CodeWalk UI string — chatModelLockedSubConversation
  ///
  /// In en, this message translates to:
  /// **'Model locked in sub-conversation'**
  String get chatModelLockedSubConversation;

  /// CodeWalk UI string — chatNoSubConversationFound
  ///
  /// In en, this message translates to:
  /// **'No sub-conversation found for this task.'**
  String get chatNoSubConversationFound;

  /// CodeWalk UI string — chatReturnToParentConversation
  ///
  /// In en, this message translates to:
  /// **'Return to parent conversation'**
  String get chatReturnToParentConversation;

  /// CodeWalk UI string — chatConversationsPane
  ///
  /// In en, this message translates to:
  /// **'Conversations'**
  String get chatConversationsPane;

  /// CodeWalk UI string — chatHideConversationsSidebar
  ///
  /// In en, this message translates to:
  /// **'Hide Conversations sidebar'**
  String get chatHideConversationsSidebar;

  /// CodeWalk UI string — chatOpenSidebar
  ///
  /// In en, this message translates to:
  /// **'Open sidebar'**
  String get chatOpenSidebar;

  /// CodeWalk UI string — chatProjectContext
  ///
  /// In en, this message translates to:
  /// **'Project Context'**
  String get chatProjectContext;

  /// CodeWalk UI string — settingsAppearanceChatFontScale
  ///
  /// In en, this message translates to:
  /// **'Conversation text size'**
  String get settingsAppearanceChatFontScale;

  /// CodeWalk UI string — settingsAppearanceChatFontScaleDescription
  ///
  /// In en, this message translates to:
  /// **'Scale the chat message and composer text on top of the system text size.'**
  String get settingsAppearanceChatFontScaleDescription;

  /// CodeWalk UI string — settingsAppearanceFontSize
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get settingsAppearanceFontSize;

  /// CodeWalk UI string — settingsAppearanceFonts
  ///
  /// In en, this message translates to:
  /// **'Fonts'**
  String get settingsAppearanceFonts;

  /// CodeWalk UI string — settingsAppearanceFontsDescription
  ///
  /// In en, this message translates to:
  /// **'For the text and the code of conversations; the rest of the app keeps its own.'**
  String get settingsAppearanceFontsDescription;

  /// CodeWalk UI string — settingsAppearanceTextFont
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get settingsAppearanceTextFont;

  /// CodeWalk UI string — settingsAppearanceCodeFont
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get settingsAppearanceCodeFont;

  /// CodeWalk UI string — settingsAppearancePaletteClassic
  ///
  /// In en, this message translates to:
  /// **'Classic'**
  String get settingsAppearancePaletteClassic;

  /// CodeWalk UI string — settingsAppearancePaletteJade
  ///
  /// In en, this message translates to:
  /// **'Jade'**
  String get settingsAppearancePaletteJade;

  /// CodeWalk UI string — settingsAppearancePaletteOcean
  ///
  /// In en, this message translates to:
  /// **'Ocean'**
  String get settingsAppearancePaletteOcean;

  /// CodeWalk UI string — settingsAppearancePaletteCoral
  ///
  /// In en, this message translates to:
  /// **'Coral'**
  String get settingsAppearancePaletteCoral;

  /// CodeWalk UI string — settingsAppearancePaletteAmber
  ///
  /// In en, this message translates to:
  /// **'Amber'**
  String get settingsAppearancePaletteAmber;

  /// CodeWalk UI string — settingsAppearancePaletteAurora
  ///
  /// In en, this message translates to:
  /// **'Aurora'**
  String get settingsAppearancePaletteAurora;

  /// CodeWalk UI string — settingsAppearancePaletteGraphite
  ///
  /// In en, this message translates to:
  /// **'Graphite'**
  String get settingsAppearancePaletteGraphite;

  /// CodeWalk UI string — settingsAppearancePaletteInspired
  ///
  /// In en, this message translates to:
  /// **'The Claude and Codex palettes are inspired by the colors of those apps.'**
  String get settingsAppearancePaletteInspired;

  /// CodeWalk UI string — settingsAppearanceSystemFont
  ///
  /// In en, this message translates to:
  /// **'System font'**
  String get settingsAppearanceSystemFont;

  /// CodeWalk UI string — settingsAppearanceMathRendering
  ///
  /// In en, this message translates to:
  /// **'Math rendering'**
  String get settingsAppearanceMathRendering;

  /// CodeWalk UI string — settingsAppearanceMathRenderingDescription
  ///
  /// In en, this message translates to:
  /// **'Render LaTeX math expressions (\$…\$ and \$\$…\$\$) as typeset equations in chat messages.'**
  String get settingsAppearanceMathRenderingDescription;

  /// CodeWalk UI string — settingsAppearanceSystemFontScale
  ///
  /// In en, this message translates to:
  /// **'System text size'**
  String get settingsAppearanceSystemFontScale;

  /// CodeWalk UI string — settingsAppearanceSystemFontScaleDescription
  ///
  /// In en, this message translates to:
  /// **'Scale all text in the app shell, including menus, dialogs, and sidebars.'**
  String get settingsAppearanceSystemFontScaleDescription;

  /// CodeWalk UI string — aboutGitHub
  ///
  /// In en, this message translates to:
  /// **'GitHub'**
  String get aboutGitHub;

  /// CodeWalk UI string — aboutTelegram
  ///
  /// In en, this message translates to:
  /// **'Telegram'**
  String get aboutTelegram;

  /// CodeWalk UI string — chatMessageUnableToOpenLink
  ///
  /// In en, this message translates to:
  /// **'Unable to open link'**
  String get chatMessageUnableToOpenLink;

  /// CodeWalk UI string — searchableDropdownEmptyText
  ///
  /// In en, this message translates to:
  /// **'No matches found'**
  String get searchableDropdownEmptyText;

  /// CodeWalk UI string — searchableDropdownSearchHint
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get searchableDropdownSearchHint;

  /// CodeWalk UI string — settingsAboutDescription
  ///
  /// In en, this message translates to:
  /// **'Version, updates, help, and app data'**
  String get settingsAboutDescription;

  /// CodeWalk UI string — settingsAboutOurGroup
  ///
  /// In en, this message translates to:
  /// **'Our group'**
  String get settingsAboutOurGroup;

  /// CodeWalk UI string — settingsAboutTitle
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get settingsAboutTitle;

  /// CodeWalk UI string — chatMessageMetadataAvailable
  ///
  /// In en, this message translates to:
  /// **'No metadata available'**
  String get chatMessageMetadataAvailable;

  /// CodeWalk UI string — chatMessageModelMessageModelId
  ///
  /// In en, this message translates to:
  /// **'Model: {modelId}'**
  String chatMessageModelMessageModelId(String modelId);

  /// CodeWalk UI string — chatMessageProviderMessageProviderId
  ///
  /// In en, this message translates to:
  /// **'Provider: {providerId}'**
  String chatMessageProviderMessageProviderId(String providerId);

  /// CodeWalk UI string — chatMessageStepFinished
  ///
  /// In en, this message translates to:
  /// **'Step finished #{step}: {reason} • tokens {tokens} • \${cost}'**
  String chatMessageStepFinished(
    String cost,
    String reason,
    int step,
    int tokens,
  );

  /// CodeWalk UI string — chatMessageStepStarted
  ///
  /// In en, this message translates to:
  /// **'Step started #{step}'**
  String chatMessageStepStarted(int step);

  /// CodeWalk UI string — msgInfoCost
  ///
  /// In en, this message translates to:
  /// **'Cost: \${cost}'**
  String msgInfoCost(String cost);

  /// CodeWalk UI string — msgInfoMessageInfo
  ///
  /// In en, this message translates to:
  /// **'Message Info'**
  String get msgInfoMessageInfo;

  /// CodeWalk UI string — msgInfoTokens
  ///
  /// In en, this message translates to:
  /// **'Tokens: {total}'**
  String msgInfoTokens(int total);

  /// CodeWalk UI string — chatHelloAssistant
  ///
  /// In en, this message translates to:
  /// **'Hello! I am your AI assistant'**
  String get chatHelloAssistant;

  /// CodeWalk UI string — chatMessageHide
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get chatMessageHide;

  /// CodeWalk UI string — chatMessageShow
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get chatMessageShow;

  /// CodeWalk UI string — chatMessageShowLessCompact
  ///
  /// In en, this message translates to:
  /// **'Less'**
  String get chatMessageShowLessCompact;

  /// CodeWalk UI string — chatMessageShowMoreCompact
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get chatMessageShowMoreCompact;

  /// CodeWalk UI string — chatMessageThinking
  ///
  /// In en, this message translates to:
  /// **'Thinking'**
  String get chatMessageThinking;

  /// CodeWalk UI string — chatMessageToolAttentionCount
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 needs attention} other{{count} need attention}}'**
  String chatMessageToolAttentionCount(int count);

  /// CodeWalk UI string — chatMessageToolCallsTitle
  ///
  /// In en, this message translates to:
  /// **'Tool calls'**
  String get chatMessageToolCallsTitle;

  /// CodeWalk UI string — chatMessageToolChainCallsCompact
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 call} other{{count} calls}}'**
  String chatMessageToolChainCallsCompact(int count);

  /// CodeWalk UI string — chatMessageToolChainMore
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{+1 more} other{+{count} more}}'**
  String chatMessageToolChainMore(int count);

  /// CodeWalk UI string — chatMessageToolDoneCount
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 done} other{{count} done}}'**
  String chatMessageToolDoneCount(int count);

  /// CodeWalk UI string — chatMessageToolQueuedCount
  ///
  /// In en, this message translates to:
  /// **'{count} queued'**
  String chatMessageToolQueuedCount(int count);

  /// CodeWalk UI string — chatMessageToolRunningCount
  ///
  /// In en, this message translates to:
  /// **'{count} running'**
  String chatMessageToolRunningCount(int count);

  /// CodeWalk UI string — chatWelcomeSubmessage
  ///
  /// In en, this message translates to:
  /// **'How can I help you today?'**
  String get chatWelcomeSubmessage;

  /// CodeWalk UI string — chatWorkExpand
  ///
  /// In en, this message translates to:
  /// **'Expand'**
  String get chatWorkExpand;

  /// CodeWalk UI string — chatWorkHide
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get chatWorkHide;

  /// CodeWalk UI string — chatWorkMessageOne
  ///
  /// In en, this message translates to:
  /// **'1 work message'**
  String get chatWorkMessageOne;

  /// CodeWalk UI string — chatWorkMessagesMultiple
  ///
  /// In en, this message translates to:
  /// **'{count} work messages'**
  String chatWorkMessagesMultiple(int count);

  /// CodeWalk UI string — settingsAppearanceThinkingBubbles
  ///
  /// In en, this message translates to:
  /// **'Thinking bubbles'**
  String get settingsAppearanceThinkingBubbles;

  /// CodeWalk UI string — settingsAppearanceThinkingBubblesDescription
  ///
  /// In en, this message translates to:
  /// **'Show or hide reasoning blocks in assistant messages.'**
  String get settingsAppearanceThinkingBubblesDescription;

  /// CodeWalk UI string — settingsAppearanceToolCallBubbles
  ///
  /// In en, this message translates to:
  /// **'Tool call bubbles'**
  String get settingsAppearanceToolCallBubbles;

  /// Display menu: show each tool step while a stretch runs, instead of its summary (#537)
  ///
  /// In en, this message translates to:
  /// **'Expanded tools'**
  String get settingsAppearanceExpandedTools;

  /// CodeWalk UI string — settingsAppearanceToolCallBubblesDescription
  ///
  /// In en, this message translates to:
  /// **'Show or hide tool execution cards in assistant messages.'**
  String get settingsAppearanceToolCallBubblesDescription;

  /// CodeWalk UI string — settingsBehaviorChatRenderMode
  ///
  /// In en, this message translates to:
  /// **'Chat render mode'**
  String get settingsBehaviorChatRenderMode;

  /// CodeWalk UI string — settingsBehaviorChatRenderModeBlock
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get settingsBehaviorChatRenderModeBlock;

  /// CodeWalk UI string — settingsBehaviorChatRenderModeBlockDescription
  ///
  /// In en, this message translates to:
  /// **'Hide live assistant text, reasoning, and tool cards until the current turn can be shown as one block.'**
  String get settingsBehaviorChatRenderModeBlockDescription;

  /// CodeWalk UI string — settingsBehaviorChatRenderModeDescription
  ///
  /// In en, this message translates to:
  /// **'Choose whether assistant responses appear as they stream or reveal after the current turn settles.'**
  String get settingsBehaviorChatRenderModeDescription;

  /// CodeWalk UI string — settingsBehaviorChatRenderModeLive
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get settingsBehaviorChatRenderModeLive;

  /// CodeWalk UI string — settingsBehaviorChatRenderModeLiveDescription
  ///
  /// In en, this message translates to:
  /// **'Show assistant text, reasoning, and tool activity as OpenCode streams events.'**
  String get settingsBehaviorChatRenderModeLiveDescription;

  /// CodeWalk UI string — settingsBehaviorTitle
  ///
  /// In en, this message translates to:
  /// **'Behavior'**
  String get settingsBehaviorTitle;

  /// CodeWalk UI string — chatBlockResponsePendingDescription
  ///
  /// In en, this message translates to:
  /// **'The answer will appear as a single block when this turn finishes.'**
  String get chatBlockResponsePendingDescription;

  /// CodeWalk UI string — chatBlockResponsePendingTitle
  ///
  /// In en, this message translates to:
  /// **'Generating response'**
  String get chatBlockResponsePendingTitle;

  /// CodeWalk UI string — settingsBehaviorComposerSpellCheck
  ///
  /// In en, this message translates to:
  /// **'Composer spell check'**
  String get settingsBehaviorComposerSpellCheck;

  /// CodeWalk UI string — settingsBehaviorComposerSpellCheckDescription
  ///
  /// In en, this message translates to:
  /// **'Use native platform spell check, suggestions, and autocorrect in the chat composer.'**
  String get settingsBehaviorComposerSpellCheckDescription;

  /// Settings > Behavior language selector title
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsBehaviorLanguage;

  /// Explains that system default follows the device and a chosen language persists
  ///
  /// In en, this message translates to:
  /// **'System default follows your device. A chosen language applies at once and stays after a restart.'**
  String get settingsBehaviorLanguageDescription;

  /// Language selector option that follows the device locale
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get settingsLanguageSystemDefault;

  /// CodeWalk UI string — chatReasoning
  ///
  /// In en, this message translates to:
  /// **'Reasoning...'**
  String get chatReasoning;

  /// CodeWalk UI string — chatRetryingModelRequest
  ///
  /// In en, this message translates to:
  /// **'Retrying model request...'**
  String get chatRetryingModelRequest;

  /// CodeWalk UI string — chatStatusThinking
  ///
  /// In en, this message translates to:
  /// **'Thinking...'**
  String get chatStatusThinking;

  /// CodeWalk UI string — settingsAppearanceComposerTips
  ///
  /// In en, this message translates to:
  /// **'Composer tips'**
  String get settingsAppearanceComposerTips;

  /// CodeWalk UI string — settingsAppearanceComposerTipsDescription
  ///
  /// In en, this message translates to:
  /// **'Show or hide rotating tips while the assistant is reasoning.'**
  String get settingsAppearanceComposerTipsDescription;

  /// No description provided for @settingsAppearanceQuotaBars.
  ///
  /// In en, this message translates to:
  /// **'Quota bars'**
  String get settingsAppearanceQuotaBars;

  /// No description provided for @settingsAppearanceQuotaBarsDescription.
  ///
  /// In en, this message translates to:
  /// **'How provider quota bars look and what they count.'**
  String get settingsAppearanceQuotaBarsDescription;

  /// No description provided for @settingsAppearanceQuotaBarStyle.
  ///
  /// In en, this message translates to:
  /// **'Style'**
  String get settingsAppearanceQuotaBarStyle;

  /// No description provided for @settingsAppearanceQuotaBarBlocks.
  ///
  /// In en, this message translates to:
  /// **'Blocks'**
  String get settingsAppearanceQuotaBarBlocks;

  /// No description provided for @settingsAppearanceQuotaBarContinuous.
  ///
  /// In en, this message translates to:
  /// **'Continuous'**
  String get settingsAppearanceQuotaBarContinuous;

  /// No description provided for @settingsAppearanceQuotaShow.
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get settingsAppearanceQuotaShow;

  /// No description provided for @settingsAppearanceQuotaUsed.
  ///
  /// In en, this message translates to:
  /// **'Used'**
  String get settingsAppearanceQuotaUsed;

  /// No description provided for @settingsAppearanceQuotaRemaining.
  ///
  /// In en, this message translates to:
  /// **'Remaining'**
  String get settingsAppearanceQuotaRemaining;

  /// No description provided for @settingsAppearanceQuotaRing.
  ///
  /// In en, this message translates to:
  /// **'Quota ring'**
  String get settingsAppearanceQuotaRing;

  /// No description provided for @settingsAppearanceQuotaRingDescription.
  ///
  /// In en, this message translates to:
  /// **'What the quota rings on the toolbar show. With all the quotas, 5 hours is blue, weekly is yellow and monthly is red; one alone is blue.'**
  String get settingsAppearanceQuotaRingDescription;

  /// No description provided for @settingsAppearanceQuotaRingEvery.
  ///
  /// In en, this message translates to:
  /// **'All quotas'**
  String get settingsAppearanceQuotaRingEvery;

  /// No description provided for @settingsAppearanceQuotaRingMostUsed.
  ///
  /// In en, this message translates to:
  /// **'Most used only'**
  String get settingsAppearanceQuotaRingMostUsed;

  /// Appearance toggle that shows the session tab strip
  ///
  /// In en, this message translates to:
  /// **'Session tabs'**
  String get settingsAppearanceSessionTabs;

  /// Display menu toggle that shows the Recent section (#610)
  ///
  /// In en, this message translates to:
  /// **'Recent sessions'**
  String get settingsAppearanceRecentSessions;

  /// Explains the session tab strip toggle
  ///
  /// In en, this message translates to:
  /// **'Show the tab strip above the chat. Each tab has its own menu.'**
  String get settingsAppearanceSessionTabsDescription;

  /// Chat overflow entry that opens the display choices
  ///
  /// In en, this message translates to:
  /// **'Display'**
  String get chatDisplayMenu;

  /// First-use hint about tab gestures
  ///
  /// In en, this message translates to:
  /// **'Each tab has its own menu: pin it, change its icon or close it.'**
  String get sessionTabsGestureHint;

  /// Dismisses the tab gesture hint for good
  ///
  /// In en, this message translates to:
  /// **'Don\'\'t show again'**
  String get sessionTabsGestureHintDismiss;

  /// CodeWalk UI string — chatChooseAgent
  ///
  /// In en, this message translates to:
  /// **'Select agent'**
  String get chatChooseAgent;

  /// CodeWalk UI string — chatChooseModel
  ///
  /// In en, this message translates to:
  /// **'Choose model'**
  String get chatChooseModel;

  /// CodeWalk UI string — modelChooseAgent
  ///
  /// In en, this message translates to:
  /// **'Choose agent'**
  String get modelChooseAgent;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Search model or provider'**
  String get liveModelSearch;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get liveModelFavorites;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get liveModelRecent;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get liveModelFree;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'No models found'**
  String get liveModelNoMatch;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Add to favorites'**
  String get liveModelFavoriteAdd;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Remove from favorites'**
  String get liveModelFavoriteRemove;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Added to favorites'**
  String get liveModelFavoriteAdded;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Removed from favorites'**
  String get liveModelFavoriteRemoved;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Favorites and recent models cannot be saved on this device right now.'**
  String get liveModelPreferencesUnsaved;

  /// V2 live session model and agent selection
  ///
  /// In en, this message translates to:
  /// **'Auto-approve'**
  String get livePermissionAutoApprove;

  /// CodeWalk UI string — chatSlashCommandAgent
  ///
  /// In en, this message translates to:
  /// **'Open agent selector'**
  String get chatSlashCommandAgent;

  /// CodeWalk UI string — chatSlashCommandCompact
  ///
  /// In en, this message translates to:
  /// **'Compact current session context'**
  String get chatSlashCommandCompact;

  /// CodeWalk UI string — chatSlashCommandHelp
  ///
  /// In en, this message translates to:
  /// **'Show command help'**
  String get chatSlashCommandHelp;

  /// CodeWalk UI string — chatSlashCommandModels
  ///
  /// In en, this message translates to:
  /// **'Open model selector'**
  String get chatSlashCommandModels;

  /// CodeWalk UI string — chatSlashCommandNew
  ///
  /// In en, this message translates to:
  /// **'Create a new chat session'**
  String get chatSlashCommandNew;

  /// CodeWalk UI string — chatSlashCommandRedo
  ///
  /// In en, this message translates to:
  /// **'Redo the last undone turn'**
  String get chatSlashCommandRedo;

  /// CodeWalk UI string — chatSlashCommandSessions
  ///
  /// In en, this message translates to:
  /// **'Open conversations list'**
  String get chatSlashCommandSessions;

  /// CodeWalk UI string — chatSlashCommandThinking
  ///
  /// In en, this message translates to:
  /// **'Toggle thinking bubbles'**
  String get chatSlashCommandThinking;

  /// CodeWalk UI string — chatSlashCommandUndo
  ///
  /// In en, this message translates to:
  /// **'Undo the last visible user turn'**
  String get chatSlashCommandUndo;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'Commands'**
  String get commandsTitle;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'Type / in the message field to pick a command.'**
  String get commandsHint;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'This command is not available in this version yet.'**
  String get commandNotYetAvailable;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'This command works inside a conversation. Send a first message to start one.'**
  String get commandNeedsConversation;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'This command is not available for this conversation.'**
  String get commandUnavailableHere;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'Thinking shown'**
  String get commandThinkingShown;

  /// V2 local composer commands
  ///
  /// In en, this message translates to:
  /// **'Thinking hidden'**
  String get commandThinkingHidden;

  /// CodeWalk UI string — chatCompactContext
  ///
  /// In en, this message translates to:
  /// **'Compact Context'**
  String get chatCompactContext;

  /// CodeWalk UI string — chatMessageRewindEdit
  ///
  /// In en, this message translates to:
  /// **'Rewind and edit from here'**
  String get chatMessageRewindEdit;

  /// CodeWalk UI string — chatRedoLastTurn
  ///
  /// In en, this message translates to:
  /// **'Redo last undone turn'**
  String get chatRedoLastTurn;

  /// CodeWalk UI string — chatRedoNothing
  ///
  /// In en, this message translates to:
  /// **'Nothing to redo in this session'**
  String get chatRedoNothing;

  /// CodeWalk UI string — chatUndoLastTurn
  ///
  /// In en, this message translates to:
  /// **'Undo last turn'**
  String get chatUndoLastTurn;

  /// CodeWalk UI string — chatUndoNothing
  ///
  /// In en, this message translates to:
  /// **'Nothing to undo in this session'**
  String get chatUndoNothing;

  /// CodeWalk UI string — msgInfoUndoThisTurn
  ///
  /// In en, this message translates to:
  /// **'Undo this turn'**
  String get msgInfoUndoThisTurn;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'Redo all'**
  String get chatRedoAll;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'Replace draft?'**
  String get turnReplaceDraftTitle;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'You have unsent text in your draft. Replacing it will discard your draft.'**
  String get turnReplaceDraftMessage;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get turnReplaceDraftConfirm;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'The conversation is busy.'**
  String get turnUnavailableBusy;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'Context is currently compacting.'**
  String get turnUnavailableCompacting;

  /// V2 turn actions and draft provenance
  ///
  /// In en, this message translates to:
  /// **'A turn is currently undone.'**
  String get turnUnavailableRevertStaged;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Verifying update…'**
  String get updatesVerifying;

  /// No description provided for @updatesNews.
  ///
  /// In en, this message translates to:
  /// **'What\'\'s new'**
  String get updatesNews;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Install'**
  String get updatesInstall;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Installer opened. Confirm the install on the system screen.'**
  String get updatesInstallerOpened;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get updatesRetry;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Update failed.'**
  String get updatesUpdateFailed;

  /// CodeWalk UI string — settingsAboutCheckOnOpen
  ///
  /// In en, this message translates to:
  /// **'Check for updates on open'**
  String get settingsAboutCheckOnOpen;

  /// CodeWalk UI string — settingsAboutCheckOnOpenDescription
  ///
  /// In en, this message translates to:
  /// **'Automatically check when the app starts'**
  String get settingsAboutCheckOnOpenDescription;

  /// CodeWalk UI string — settingsAboutDismiss
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get settingsAboutDismiss;

  /// Default-checked post-upgrade dialog suppression checkbox
  ///
  /// In en, this message translates to:
  /// **'Do not show again until the next update'**
  String get releaseAnnouncementsDoNotShowAgain;

  /// Post-upgrade announcement dialog title
  ///
  /// In en, this message translates to:
  /// **'What’s new'**
  String get releaseAnnouncementsTitle;

  /// The news card button that opens the release history (#552)
  ///
  /// In en, this message translates to:
  /// **'What’s new'**
  String get settingsAboutNews;

  /// CodeWalk UI string — settingsAboutWhatsNew
  ///
  /// In en, this message translates to:
  /// **'What\'\'s new in v{version}'**
  String settingsAboutWhatsNew(String version);

  /// CodeWalk UI string — appShellInstallingUpdate
  ///
  /// In en, this message translates to:
  /// **'Installing update...'**
  String get appShellInstallingUpdate;

  /// CodeWalk UI string — appShellRestart
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get appShellRestart;

  /// CodeWalk UI string — settingsAboutUpdateInstalled
  ///
  /// In en, this message translates to:
  /// **'Update installed. Restart the app to apply.'**
  String get settingsAboutUpdateInstalled;

  /// CodeWalk UI string — settingsAboutChecking
  ///
  /// In en, this message translates to:
  /// **'Checking...'**
  String get settingsAboutChecking;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Download interrupted. Check your connection, then try again.'**
  String get updatesFailureNetwork;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'The download is unavailable. Try again later.'**
  String get updatesFailureHttp;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Cannot save the update. Free space and check storage permissions.'**
  String get updatesFailureStorage;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Update verification failed. Download the package again.'**
  String get updatesFailureIntegrity;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'This build is not newer than the installed version.'**
  String get updatesFailureDowngrade;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'This app or device does not support this update.'**
  String get updatesFailureUnsupported;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Allow CodeWalk to install apps, then try again.'**
  String get updatesFailureInstallDenied;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'No system installer is available.'**
  String get updatesFailureInstallerMissing;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'The system installer failed. Try opening it again.'**
  String get updatesFailureInstaller;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'The downloaded file is missing. Download it again.'**
  String get updatesFailureFileMissing;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'The update exceeds the download size limit.'**
  String get updatesFailureTooLarge;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'GitHub is limiting update requests. Try again later.'**
  String get updatesRateLimited;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Automatic installation is unavailable for this installation. Use the command below.'**
  String get updatesLinuxUnavailable;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Restart failed. Your running app is still available; try again.'**
  String get updatesRestartFailed;

  /// Windows update prepared; Restart puts it in place
  ///
  /// In en, this message translates to:
  /// **'Update ready. Restart CodeWalk to install it.'**
  String get updatesPrepared;

  /// Restart refused on Windows: another window of the same installation is open
  ///
  /// In en, this message translates to:
  /// **'Another CodeWalk window is open. Close it, then restart again.'**
  String get updatesOtherWindow;

  /// Told by the first start after a Windows update that was not put in place
  ///
  /// In en, this message translates to:
  /// **'The update could not be installed, and the previous version was kept. Try again, or use the command below.'**
  String get updatesNotApplied;

  /// V2 update check
  ///
  /// In en, this message translates to:
  /// **'Resume download.'**
  String get updatesResume;

  /// Desktop window: desktopWindowMinimize
  ///
  /// In en, this message translates to:
  /// **'Minimize'**
  String get desktopWindowMinimize;

  /// Desktop window: desktopWindowMaximize
  ///
  /// In en, this message translates to:
  /// **'Maximize'**
  String get desktopWindowMaximize;

  /// Desktop window: desktopWindowRestore
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get desktopWindowRestore;

  /// Desktop window: settingsBehaviorWindowChrome
  ///
  /// In en, this message translates to:
  /// **'Integrated title bar'**
  String get settingsBehaviorWindowChrome;

  /// Desktop window: settingsBehaviorWindowChromeDescription
  ///
  /// In en, this message translates to:
  /// **'Session tabs and window controls take the top of the window instead of the system title bar.'**
  String get settingsBehaviorWindowChromeDescription;

  /// Desktop window: settingsBehaviorWindowClose
  ///
  /// In en, this message translates to:
  /// **'When closing the window'**
  String get settingsBehaviorWindowClose;

  /// Desktop window: settingsBehaviorWindowCloseDescription
  ///
  /// In en, this message translates to:
  /// **'Close quits CodeWalk. Minimize keeps it running in the taskbar.'**
  String get settingsBehaviorWindowCloseDescription;

  /// Compact row label for a shell command tool
  ///
  /// In en, this message translates to:
  /// **'Shell'**
  String get toolKindShell;

  /// Compact row label for a file read tool
  ///
  /// In en, this message translates to:
  /// **'Read'**
  String get toolKindRead;

  /// Compact row label for a file edit or patch tool
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get toolKindEdit;

  /// Compact row label for a file write tool
  ///
  /// In en, this message translates to:
  /// **'Write'**
  String get toolKindWrite;

  /// Compact row label for a grep or glob search tool
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get toolKindSearch;

  /// Compact row label for a web fetch tool
  ///
  /// In en, this message translates to:
  /// **'Fetch'**
  String get toolKindFetch;

  /// Compact row label for a web search tool
  ///
  /// In en, this message translates to:
  /// **'Web search'**
  String get toolKindWebSearch;

  /// Compact row label for a skill loading tool
  ///
  /// In en, this message translates to:
  /// **'Skill'**
  String get toolKindSkill;

  /// Compact row label for a question tool
  ///
  /// In en, this message translates to:
  /// **'Question'**
  String get toolKindQuestion;

  /// Fallback compact row label for an unclassified tool
  ///
  /// In en, this message translates to:
  /// **'Tool'**
  String get toolKindTool;

  /// Compact row label for a script that calls tools
  ///
  /// In en, this message translates to:
  /// **'Script'**
  String get toolKindScript;

  /// Button of a generated video: opens it in the device player
  ///
  /// In en, this message translates to:
  /// **'Play video'**
  String get outputMediaPlayVideo;

  /// Compact streaming reasoning line with extracted heading
  ///
  /// In en, this message translates to:
  /// **'Thinking: {heading}'**
  String chatThinkingHeading(String heading);

  /// Compact completed reasoning line without duration
  ///
  /// In en, this message translates to:
  /// **'Thought'**
  String get chatThought;

  /// Compact completed reasoning line with elapsed thinking duration
  ///
  /// In en, this message translates to:
  /// **'Thought · {duration}'**
  String chatThoughtDuration(String duration);

  /// Compact activity summary fragment for edited or written files
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Edited 1 file} other{Edited {count} files}}'**
  String activityEdited(int count);

  /// Compact activity summary fragment for read files
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Explored 1 file} other{Explored {count} files}}'**
  String activityExplored(int count);

  /// Compact activity summary fragment for searches
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 search} other{{count} searches}}'**
  String activitySearched(int count);

  /// Compact activity summary fragment for fetched web pages
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Fetched 1 page} other{Fetched {count} pages}}'**
  String activityFetched(int count);

  /// Compact activity summary fragment for shell commands
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Ran 1 command} other{Ran {count} commands}}'**
  String activityCommands(int count);

  /// Compact activity summary fragment for loaded skills
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 skill} other{{count} skills}}'**
  String activitySkills(int count);

  /// Compact activity summary fragment for reasoning steps
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Thought} other{Thought {count} times}}'**
  String activityThought(int count);

  /// Compact activity summary fragment for other tool steps
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 step} other{{count} steps}}'**
  String activitySteps(int count);

  /// Compact activity summary fragment for still-running items
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 running} other{{count} running}}'**
  String activityRunning(int count);

  /// Compact activity summary fragment for failed or interrupted items
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 failed} other{{count} failed}}'**
  String activityFailed(int count);

  /// Tooltip for the unified sub-agent and shell capsule when shells are present
  ///
  /// In en, this message translates to:
  /// **'{count} active sub-agents and shells'**
  String liveActivityCapsuleCount(int count);

  /// Empty tab state in the unified sub-agent and shell capsule
  ///
  /// In en, this message translates to:
  /// **'Nothing here.'**
  String get liveActivityEmpty;

  /// Empty state when a running shell has produced no output yet
  ///
  /// In en, this message translates to:
  /// **'No output yet.'**
  String get liveShellOutputEmpty;

  /// Notice when a shell's captured output is no longer available (e.g. 404)
  ///
  /// In en, this message translates to:
  /// **'Shell output is no longer available.'**
  String get liveShellOutputUnavailable;

  /// Button to load the next page of captured shell output
  ///
  /// In en, this message translates to:
  /// **'Load more output'**
  String get liveShellLoadMore;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Attach'**
  String get composerAttach;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get composerAttachImage;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get composerAttachFile;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get composerAttachAudio;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get composerAttachLocation;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Remove attachment'**
  String get composerAttachRemove;

  /// Notice when the composer attachment cap is reached
  ///
  /// In en, this message translates to:
  /// **'Up to {max} attachments per message'**
  String composerAttachTooMany(int max);

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'File exceeds the 100 MB limit'**
  String get composerAttachTooLarge;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Empty files can’t be attached'**
  String get composerAttachEmpty;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t read the selected file'**
  String get composerAttachReadFailed;

  /// Files dragged into the composer (#738)
  ///
  /// In en, this message translates to:
  /// **'Drop files here'**
  String get composerDropHere;

  /// Files dragged into the composer (#738)
  ///
  /// In en, this message translates to:
  /// **'Folders can’t be attached'**
  String get composerAttachFolder;

  /// Files dragged into the composer (#738)
  ///
  /// In en, this message translates to:
  /// **'Only files and images can be attached'**
  String get composerAttachNotAFile;

  /// Notice when more than one kind of problem kept items out; reason is the first one's own message
  ///
  /// In en, this message translates to:
  /// **'Some items weren’t attached: {reason}'**
  String composerAttachSome(String reason);

  /// Files dragged into the composer (#738)
  ///
  /// In en, this message translates to:
  /// **'Not attached: you left that conversation'**
  String get composerAttachLeft;

  /// Spoken by screen readers once files are attached
  ///
  /// In en, this message translates to:
  /// **'Attachments added: {count}'**
  String composerAttachAdded(int count);

  /// File name, without extension, of a pasted picture that has none; ASCII letters only, or the English words are used (#739)
  ///
  /// In en, this message translates to:
  /// **'Pasted image'**
  String get composerPastedImage;

  /// Pasting into the composer (#739)
  ///
  /// In en, this message translates to:
  /// **'There is nothing to paste'**
  String get composerPasteNothing;

  /// Pasting into the composer (#739)
  ///
  /// In en, this message translates to:
  /// **'Files can’t be attached now'**
  String get composerAttachNotNow;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t upload attachment'**
  String get composerAttachUploadFailed;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'This server doesn’t accept uploaded files'**
  String get composerAttachUploadUnavailable;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Uploaded as file'**
  String get composerAttachUploadedAsFile;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Attach location'**
  String get composerLocationTitle;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Use current location'**
  String get composerLocationUseCurrent;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Latitude'**
  String get composerLocationLatitude;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Longitude'**
  String get composerLocationLongitude;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Label (optional)'**
  String get composerLocationLabel;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Enter valid latitude (-90 to 90) and longitude (-180 to 180)'**
  String get composerLocationInvalid;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Allow location access or enter coordinates manually'**
  String get composerLocationDenied;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Current location isn’t available on this device'**
  String get composerLocationUnavailable;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Attach'**
  String get composerLocationAdd;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'View image'**
  String get attachmentImagePreview;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Open file'**
  String get attachmentOpenFile;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Open in maps'**
  String get attachmentOpenMap;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Play audio'**
  String get attachmentPlayAudio;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Pause audio'**
  String get attachmentPauseAudio;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Audio playback unavailable'**
  String get attachmentAudioUnavailable;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Preview unavailable on this device'**
  String get attachmentPreviewUnavailable;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load attachment'**
  String get attachmentLoadFailed;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get attachmentRetry;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t open attachment'**
  String get attachmentOpenFailed;

  /// V2 attachments (#473)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t open maps app; coordinates copied'**
  String get attachmentMapFailed;

  /// Compact attachment summary for pending or outbox rows
  ///
  /// In en, this message translates to:
  /// **'Attachments: {count}'**
  String attachmentCountLabel(int count);

  /// No description provided for @contextUsageTitle.
  ///
  /// In en, this message translates to:
  /// **'Context usage'**
  String get contextUsageTitle;

  /// No description provided for @contextUsageUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Context usage unavailable'**
  String get contextUsageUnavailable;

  /// No description provided for @contextUsageUsage.
  ///
  /// In en, this message translates to:
  /// **'Usage'**
  String get contextUsageUsage;

  /// No description provided for @contextUsageTokens.
  ///
  /// In en, this message translates to:
  /// **'Tokens'**
  String get contextUsageTokens;

  /// No description provided for @contextUsageCost.
  ///
  /// In en, this message translates to:
  /// **'Cost'**
  String get contextUsageCost;

  /// No description provided for @contextUsageLimit.
  ///
  /// In en, this message translates to:
  /// **'Limit'**
  String get contextUsageLimit;

  /// No description provided for @contextUsageInput.
  ///
  /// In en, this message translates to:
  /// **'Input'**
  String get contextUsageInput;

  /// No description provided for @contextUsageOutput.
  ///
  /// In en, this message translates to:
  /// **'Output'**
  String get contextUsageOutput;

  /// No description provided for @contextUsageReasoning.
  ///
  /// In en, this message translates to:
  /// **'Reasoning'**
  String get contextUsageReasoning;

  /// No description provided for @contextUsageCacheRead.
  ///
  /// In en, this message translates to:
  /// **'Cache read'**
  String get contextUsageCacheRead;

  /// No description provided for @contextUsageCacheWrite.
  ///
  /// In en, this message translates to:
  /// **'Cache write'**
  String get contextUsageCacheWrite;

  /// No description provided for @contextUsageEstimated.
  ///
  /// In en, this message translates to:
  /// **'Estimated'**
  String get contextUsageEstimated;

  /// No description provided for @contextUsageAutoCompactionNote.
  ///
  /// In en, this message translates to:
  /// **'Compaction summarizes older context to stay within the model limit without deleting your conversation.'**
  String get contextUsageAutoCompactionNote;

  /// No description provided for @contextUsageCompactNow.
  ///
  /// In en, this message translates to:
  /// **'Compact now'**
  String get contextUsageCompactNow;

  /// No description provided for @contextUsageCompacting.
  ///
  /// In en, this message translates to:
  /// **'Compacting...'**
  String get contextUsageCompacting;

  /// No description provided for @contextUsageQuotaNotExposed.
  ///
  /// In en, this message translates to:
  /// **'Quota is not exposed by this harness.'**
  String get contextUsageQuotaNotExposed;

  /// No description provided for @contextUsageQuotaNone.
  ///
  /// In en, this message translates to:
  /// **'No quota windows reported.'**
  String get contextUsageQuotaNone;

  /// No description provided for @contextUsagePartial.
  ///
  /// In en, this message translates to:
  /// **'Partial'**
  String get contextUsagePartial;

  /// No description provided for @contextUsageFromCache.
  ///
  /// In en, this message translates to:
  /// **'Input from cache'**
  String get contextUsageFromCache;

  /// No description provided for @contextUsageUnknownCurrency.
  ///
  /// In en, this message translates to:
  /// **'Unknown currency'**
  String get contextUsageUnknownCurrency;

  /// No description provided for @updatesCachedInstall.
  ///
  /// In en, this message translates to:
  /// **'Update downloaded. Tap to install.'**
  String get updatesCachedInstall;

  /// No description provided for @updatesNotificationTitle.
  ///
  /// In en, this message translates to:
  /// **'CodeWalk updated'**
  String get updatesNotificationTitle;

  /// No description provided for @updatesNotificationBody.
  ///
  /// In en, this message translates to:
  /// **'Tap to reopen CodeWalk.'**
  String get updatesNotificationBody;

  /// Display menu toggle label for showing or hiding the session task list panel
  ///
  /// In en, this message translates to:
  /// **'Task list'**
  String get settingsAppearanceTaskList;

  /// Expanded task list header; the progress chip beside it carries the counts (#549)
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get sessionTodoTasks;

  /// Wide collapsed task list summary showing the active task index, total, and content
  ///
  /// In en, this message translates to:
  /// **'Task {index}/{total} · {content}'**
  String sessionTodoTaskProgress(int index, int total, String content);

  /// Compact mobile collapsed task list summary showing count-first active task
  ///
  /// In en, this message translates to:
  /// **'{current}/{total} {content}'**
  String sessionTodoInProgressCompact(int current, int total, String content);

  /// Compact mobile collapsed task list completion summary when no task is in progress
  ///
  /// In en, this message translates to:
  /// **'{count}/{total} done'**
  String sessionTodoDoneCompact(int count, int total);

  /// Wide collapsed task list completion summary when no task is in progress
  ///
  /// In en, this message translates to:
  /// **'Tasks {count}/{total} completed'**
  String sessionTodoCompletedCount(int count, int total);

  /// Count of cancelled tasks in the session task list
  ///
  /// In en, this message translates to:
  /// **'{count} cancelled'**
  String sessionTodoCancelledCount(int count);

  /// Compact badge for additional tasks running in parallel
  ///
  /// In en, this message translates to:
  /// **'+{count}'**
  String sessionTodoMoreInProgress(int count);

  /// Accessible label for additional tasks running in parallel
  ///
  /// In en, this message translates to:
  /// **'{count} more in progress'**
  String sessionTodoMoreInProgressSemantic(int count);

  /// Accessible status label for a pending task
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get sessionTodoStatusPending;

  /// Accessible label for the task list progress indicator
  ///
  /// In en, this message translates to:
  /// **'{completed} of {total} tasks completed'**
  String sessionTodoProgressSemantic(int completed, int total);

  /// Centered timeline divider label while context compaction is in progress
  ///
  /// In en, this message translates to:
  /// **'Compacting context…'**
  String get liveCompactionRunning;

  /// Centered timeline divider label after context compaction completes
  ///
  /// In en, this message translates to:
  /// **'Context compacted'**
  String get liveCompactionCompleted;

  /// Centered timeline divider label when context compaction fails
  ///
  /// In en, this message translates to:
  /// **'Context compaction failed'**
  String get liveCompactionFailed;

  /// Centered timeline divider label when context compaction is interrupted
  ///
  /// In en, this message translates to:
  /// **'Context compaction interrupted'**
  String get liveCompactionInterrupted;

  /// Compact token usage summary inside an expanded compaction notice
  ///
  /// In en, this message translates to:
  /// **'{input} in · {output} out'**
  String liveCompactionUsage(String input, String output);

  /// Label for an automatic context compaction trigger
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get liveCompactionTriggerAuto;

  /// Label for a manually requested context compaction trigger
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get liveCompactionTriggerManual;

  /// Display menu toggle label for showing tokens per second on final turn responses
  ///
  /// In en, this message translates to:
  /// **'Tokens per second'**
  String get settingsAppearanceTokensPerSecond;

  /// Compact tokens per second chip value
  ///
  /// In en, this message translates to:
  /// **'{value} tok/s'**
  String msgInfoTokensPerSecondValue(String value);

  /// Message info dialog row label showing token generation speed
  ///
  /// In en, this message translates to:
  /// **'Speed: {tps}'**
  String msgInfoTokensPerSecond(String tps);

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Show conversations as tabs from the {menu} menu'**
  String composerTipTabs(String menu);

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Turn these tips off in the {menu} menu'**
  String composerTipTipsOff(String menu);

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Double-tap the empty Send to tell the agent to continue'**
  String get composerTipContinue;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Press Escape twice to stop the reply'**
  String get composerTipEscape;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Tap a message to copy it, forward it and more'**
  String get composerTipMessageBar;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Double-tap a word in a message to select it'**
  String get composerTipSelectWord;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Star a model in the model list, or long-press it, to keep it on top'**
  String get composerTipFavorite;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Switch models, variants and agents from the keyboard; see {place}'**
  String composerTipShortcuts(String place);

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Type / for commands such as /compact or /undo'**
  String get composerTipSlash;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Pin actions to the top bar from its menu'**
  String get composerTipPin;

  /// V2 composer tips about real features (#548)
  ///
  /// In en, this message translates to:
  /// **'Tip: Pick the voice that reads messages aloud in {place}'**
  String composerTipVoice(String place);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Provider quotas'**
  String get providerQuotaTitle;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Remaining quota of the services your OpenCode servers use'**
  String get providerQuotaSettingsDescription;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'CodeWalk reads the logins stored on the OpenCode server and asks each service from this device. Tokens are never saved or logged. A service is on when the server holds a login for it, until you turn it off for that server. OpenCode Go connected with an OpenCode account is told by the server itself. For a Claude Agent login, the server itself runs /usage in Claude Code. For a Sign in with ChatGPT login, the server’s own Codex CLI is asked, so the quota is that of its account, which may be another one. Gemini is asked through the server’s Antigravity CLI, whose account may also be another one. In the browser, Codex and Claude Code are also asked through the server’s own programs, whose accounts may be other ones too.'**
  String get providerQuotaSettingsIntro;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Add a server to choose its services.'**
  String get providerQuotaSettingsNoServers;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'{status} (unofficial route)'**
  String providerQuotaUnofficialRoute(String status);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Unavailable in the browser'**
  String get providerQuotaBrowserUnavailable;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Refresh quotas'**
  String get providerQuotaRefresh;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Updated {time}'**
  String providerQuotaUpdatedAt(String time);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Last read {time}'**
  String providerQuotaLastRead(String time);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Provider quotas are off for this server.'**
  String get providerQuotaOff;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Choose services'**
  String get providerQuotaOpenSettings;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Reading quotas…'**
  String get providerQuotaLoading;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'This server does not share its logins. Update OpenCode.'**
  String get providerQuotaNotOffered;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'The server refused this app’s credentials.'**
  String get providerQuotaServerUnauthorized;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server.'**
  String get providerQuotaServerUnreachable;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'The server’s answer was not understood. Update OpenCode.'**
  String get providerQuotaServerInvalid;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Not connected on this server'**
  String get providerQuotaNotConnected;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'This kind of login cannot read the quota'**
  String get providerQuotaUnsupportedLogin;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'More than one active login on this server'**
  String get providerQuotaAmbiguousLogin;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Login expired; use the service in OpenCode to renew it'**
  String get providerQuotaLoginExpired;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'The stored login may not read this quota'**
  String get providerQuotaAccessDenied;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'The service changed its endpoint'**
  String get providerQuotaEndpointChanged;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Unexpected answer from the service'**
  String get providerQuotaUnknownAnswer;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Too many requests; try again later'**
  String get providerQuotaRateLimited;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'The service is failing'**
  String get providerQuotaProviderError;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Could not reach the service'**
  String get providerQuotaNetwork;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'The browser could not read this service'**
  String get providerQuotaFailedInBrowser;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'{percent}% used'**
  String providerQuotaUsedPercent(String percent);

  /// Provider quotas shown by what is left instead of what was used (#665)
  ///
  /// In en, this message translates to:
  /// **'{percent}% left'**
  String providerQuotaRemainingPercent(String percent);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Resets {time}'**
  String providerQuotaResetsAt(String time);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'{amount} left'**
  String providerQuotaRemaining(String amount);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'{remaining} of {limit} left'**
  String providerQuotaRemainingOf(String remaining, String limit);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Unlimited'**
  String get providerQuotaUnlimited;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'No limits reported'**
  String get providerQuotaNoLimits;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'{hours} h'**
  String providerQuotaWindowHours(String hours);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String providerQuotaWindowMinutes(String minutes);

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Current window'**
  String get providerQuotaWindowRolling;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Weekly'**
  String get providerQuotaWindowWeekly;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get providerQuotaWindowMonthly;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Balance'**
  String get providerQuotaWindowBalance;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Credits'**
  String get providerQuotaWindowCredits;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Key budget'**
  String get providerQuotaWindowKeyBudget;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Spending limit'**
  String get providerQuotaWindowSpendLimit;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Premium requests'**
  String get providerQuotaScopePremium;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get providerQuotaScopeChat;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Completions'**
  String get providerQuotaScopeCompletions;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Could not save the choice.'**
  String get providerQuotaSaveFailed;

  /// Provider quotas read from the OpenCode server's stored logins (#558)
  ///
  /// In en, this message translates to:
  /// **'Could not check your choice for this service; it was not asked'**
  String get providerQuotaConsentUnavailable;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Save image'**
  String get mermaidSaveImage;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Share image'**
  String get mermaidShareImage;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Zoom in'**
  String get mermaidZoomIn;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Zoom out'**
  String get mermaidZoomOut;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Fit diagram'**
  String get mermaidFit;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Lock pan and zoom'**
  String get mermaidLock;

  /// Mermaid diagram controls and image export
  ///
  /// In en, this message translates to:
  /// **'Enable pan and zoom'**
  String get mermaidUnlock;

  /// Mermaid diagram full-screen view (#563)
  ///
  /// In en, this message translates to:
  /// **'Full screen'**
  String get mermaidFullscreen;

  /// Mermaid diagram full-screen view (#563)
  ///
  /// In en, this message translates to:
  /// **'Exit full screen'**
  String get mermaidExitFullscreen;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get filesTitle;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'Search files by name'**
  String get filesSearchHint;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This folder is empty'**
  String get filesEmptyFolder;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'No file or folder matches'**
  String get filesNoResults;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'The search did not work'**
  String get filesSearchFailed;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This folder could not be read'**
  String get filesFolderFailed;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get filesRetry;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This file is binary and is not shown'**
  String get filesBinary;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This file is not UTF-8 text and is not shown'**
  String get filesUnknownEncoding;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This file is empty'**
  String get filesEmptyFile;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This file is larger than 256 KB and is not shown'**
  String get filesTooLarge;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This file no longer exists'**
  String get filesNotFound;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This file could not be read'**
  String get filesReadFailed;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'Only the beginning of this file is shown'**
  String get filesTruncated;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'Back to files'**
  String get filesBack;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'Close files'**
  String get filesClose;

  /// Read-only project files browser (#289)
  ///
  /// In en, this message translates to:
  /// **'This conversation moved; open Files again'**
  String get filesStale;

  /// Project files sidebar of a wide workspace (#588)
  ///
  /// In en, this message translates to:
  /// **'Show Files sidebar'**
  String get filesSidebarShow;

  /// Project files sidebar of a wide workspace (#588)
  ///
  /// In en, this message translates to:
  /// **'Hide Files sidebar'**
  String get filesSidebarHide;

  /// Formatted Markdown in the project files viewer (#689)
  ///
  /// In en, this message translates to:
  /// **'Show source'**
  String get filesShowSource;

  /// Formatted Markdown in the project files viewer (#689)
  ///
  /// In en, this message translates to:
  /// **'Show formatted'**
  String get filesShowFormatted;

  /// Formatted Markdown in the project files viewer (#689)
  ///
  /// In en, this message translates to:
  /// **'This file is too long to show formatted; this is its source'**
  String get filesTooLongFormatted;

  /// A project audio file over the playback limit in the files viewer (#690)
  ///
  /// In en, this message translates to:
  /// **'This audio is larger than 20 MB and cannot be played here'**
  String get filesAudioTooLarge;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get filesMoreActions;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Save to device'**
  String get filesSaveToDevice;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get filesShare;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Open with another app'**
  String get filesOpenWith;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Copying from the server…'**
  String get filesDownloading;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'This file ({size}) will be downloaded over the mobile network. Continue?'**
  String filesMobileData(String size);

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Saved to this device'**
  String get filesSavedToDevice;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'The file could not be copied'**
  String get filesExportFailed;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'This file is too large to copy to this device'**
  String get filesExportTooLarge;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'No app on this device can open this file'**
  String get filesNoAppToOpen;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'This file has unsaved changes. Only the saved version will be copied.'**
  String get filesExportUnsaved;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get filesExportContinue;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'This server cannot send this file. It may be too old to report file sizes.'**
  String get filesIncompatible;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'This file is too large to share. Save it to the device instead.'**
  String get filesShareTooLarge;

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'“{name}” already exists. Replace it?'**
  String filesReplaceQuestion(String name);

  /// Saving, sharing and opening a project file outside the app (#692)
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get filesReplace;

  /// A project file's menu in Files (#786)
  ///
  /// In en, this message translates to:
  /// **'Copy path'**
  String get filesCopyPath;

  /// A project file's menu in Files (#786)
  ///
  /// In en, this message translates to:
  /// **'Added to your message'**
  String get filesAddedToChat;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Changes'**
  String get changesTitle;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Uncommitted'**
  String get changesUncommitted;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Branch'**
  String get changesBranch;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Compared with {base}'**
  String changesComparedWith(String base);

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file} other{{count} files}}'**
  String changesFileCount(int count);

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Added'**
  String get changesAdded;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Modified'**
  String get changesModified;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Deleted'**
  String get changesDeleted;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Line {line} added'**
  String changesLineAdded(String line);

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Line {line} removed'**
  String changesLineRemoved(String line);

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Lines {range}'**
  String changesSection(String range);

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Open in Files'**
  String get changesOpenFile;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Select a file to see what changed'**
  String get changesSelectFile;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'This file has no changes any more'**
  String get changesFileGone;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'New folder. The files in it are not listed.'**
  String get changesNewFolder;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'This file is binary; its contents are not compared'**
  String get changesBinary;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'The server left this file’s lines out because of their size'**
  String get changesLinesLeftOut;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'No text changes to show'**
  String get changesNoText;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Nothing is waiting to be committed'**
  String get changesNoneUncommitted;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'This branch changed nothing'**
  String get changesNoneBranch;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'No version control was found in this project, so there is nothing to compare'**
  String get changesNoVersionControl;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'This branch could not be compared with a base branch. Uncommitted still shows the work that is not committed.'**
  String get changesNoBase;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'The changes could not be read'**
  String get changesReadFailed;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'Could not refresh; this is what was read before'**
  String get changesNotRefreshed;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'These changes are too large to show here'**
  String get changesTooLarge;

  /// Changed files of a project and their diffs (#694)
  ///
  /// In en, this message translates to:
  /// **'This conversation moved; open Changes again'**
  String get changesMoved;

  /// Markdown images in timeline (#561)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load image'**
  String get markdownImageLoadFailed;

  /// Markdown images in timeline (#561)
  ///
  /// In en, this message translates to:
  /// **'Image unavailable'**
  String get markdownImageUnavailable;

  /// Markdown images in timeline (#561)
  ///
  /// In en, this message translates to:
  /// **'Image exceeds the 8 MB limit'**
  String get markdownImageTooLarge;

  /// Markdown images in timeline (#561)
  ///
  /// In en, this message translates to:
  /// **'Open in browser'**
  String get markdownImageOpenExternal;

  /// Audio links in messages (#732)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load the audio'**
  String get markdownAudioLoadFailed;

  /// Audio links in messages (#732)
  ///
  /// In en, this message translates to:
  /// **'This is not an audio that can be played'**
  String get markdownAudioInvalid;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'Pause video'**
  String get markdownVideoPause;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get markdownVideoMute;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get markdownVideoUnmute;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load the video'**
  String get markdownVideoLoadFailed;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'Couldn’t load the video. Its site may not let web pages read it'**
  String get markdownVideoBlocked;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'This is not a video that can be played'**
  String get markdownVideoInvalid;

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'This video is too large to play here ({megabytes} MB at most)'**
  String markdownVideoTooLarge(int megabytes);

  /// Video links in messages (#736)
  ///
  /// In en, this message translates to:
  /// **'This device could not play this video'**
  String get markdownVideoUnplayable;

  /// No description provided for @settingsExperimentalTitle.
  ///
  /// In en, this message translates to:
  /// **'Experimental'**
  String get settingsExperimentalTitle;

  /// No description provided for @settingsExperimentalDescription.
  ///
  /// In en, this message translates to:
  /// **'Experimental controls and their safety limits'**
  String get settingsExperimentalDescription;

  /// No description provided for @settingsExperimentalFileWrites.
  ///
  /// In en, this message translates to:
  /// **'File writes'**
  String get settingsExperimentalFileWrites;

  /// No description provided for @settingsExperimentalFileWritesWarning.
  ///
  /// In en, this message translates to:
  /// **'Allow editing and saving existing project text files (up to 64 KB). OpenCode does not yet enforce remote physical symlink or race (TOCTOU) confinement; CodeWalk checks paths and reads under server confinement before saving, but cannot guarantee server-side physical containment.'**
  String get settingsExperimentalFileWritesWarning;

  /// No description provided for @filesSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get filesSave;

  /// No description provided for @filesSaved.
  ///
  /// In en, this message translates to:
  /// **'File saved'**
  String get filesSaved;

  /// No description provided for @filesSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get filesSaving;

  /// No description provided for @filesUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get filesUndo;

  /// No description provided for @filesRedo.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get filesRedo;

  /// No description provided for @filesAutosave.
  ///
  /// In en, this message translates to:
  /// **'Autosave'**
  String get filesAutosave;

  /// No description provided for @filesReload.
  ///
  /// In en, this message translates to:
  /// **'Reload'**
  String get filesReload;

  /// No description provided for @filesSaveAnyway.
  ///
  /// In en, this message translates to:
  /// **'Save anyway'**
  String get filesSaveAnyway;

  /// No description provided for @filesAddToChat.
  ///
  /// In en, this message translates to:
  /// **'Add to chat'**
  String get filesAddToChat;

  /// No description provided for @filesCloseTab.
  ///
  /// In en, this message translates to:
  /// **'Close tab'**
  String get filesCloseTab;

  /// No description provided for @filesReadOnlyWritesOff.
  ///
  /// In en, this message translates to:
  /// **'Read-only — File writes are turned off in Experimental settings'**
  String get filesReadOnlyWritesOff;

  /// No description provided for @filesReadOnlyUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Read-only — This server does not advertise file writes'**
  String get filesReadOnlyUnsupported;

  /// No description provided for @filesReadOnlyTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Read-only — Files larger than 64 KB cannot be edited'**
  String get filesReadOnlyTooLarge;

  /// No description provided for @filesReadOnlyTruncated.
  ///
  /// In en, this message translates to:
  /// **'Read-only — Truncated files cannot be edited'**
  String get filesReadOnlyTruncated;

  /// No description provided for @filesDraftTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Draft exceeds the 64 KB save limit'**
  String get filesDraftTooLarge;

  /// No description provided for @filesSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save file'**
  String get filesSaveFailed;

  /// No description provided for @filesSaveConflict.
  ///
  /// In en, this message translates to:
  /// **'File changed on the server since it was opened'**
  String get filesSaveConflict;

  /// No description provided for @filesSaveUntrusted.
  ///
  /// In en, this message translates to:
  /// **'Server returned an untrusted destination path; check the file on the host'**
  String get filesSaveUntrusted;

  /// No description provided for @filesSaveStale.
  ///
  /// In en, this message translates to:
  /// **'Conversation moved or reconnected; reload this file to continue'**
  String get filesSaveStale;

  /// No description provided for @filesSaveNotFound.
  ///
  /// In en, this message translates to:
  /// **'File no longer exists in this project'**
  String get filesSaveNotFound;

  /// No description provided for @filesUnsavedTitle.
  ///
  /// In en, this message translates to:
  /// **'Unsaved changes'**
  String get filesUnsavedTitle;

  /// No description provided for @filesUnsavedBody.
  ///
  /// In en, this message translates to:
  /// **'Save changes before closing?'**
  String get filesUnsavedBody;

  /// No description provided for @filesUnsavedDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get filesUnsavedDiscard;

  /// No description provided for @filesMenuCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get filesMenuCopy;

  /// No description provided for @filesMenuCut.
  ///
  /// In en, this message translates to:
  /// **'Cut'**
  String get filesMenuCut;

  /// No description provided for @filesMenuPaste.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get filesMenuPaste;

  /// No description provided for @filesMenuSelectAll.
  ///
  /// In en, this message translates to:
  /// **'Select all'**
  String get filesMenuSelectAll;

  /// No description provided for @terminalTitle.
  ///
  /// In en, this message translates to:
  /// **'Terminal'**
  String get terminalTitle;

  /// No description provided for @terminalOpen.
  ///
  /// In en, this message translates to:
  /// **'Open terminal'**
  String get terminalOpen;

  /// No description provided for @terminalConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting to terminal…'**
  String get terminalConnecting;

  /// No description provided for @terminalReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting to terminal…'**
  String get terminalReconnecting;

  /// No description provided for @terminalReconnect.
  ///
  /// In en, this message translates to:
  /// **'Reconnect'**
  String get terminalReconnect;

  /// No description provided for @terminalMaximize.
  ///
  /// In en, this message translates to:
  /// **'Maximize terminal'**
  String get terminalMaximize;

  /// No description provided for @terminalRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore terminal'**
  String get terminalRestore;

  /// No description provided for @terminalMinimize.
  ///
  /// In en, this message translates to:
  /// **'Minimize terminal'**
  String get terminalMinimize;

  /// No description provided for @terminalClose.
  ///
  /// In en, this message translates to:
  /// **'Close terminal'**
  String get terminalClose;

  /// No description provided for @terminalCloseFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not close the terminal.'**
  String get terminalCloseFailed;

  /// No description provided for @terminalExited.
  ///
  /// In en, this message translates to:
  /// **'Terminal exited'**
  String get terminalExited;

  /// No description provided for @terminalUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Terminal unavailable'**
  String get terminalUnavailable;

  /// No description provided for @terminalRefused.
  ///
  /// In en, this message translates to:
  /// **'Terminal connection refused'**
  String get terminalRefused;

  /// No description provided for @terminalAuthRequired.
  ///
  /// In en, this message translates to:
  /// **'Server authentication required for terminal'**
  String get terminalAuthRequired;

  /// No description provided for @terminalStale.
  ///
  /// In en, this message translates to:
  /// **'Session changed; reopen terminal to continue'**
  String get terminalStale;

  /// No description provided for @terminalPendingActionBadge.
  ///
  /// In en, this message translates to:
  /// **'Action needed in chat'**
  String get terminalPendingActionBadge;

  /// No description provided for @terminalLeaveTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave active terminal?'**
  String get terminalLeaveTitle;

  /// No description provided for @terminalLeaveBody.
  ///
  /// In en, this message translates to:
  /// **'This terminal will end when you leave this conversation.'**
  String get terminalLeaveBody;

  /// No description provided for @terminalLeaveConfirm.
  ///
  /// In en, this message translates to:
  /// **'Leave'**
  String get terminalLeaveConfirm;

  /// No description provided for @terminalKeyEsc.
  ///
  /// In en, this message translates to:
  /// **'Esc'**
  String get terminalKeyEsc;

  /// No description provided for @terminalKeyTab.
  ///
  /// In en, this message translates to:
  /// **'Tab'**
  String get terminalKeyTab;

  /// No description provided for @terminalKeyCtrl.
  ///
  /// In en, this message translates to:
  /// **'Ctrl'**
  String get terminalKeyCtrl;

  /// No description provided for @terminalKeyAlt.
  ///
  /// In en, this message translates to:
  /// **'Alt'**
  String get terminalKeyAlt;

  /// No description provided for @terminalOpenLink.
  ///
  /// In en, this message translates to:
  /// **'Open link'**
  String get terminalOpenLink;

  /// No description provided for @terminalLinks.
  ///
  /// In en, this message translates to:
  /// **'Links…'**
  String get terminalLinks;

  /// No description provided for @terminalNoLinks.
  ///
  /// In en, this message translates to:
  /// **'No links in this terminal'**
  String get terminalNoLinks;

  /// No description provided for @terminalPasteBlocked.
  ///
  /// In en, this message translates to:
  /// **'The clipboard could not be read. Paste the text here to send it to the terminal.'**
  String get terminalPasteBlocked;

  /// No description provided for @composerShellMode.
  ///
  /// In en, this message translates to:
  /// **'Shell'**
  String get composerShellMode;

  /// No description provided for @composerShellHint.
  ///
  /// In en, this message translates to:
  /// **'Run a shell command in this project…'**
  String get composerShellHint;

  /// No description provided for @composerShellExit.
  ///
  /// In en, this message translates to:
  /// **'Exit shell mode'**
  String get composerShellExit;

  /// No description provided for @composerShellToggleTooltip.
  ///
  /// In en, this message translates to:
  /// **'Toggle shell mode (!)'**
  String get composerShellToggleTooltip;

  /// No description provided for @composerShellNotFound.
  ///
  /// In en, this message translates to:
  /// **'Session not found; command not run'**
  String get composerShellNotFound;

  /// No description provided for @composerShellUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Shell runner is unavailable on this server'**
  String get composerShellUnavailable;

  /// No description provided for @composerShellUncertain.
  ///
  /// In en, this message translates to:
  /// **'Could not confirm whether the shell command started'**
  String get composerShellUncertain;

  /// No description provided for @composerShellRejected.
  ///
  /// In en, this message translates to:
  /// **'Shell command was rejected'**
  String get composerShellRejected;

  /// No description provided for @composerShellAttachmentsIgnored.
  ///
  /// In en, this message translates to:
  /// **'Staged attachments are not sent in shell mode'**
  String get composerShellAttachmentsIgnored;

  /// V2 composer commands and mentions (#292) — composerCommandNotFound
  ///
  /// In en, this message translates to:
  /// **'Command not found on the server.'**
  String get composerCommandNotFound;

  /// V2 composer commands and mentions (#292) — composerCommandUnavailable
  ///
  /// In en, this message translates to:
  /// **'Commands are unavailable right now.'**
  String get composerCommandUnavailable;

  /// V2 composer commands and mentions (#292) — composerCommandUncertain
  ///
  /// In en, this message translates to:
  /// **'Command outcome could not be confirmed. Check the conversation before sending again.'**
  String get composerCommandUncertain;

  /// V2 composer commands and mentions (#292) — composerCommandRejected
  ///
  /// In en, this message translates to:
  /// **'The server rejected this command.'**
  String get composerCommandRejected;

  /// V2 composer commands and mentions (#292) — composerCommandCatalogFailed
  ///
  /// In en, this message translates to:
  /// **'Could not load server commands. Your typed command was kept.'**
  String get composerCommandCatalogFailed;

  /// V2 composer commands and mentions (#292) — composerCommandSourceLocal
  ///
  /// In en, this message translates to:
  /// **'Local'**
  String get composerCommandSourceLocal;

  /// V2 composer commands and mentions (#292) — composerCommandSourceServer
  ///
  /// In en, this message translates to:
  /// **'Server'**
  String get composerCommandSourceServer;

  /// V2 composer commands and mentions (#292) — composerMentionsTitle
  ///
  /// In en, this message translates to:
  /// **'Mentions'**
  String get composerMentionsTitle;

  /// V2 composer commands and mentions (#292) — composerMentionsFiles
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get composerMentionsFiles;

  /// V2 composer commands and mentions (#292) — composerMentionsAgents
  ///
  /// In en, this message translates to:
  /// **'Agents'**
  String get composerMentionsAgents;

  /// V2 composer commands and mentions (#292) — composerMentionsSkills
  ///
  /// In en, this message translates to:
  /// **'Skills'**
  String get composerMentionsSkills;

  /// No description provided for @modelNoTools.
  ///
  /// In en, this message translates to:
  /// **'Cannot use tools'**
  String get modelNoTools;

  /// No description provided for @modelUsesTools.
  ///
  /// In en, this message translates to:
  /// **'Can use tools'**
  String get modelUsesTools;

  /// No description provided for @modelInputVideo.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get modelInputVideo;

  /// No description provided for @modelInputText.
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get modelInputText;

  /// No description provided for @modelAccepts.
  ///
  /// In en, this message translates to:
  /// **'Accepts: {kinds}'**
  String modelAccepts(String kinds);

  /// No description provided for @modelOutputLimit.
  ///
  /// In en, this message translates to:
  /// **'Output limit: {tokens} tokens'**
  String modelOutputLimit(String tokens);

  /// No description provided for @modelContextLimit.
  ///
  /// In en, this message translates to:
  /// **'Context limit: {tokens} tokens'**
  String modelContextLimit(String tokens);

  /// No description provided for @modelDetails.
  ///
  /// In en, this message translates to:
  /// **'Model details'**
  String get modelDetails;

  /// Tooltip and screen-reader label for opening the composer effort menu directly (#583)
  ///
  /// In en, this message translates to:
  /// **'Change effort: {variant}'**
  String liveSelectionChangeEffort(String variant);

  /// Display menu toggle label for showing the DeepSeek peak/off-peak indicator beside the composer model chip
  ///
  /// In en, this message translates to:
  /// **'DeepSeek peak hours'**
  String get settingsAppearanceDeepSeekPricingWindow;

  /// Tooltip and spoken description when DeepSeek is in the off-peak window
  ///
  /// In en, this message translates to:
  /// **'DeepSeek off-peak window. Fixed schedule: Mon–Fri 01:00–04:00 and 06:00–10:00 UTC are peak 2x; provider pricing may differ.'**
  String get composerDeepSeekOffPeakTooltip;

  /// Tooltip and spoken description when DeepSeek is in the 2x peak window
  ///
  /// In en, this message translates to:
  /// **'DeepSeek peak 2x window. Fixed schedule: Mon–Fri 01:00–04:00 and 06:00–10:00 UTC; provider pricing may differ.'**
  String get composerDeepSeekPeakTooltip;

  /// V2 message action bar (#539)
  ///
  /// In en, this message translates to:
  /// **'Quote'**
  String get messageQuote;

  /// Selection toolbar: quote the selection and start dictating after it (#621)
  ///
  /// In en, this message translates to:
  /// **'Quote and dictate'**
  String get messageQuoteSpeak;

  /// Settings > Behavior timeline width title
  ///
  /// In en, this message translates to:
  /// **'Timeline width'**
  String get settingsBehaviorTimelineWidth;

  /// Explains widening the timeline up to the full pane
  ///
  /// In en, this message translates to:
  /// **'Widen the conversation timeline from its default reading width up to the full available pane.'**
  String get settingsBehaviorTimelineWidthDescription;

  /// Timeline width option for the default reading width
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get settingsBehaviorTimelineWidthDefault;

  /// Submenu title in the session tab context menu for bulk close actions
  ///
  /// In en, this message translates to:
  /// **'Close tabs'**
  String get sessionTabCloseMenu;

  /// Bulk close action for unpinned tabs to the right of the anchor tab
  ///
  /// In en, this message translates to:
  /// **'Close tabs to the right'**
  String get sessionTabCloseToRight;

  /// Bulk close action for other unpinned tabs in the same project
  ///
  /// In en, this message translates to:
  /// **'Close others in project'**
  String get sessionTabCloseOthersInProject;

  /// Bulk close action for all other unpinned tabs
  ///
  /// In en, this message translates to:
  /// **'Close other tabs'**
  String get sessionTabCloseOthers;

  /// Snackbar message after closing multiple session tabs
  ///
  /// In en, this message translates to:
  /// **'{count} tabs closed'**
  String sessionTabsClosedMessage(int count);

  /// Kind name of the shell tabs in the sub-agent and shell capsule pop-in, shown in their tooltip and accessible label
  ///
  /// In en, this message translates to:
  /// **'Shells'**
  String get liveShellsTitle;

  /// Title of the dialog with details about a collapsed set of tool calls and thoughts, and tooltip of its time chip
  ///
  /// In en, this message translates to:
  /// **'Activity details'**
  String get activityDetailsTitle;

  /// Activity details row with the summed time of the model steps in the set
  ///
  /// In en, this message translates to:
  /// **'Total time: {duration}'**
  String activityDetailsTotalTime(String duration);

  /// Activity details row with the average token generation speed of the set
  ///
  /// In en, this message translates to:
  /// **'Average speed: {tps}'**
  String activityDetailsAverageSpeed(String tps);

  /// Activity details row with how many model steps the set holds
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 model step} other{{count} model steps}}'**
  String activityDetailsSteps(int count);

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal'**
  String get goalTitle;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Objective'**
  String get goalObjective;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'What must be true when it is done'**
  String get goalObjectiveHint;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'The agent keeps working, turn after turn, until the objective is met.'**
  String get goalAbout;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Too long, or a word the server reads as a command.'**
  String get goalRefused;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get goalStart;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get goalPause;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get goalResume;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get goalClear;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal active'**
  String get goalActive;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal paused'**
  String get goalPaused;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal blocked'**
  String get goalBlocked;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal stopped by a limit'**
  String get goalLimited;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal stopped'**
  String get goalStopped;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Goal met'**
  String get goalMet;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get goalReason;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Round {round} of {most}'**
  String goalRoundOf(int round, int most);

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Round {round}'**
  String goalRound(int round);

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'It can be changed once the server answers and nothing is being sent.'**
  String get goalReadOnly;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'The server did not accept this.'**
  String get goalNotTaken;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'The change could not be confirmed. Check the goal before trying again.'**
  String get goalUnconfirmed;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'Not possible right now. Try again in a moment.'**
  String get goalUnavailable;

  /// The conversation's goal (#641)
  ///
  /// In en, this message translates to:
  /// **'The server asks you to sign in again.'**
  String get goalAuthRequired;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Quick replies'**
  String get quickReplies;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'New reply'**
  String get quickRepliesNew;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Search replies'**
  String get quickRepliesSearch;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'No quick replies yet'**
  String get quickRepliesEmpty;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Quick replies could not be read on this device.'**
  String get quickRepliesUnreadable;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'The list is full. Delete a reply to add another.'**
  String get quickRepliesFull;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'The quick reply could not be saved.'**
  String get quickRepliesNotSaved;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Quick reply deleted'**
  String get quickReplyDeleted;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Text replaced'**
  String get quickReplyReplaced;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Edit quick reply'**
  String get quickReplyEdit;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Name (optional)'**
  String get quickReplyName;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get quickReplyText;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'At cursor'**
  String get quickReplyAtCursor;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Replace text'**
  String get quickReplyReplace;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'This project'**
  String get quickReplyThisProject;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Any project'**
  String get quickReplyAllProjects;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Send automatically'**
  String get quickReplySendsItself;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get quickReplyAdvanced;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Variant'**
  String get quickReplyVariant;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Keep current'**
  String get quickReplyKeepCurrent;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Switches agent or model'**
  String get quickReplySwitches;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Only inserts the text here'**
  String get quickReplyInsertsOnly;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Choose what to use here'**
  String get quickReplyMissingTitle;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'This server does not offer what this reply asks for. Your choice is remembered for this server.'**
  String get quickReplyMissingBody;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get quickReplyUse;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'The agent or model was not switched. The text stays in the field.'**
  String get quickReplySwitchFailed;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'Agents and models could not be read. The text stays in the field.'**
  String get quickReplySelectionUnavailable;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'The agent and model cannot change here, so the text was not sent.'**
  String get quickReplySelectionLocked;

  /// Quick replies (#620)
  ///
  /// In en, this message translates to:
  /// **'It cannot be sent right now. The text stays in the field.'**
  String get quickReplyNotSent;

  /// Earlier prompts (#676)
  ///
  /// In en, this message translates to:
  /// **'Earlier prompts'**
  String get earlierPrompts;

  /// No description provided for @myMessagesGone.
  ///
  /// In en, this message translates to:
  /// **'This message is no longer in the conversation.'**
  String get myMessagesGone;

  /// No description provided for @myMessagesEmpty.
  ///
  /// In en, this message translates to:
  /// **'You have not sent a message here yet.'**
  String get myMessagesEmpty;

  /// No description provided for @myMessagesPinned.
  ///
  /// In en, this message translates to:
  /// **'Your last message: {text}. Go to it'**
  String myMessagesPinned(String text);

  /// No description provided for @myMessages.
  ///
  /// In en, this message translates to:
  /// **'My messages'**
  String get myMessages;

  /// Earlier prompts (#676)
  ///
  /// In en, this message translates to:
  /// **'Only the messages loaded in this conversation are listed.'**
  String get earlierPromptsLoadedOnly;

  /// A ```svg block drawn in a message (#619)
  ///
  /// In en, this message translates to:
  /// **'SVG image'**
  String get svgImageLabel;

  /// Button on a code block: wrap the long lines of every code block
  ///
  /// In en, this message translates to:
  /// **'Wrap lines'**
  String get codeWrapLines;

  /// Button on a code block: stop wrapping the long lines of code blocks
  ///
  /// In en, this message translates to:
  /// **'Unwrap lines'**
  String get codeUnwrapLines;

  /// Spoken label of a reply the agent offered as a button (#635)
  ///
  /// In en, this message translates to:
  /// **'Send reply'**
  String get replySendLabel;

  /// Compact collapsed task list summary when nothing is in progress: completed count, total and the next pending task (#629)
  ///
  /// In en, this message translates to:
  /// **'{count}/{total} · Next: {content}'**
  String sessionTodoNextCompact(int count, int total, String content);

  /// Wide collapsed task list summary when nothing is in progress: completed count, total and the next pending task (#629)
  ///
  /// In en, this message translates to:
  /// **'Tasks {count}/{total} completed · Next: {content}'**
  String sessionTodoCompletedNext(int count, int total, String content);

  /// Tooltip of the grip that reorders a More actions menu row, which orders the pinned actions too (#612, #637)
  ///
  /// In en, this message translates to:
  /// **'Reorder actions'**
  String get chatAppBarReorderActions;

  /// Side questions answered outside the conversation (#617)
  ///
  /// In en, this message translates to:
  /// **'Ask a quick side question that stays out of the conversation'**
  String get chatSlashCommandBtw;

  /// Side questions answered outside the conversation (#617)
  ///
  /// In en, this message translates to:
  /// **'Side questions'**
  String get sideQuestionTitle;

  /// Side questions answered outside the conversation (#617)
  ///
  /// In en, this message translates to:
  /// **'Ask about this conversation'**
  String get sideQuestionHint;

  /// Side questions answered outside the conversation (#617)
  ///
  /// In en, this message translates to:
  /// **'No answer. Try again.'**
  String get sideQuestionFailed;

  /// Side questions answered outside the conversation (#617)
  ///
  /// In en, this message translates to:
  /// **'This server does not answer side questions.'**
  String get sideQuestionUnavailable;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'Voice input'**
  String get voiceInputTitle;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'Dictate on this device with a speech model that runs here'**
  String get voiceInputDescription;

  /// Shown instead of the download button on a phone without the memory the local speech model needs
  ///
  /// In en, this message translates to:
  /// **'This device does not have enough memory for the model.'**
  String get voiceInputLowMemory;

  /// Tab of Voice input settings with the recognizers the mic can use
  ///
  /// In en, this message translates to:
  /// **'Recognition'**
  String get voiceInputRecognition;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get voiceInputDownload;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get voiceInputRemove;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'Ready: the mic dictates with this model.'**
  String get voiceInputInstalled;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'Downloading… {percent}%'**
  String voiceInputDownloading(int percent);

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'The download failed or was stopped. Try again.'**
  String get voiceInputFailed;

  /// Settings > Voice input, the local speech model (#625)
  ///
  /// In en, this message translates to:
  /// **'No recorder found: install PipeWire (pw-record), PulseAudio (parecord) or ALSA (arecord).'**
  String get voiceInputNoRecorder;

  /// Settings > Voice input, after the download, while the archive unpacks (#625)
  ///
  /// In en, this message translates to:
  /// **'Unpacking the model…'**
  String get voiceInputUnpacking;

  /// Name of the platform's own speech recognizer, as a choice
  ///
  /// In en, this message translates to:
  /// **'System speech service'**
  String get voiceInputSystem;

  /// What the system speech service choice does
  ///
  /// In en, this message translates to:
  /// **'Your device’s own recognizer, which may use its own servers.'**
  String get voiceInputSystemInfo;

  /// Badge on the recommended speech model
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get voiceInputRecommended;

  /// Badge on the speech model with fewer errors
  ///
  /// In en, this message translates to:
  /// **'More accurate'**
  String get voiceInputMoreAccurate;

  /// What the live speech model does
  ///
  /// In en, this message translates to:
  /// **'Writes while you speak, in the language you pick.'**
  String get voiceInputLiveInfo;

  /// What the larger speech model does
  ///
  /// In en, this message translates to:
  /// **'Writes when you stop, in 25 European languages. Needs about 1.5 GB of memory.'**
  String get voiceInputStopInfo;

  /// Label of the picker for the language the user dictates in
  ///
  /// In en, this message translates to:
  /// **'Language you speak'**
  String get voiceInputLanguage;

  /// Shown under a chosen speech model that is not downloaded yet
  ///
  /// In en, this message translates to:
  /// **'Download it to use it with the mic.'**
  String get voiceInputDownloadFirst;

  /// State of a speech model that is on the device but not chosen
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get voiceInputDownloaded;

  /// Title of the list of replacements for dictated text
  ///
  /// In en, this message translates to:
  /// **'Dictionary'**
  String get voiceDictionaryTitle;

  /// What the dictation dictionary does
  ///
  /// In en, this message translates to:
  /// **'Replaces whole words or phrases the mic hears with what you want written, every time they come up.'**
  String get voiceDictionaryInfo;

  /// Label of the field for the word or phrase the recognizer hears
  ///
  /// In en, this message translates to:
  /// **'When it hears'**
  String get voiceDictionaryHeard;

  /// Label of the field for what is written instead
  ///
  /// In en, this message translates to:
  /// **'Write'**
  String get voiceDictionaryWritten;

  /// Button that adds a dictionary entry
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get voiceDictionaryAdd;

  /// Shown when a dictionary change could not be saved
  ///
  /// In en, this message translates to:
  /// **'The dictionary could not be saved.'**
  String get voiceDictionaryNotSaved;

  /// Above the composer, before a dictated message goes (#669)
  ///
  /// In en, this message translates to:
  /// **'Sending in {seconds} s'**
  String composerSendCountdown(int seconds);

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'Send words'**
  String get voiceSendWordsTitle;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'Words that send the message when you say them'**
  String get voiceSendWordsDescription;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'End what you dictate with one of these words and pause. The microphone stops, the word is left out, and the message goes after 3 seconds unless you cancel. It only works while the microphone is listening.'**
  String get voiceSendWordsInfo;

  /// Send words to pick from, at least 4 letters each, divided by |; the first is a rare one (#669)
  ///
  /// In en, this message translates to:
  /// **'over and out|over|roger that|send message'**
  String get voiceSendWordsSuggestions;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'Your own word or phrase'**
  String get voiceSendWordsOwn;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'Use at least 4 letters. A word as short as “OK” could send a message by accident.'**
  String get voiceSendWordsTooShort;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'“{word}” often ends an ordinary sentence. A rarer one, such as “{example}”, is safer.'**
  String voiceSendWordsCommon(String word, String example);

  /// Words that often end a sentence, at least 4 letters each, divided by | (#669)
  ///
  /// In en, this message translates to:
  /// **'send|send it|message|done|finished|ready|okay|alright|right|good|great|thanks|thank you|please|yeah|stop|enter|submit|that is it'**
  String get voiceSendWordsCommonList;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'The recognition you chose writes only after you stop the microphone, so the send word counts once you stop it.'**
  String get voiceSendWordsAfterStop;

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'For hands-free use, choose {model} in the Recognition tab: it hears the send word while you speak and listens through your pauses.'**
  String voiceSendWordsTryLive(String model);

  /// Send words (#669)
  ///
  /// In en, this message translates to:
  /// **'The send words could not be saved.'**
  String get voiceSendWordsNotSaved;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Online service'**
  String get voiceApiTitle;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Writes when you stop. Each recording is sent to the service you choose.'**
  String get voiceApiInfo;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Service'**
  String get voiceApiService;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Your own server (OpenAI-compatible)'**
  String get voiceApiCustom;

  /// Label of the field that describes how the voice should sound
  ///
  /// In en, this message translates to:
  /// **'Voice style'**
  String get readAloudStyle;

  /// Help under the voice style field
  ///
  /// In en, this message translates to:
  /// **'Describe the voice, or pick one. English works best.'**
  String get readAloudStyleHint;

  /// Hint shown when OpenRouter is the voice service
  ///
  /// In en, this message translates to:
  /// **'Free models may refuse until free providers are allowed in openrouter.ai/settings/privacy.'**
  String get voiceOpenRouterFree;

  /// Shown when a voice service's list of models could not be read
  ///
  /// In en, this message translates to:
  /// **'Could not load the models'**
  String get voiceModelsFailed;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'What you dictate is sent to {service}, under its terms. The key stays in this device’s secure storage.'**
  String voiceApiPrivacy(String service);

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Save a key to use it with the mic.'**
  String get voiceApiKeyFirst;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Enter the server address to use it with the mic.'**
  String get voiceApiAddressFirst;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Ready: the mic dictates with this service.'**
  String get voiceApiReady;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'The key could not be saved.'**
  String get voiceApiKeyNotSaved;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'The speech service refused the key'**
  String get voiceApiKeyRefused;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'The speech service refused the request: check the address and the model'**
  String get voiceApiRefused;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Too many requests to the speech service; try again later'**
  String get voiceApiRateLimited;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'The speech service is not working right now'**
  String get voiceApiDown;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'Could not reach the speech service'**
  String get voiceApiOffline;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'No words were heard'**
  String get voiceApiNothingHeard;

  /// Settings > Voice input, dictation through a speech-to-text service (#639)
  ///
  /// In en, this message translates to:
  /// **'The recording is too long for the speech service'**
  String get voiceApiTooLong;

  /// Label of the choice between a new SSH access and that of a saved server
  ///
  /// In en, this message translates to:
  /// **'SSH access'**
  String get sshAccess;

  /// Choice that shows the empty SSH fields
  ///
  /// In en, this message translates to:
  /// **'Enter a new one'**
  String get sshAccessNew;

  /// What using a saved server access means
  ///
  /// In en, this message translates to:
  /// **'Uses the address, user and sign-in saved for that server.'**
  String get sshAccessSaved;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get sshAddress;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get sshPort;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'User'**
  String get sshUser;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Private key'**
  String get sshPrivateKey;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Paste the whole key, from BEGIN to END'**
  String get sshPrivateKeyHint;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Key passphrase, if it has one'**
  String get sshPassphrase;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Required'**
  String get sshRequired;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Is this your server?'**
  String get sshConfirmTitle;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Compare this fingerprint with the server’s. You are asked only once.'**
  String get sshConfirmBody;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Yes, connect'**
  String get sshConfirm;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'This server’s identity changed, so nothing was sent. If you did not reinstall it, do not trust this connection.'**
  String get sshChanged;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'This key cannot be read, or its passphrase is wrong.'**
  String get sshKeyUnusable;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'The server answered, but the agent’s program was not found there.'**
  String get sshHarnessMissing;

  /// Approval choices by their reach (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Allow in this conversation'**
  String get livePermissionAllowSession;

  /// Approval choices by their reach (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Always allow this'**
  String get livePermissionAllowRule;

  /// Approval choices by their reach (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'Reject'**
  String get livePermissionReject;

  /// No description provided for @livePermissionAllowMode.
  ///
  /// In en, this message translates to:
  /// **'Allow and switch to {mode}'**
  String livePermissionAllowMode(String mode);

  /// No description provided for @livePlanApproveMode.
  ///
  /// In en, this message translates to:
  /// **'Approve and switch to {mode}'**
  String livePlanApproveMode(String mode);

  /// No description provided for @livePlanApproved.
  ///
  /// In en, this message translates to:
  /// **'Plan approved'**
  String get livePlanApproved;

  /// No description provided for @livePlanSentBack.
  ///
  /// In en, this message translates to:
  /// **'Plan sent back'**
  String get livePlanSentBack;

  /// No description provided for @livePlanProposed.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get livePlanProposed;

  /// Approval of a plan before the agent works on it
  ///
  /// In en, this message translates to:
  /// **'Plan waiting for your approval'**
  String get livePlanTitle;

  /// Approval of a plan before the agent works on it
  ///
  /// In en, this message translates to:
  /// **'Approve plan'**
  String get livePlanApprove;

  /// Approval of a plan before the agent works on it
  ///
  /// In en, this message translates to:
  /// **'Keep planning'**
  String get livePlanKeepPlanning;

  /// Approval of a plan before the agent works on it
  ///
  /// In en, this message translates to:
  /// **'What should change? (optional)'**
  String get livePlanNoteHint;

  /// Approval of a plan before the agent works on it
  ///
  /// In en, this message translates to:
  /// **'Read the plan'**
  String get livePlanRead;

  /// Approval of a plan before the agent works on it
  ///
  /// In en, this message translates to:
  /// **'The plan text did not arrive. You can still approve it or keep planning.'**
  String get livePlanMissing;

  /// The request card was cut or reads only part of the request
  ///
  /// In en, this message translates to:
  /// **'This may not be the whole request.'**
  String get livePermissionPartial;

  /// The request card replaced a credential
  ///
  /// In en, this message translates to:
  /// **'Parts shown as [redacted] are still part of what runs.'**
  String get livePermissionRedacted;

  /// Label of the paths, patterns or access a request names
  ///
  /// In en, this message translates to:
  /// **'Applies to'**
  String get livePermissionResources;

  /// After the name of a harness a browser cannot reach
  ///
  /// In en, this message translates to:
  /// **'not in the browser'**
  String get serversNotInBrowser;

  /// Adding a server over SSH (ADR-072)
  ///
  /// In en, this message translates to:
  /// **'This server is reached over SSH, which a browser cannot open. Use the app for Android, Linux, macOS or Windows.'**
  String get sshNotInBrowser;

  /// A harness over SSH is not signed in (ADR-073)
  ///
  /// In en, this message translates to:
  /// **'{harness} is not signed in on this server. Sign in there in a terminal, then try again.'**
  String sshHarnessSignedOut(String harness);

  /// A harness over SSH on an unsupported system (ADR-073)
  ///
  /// In en, this message translates to:
  /// **'CodeWalk cannot run {harness} on this server’s operating system.'**
  String sshUnsupportedServer(String harness);

  /// A harness over SSH would stop on disconnect (ADR-073)
  ///
  /// In en, this message translates to:
  /// **'This server would stop {harness} when you disconnect. Allow your user to stay signed in (lingering), then try again.'**
  String sshCannotDetach(String harness);

  /// Title of a session copied by Continue in a copy
  ///
  /// In en, this message translates to:
  /// **'{title} (copy)'**
  String sessionCopyTitle(String title);

  /// Title of the question before an undo that takes files and the conversation back
  ///
  /// In en, this message translates to:
  /// **'Undo from here?'**
  String get turnRewindBothTitle;

  /// Redo is the app's Redo action; it returns the conversation but not the files
  ///
  /// In en, this message translates to:
  /// **'Files changed by this message and later turns return to how they were before it, and that cannot be redone. The conversation goes back too: Redo brings it back until you send the next message.'**
  String get turnRewindBothMessage;

  /// Button that starts the undo
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get turnRewindBothConfirm;

  /// File-only undo confirmation
  ///
  /// In en, this message translates to:
  /// **'Restore files?'**
  String get turnRewindFilesTitle;

  /// File-only undo confirmation
  ///
  /// In en, this message translates to:
  /// **'Files changed by this message and later turns return to how they were before it. The conversation stays as it is.'**
  String get turnRewindFilesMessage;

  /// File-only undo confirmation
  ///
  /// In en, this message translates to:
  /// **'Restore files'**
  String get turnRewindFilesConfirm;

  /// Settings section of the system notifications (#309)
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get attentionTitle;

  /// What the Notifications section chooses
  ///
  /// In en, this message translates to:
  /// **'Choose when CodeWalk notifies you about a conversation.'**
  String get attentionDescription;

  /// Kind of notification: a permission or plan waits
  ///
  /// In en, this message translates to:
  /// **'Approval requests'**
  String get attentionKindApproval;

  /// Kind of notification: a question or form waits
  ///
  /// In en, this message translates to:
  /// **'Questions'**
  String get attentionKindQuestion;

  /// Kind of notification: a turn failed
  ///
  /// In en, this message translates to:
  /// **'Errors'**
  String get attentionKindFailed;

  /// Kind of notification: a turn ended
  ///
  /// In en, this message translates to:
  /// **'Finished answers'**
  String get attentionKindFinished;

  /// A kind of notification arrives with sound
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get attentionModeSound;

  /// A kind of notification arrives without sound
  ///
  /// In en, this message translates to:
  /// **'Silent'**
  String get attentionModeSilent;

  /// A kind of notification does not arrive
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get attentionModeOff;

  /// Button that asks for the permission to notify
  ///
  /// In en, this message translates to:
  /// **'Allow notifications'**
  String get attentionAllow;

  /// Shown while the permission was not asked for
  ///
  /// In en, this message translates to:
  /// **'CodeWalk needs your permission to notify you.'**
  String get attentionAllowInfo;

  /// Shown when the system blocks the notifications
  ///
  /// In en, this message translates to:
  /// **'The system settings block CodeWalk’s notifications.'**
  String get attentionDenied;

  /// Shown when the browser blocks the notifications
  ///
  /// In en, this message translates to:
  /// **'This browser blocks CodeWalk’s notifications. Allow them in its settings for this site.'**
  String get attentionDeniedBrowser;

  /// Opens the app's notification settings of the system
  ///
  /// In en, this message translates to:
  /// **'Open system settings'**
  String get attentionOpenSettings;

  /// Shown when the system has no notification service
  ///
  /// In en, this message translates to:
  /// **'This system has no notification service right now, so nothing can be shown.'**
  String get attentionUnavailable;

  /// Shown in a phone's browser, which cannot notify
  ///
  /// In en, this message translates to:
  /// **'A browser on a phone cannot show CodeWalk’s notifications. Use the Android app or a computer.'**
  String get attentionPhoneBrowser;

  /// Opens Android's settings, where each kind has its tone and vibration
  ///
  /// In en, this message translates to:
  /// **'Tones and vibration in Android settings'**
  String get attentionSoundsInSystem;

  /// When notifications arrive on Android
  ///
  /// In en, this message translates to:
  /// **'Notifications arrive only while CodeWalk is open. Android may pause it soon after you leave, and they stop until you return.'**
  String get attentionLimitAndroid;

  /// When notifications arrive on a computer
  ///
  /// In en, this message translates to:
  /// **'Notifications arrive while CodeWalk runs, also minimized.'**
  String get attentionLimitDesktop;

  /// When notifications arrive in a browser
  ///
  /// In en, this message translates to:
  /// **'Notifications arrive while a CodeWalk tab is open.'**
  String get attentionLimitBrowser;

  /// Which conversations notify
  ///
  /// In en, this message translates to:
  /// **'A conversation you have not opened here notifies only when its server reports it.'**
  String get attentionLimitReported;

  /// Text of a notification: a permission or plan waits
  ///
  /// In en, this message translates to:
  /// **'Needs your approval'**
  String get attentionNeedsApproval;

  /// Text of a notification: a question or form waits
  ///
  /// In en, this message translates to:
  /// **'Has a question for you'**
  String get attentionHasQuestion;

  /// Text of a notification: the turn failed
  ///
  /// In en, this message translates to:
  /// **'Stopped with an error'**
  String get attentionStoppedWithError;

  /// Text of a notification: the turn ended well
  ///
  /// In en, this message translates to:
  /// **'Finished'**
  String get attentionFinished;

  /// Text of a notification: the turn ended and the server did not say how
  ///
  /// In en, this message translates to:
  /// **'Turn ended'**
  String get attentionTurnEnded;

  /// Name of the action a tap on a notification runs
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get attentionOpen;

  /// Setting that keeps titles and text out of notifications (#700)
  ///
  /// In en, this message translates to:
  /// **'Hide content'**
  String get attentionHideContent;

  /// What Hide content does, and that a lock screen follows the system without it
  ///
  /// In en, this message translates to:
  /// **'Notifications show only “CodeWalk” and what happened, without titles or text. With this off, the system decides what a lock screen shows.'**
  String get attentionHideContentDescription;

  /// Text of a notification: what happened, then the command, question, error or answer
  ///
  /// In en, this message translates to:
  /// **'{said}: {detail}'**
  String attentionWithDetail(String said, String detail);

  /// Whole text of a notification with hidden content: approval
  ///
  /// In en, this message translates to:
  /// **'A conversation needs your approval'**
  String get attentionHiddenApproval;

  /// Whole text of a notification with hidden content: question
  ///
  /// In en, this message translates to:
  /// **'A conversation has a question for you'**
  String get attentionHiddenQuestion;

  /// Whole text of a notification with hidden content: error
  ///
  /// In en, this message translates to:
  /// **'A conversation stopped with an error'**
  String get attentionHiddenFailed;

  /// Whole text of a notification with hidden content: finished
  ///
  /// In en, this message translates to:
  /// **'A conversation finished'**
  String get attentionHiddenFinished;

  /// Whole text of a notification with hidden content: the server did not say how the turn ended
  ///
  /// In en, this message translates to:
  /// **'A conversation’s turn ended'**
  String get attentionHiddenEnded;

  /// No description provided for @attentionActionAllow.
  ///
  /// In en, this message translates to:
  /// **'Allow once'**
  String get attentionActionAllow;

  /// No description provided for @attentionActionRefuse.
  ///
  /// In en, this message translates to:
  /// **'Refuse'**
  String get attentionActionRefuse;

  /// No description provided for @attentionActionReply.
  ///
  /// In en, this message translates to:
  /// **'Reply'**
  String get attentionActionReply;

  /// No description provided for @attentionAnswerSettled.
  ///
  /// In en, this message translates to:
  /// **'This was already answered.'**
  String get attentionAnswerSettled;

  /// No description provided for @attentionAnswerChanged.
  ///
  /// In en, this message translates to:
  /// **'The request changed, so nothing was sent. Answer it here.'**
  String get attentionAnswerChanged;

  /// No description provided for @attentionAnswerFailed.
  ///
  /// In en, this message translates to:
  /// **'The answer was not sent. Answer it here.'**
  String get attentionAnswerFailed;

  /// No description provided for @attentionAnswerUnconfirmed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t confirm the answer. Check it here.'**
  String get attentionAnswerUnconfirmed;

  /// No description provided for @attentionAnswerCopied.
  ///
  /// In en, this message translates to:
  /// **'The answer was not sent. Your text was copied.'**
  String get attentionAnswerCopied;

  /// No description provided for @attentionAnswerOpen.
  ///
  /// In en, this message translates to:
  /// **'Not sent. Open CodeWalk to answer.'**
  String get attentionAnswerOpen;

  /// Menu entry that silences one conversation's notifications on this device (#701)
  ///
  /// In en, this message translates to:
  /// **'Mute notifications'**
  String get sessionMuteNotifications;

  /// Menu entry that lets one conversation notify again
  ///
  /// In en, this message translates to:
  /// **'Unmute notifications'**
  String get sessionUnmuteNotifications;

  /// Spoken name of the icon of a muted conversation
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get sessionMutedMark;

  /// Shown when the choice to mute could not be saved
  ///
  /// In en, this message translates to:
  /// **'The choice could not be saved, so nothing changed.'**
  String get sessionMuteNotSaved;

  /// A list the server keeps cannot be read: it has no such route (#680)
  ///
  /// In en, this message translates to:
  /// **'This server does not offer this.'**
  String get manageUnsupported;

  /// The server refuses to list something it keeps for this project
  ///
  /// In en, this message translates to:
  /// **'The server does not allow this for this project.'**
  String get manageNotAllowed;

  /// The project's folder is gone from the server
  ///
  /// In en, this message translates to:
  /// **'The project’s folder was not found on the server.'**
  String get manageFolderMissing;

  /// Reading a list the server keeps took too long
  ///
  /// In en, this message translates to:
  /// **'The server took too long to answer.'**
  String get manageTimeout;

  /// The server cannot answer now
  ///
  /// In en, this message translates to:
  /// **'The server cannot answer right now.'**
  String get manageUnavailable;

  /// The answer of the server has an unknown shape
  ///
  /// In en, this message translates to:
  /// **'The server’s answer could not be read.'**
  String get manageUnreadable;

  /// The server refused an action on the named row; its own words may follow
  ///
  /// In en, this message translates to:
  /// **'“{name}”: the server refused this.'**
  String manageRefused(String name);

  /// The answer to an action on the named row was lost
  ///
  /// In en, this message translates to:
  /// **'“{name}”: it is not known whether the server got this. Check its state before trying again.'**
  String manageUncertain(String name);

  /// An action on the named row never left the device
  ///
  /// In en, this message translates to:
  /// **'“{name}”: this was not sent to the server.'**
  String manageNotSent(String name);

  /// The row an action was for is no longer in the list; who removed it is unknown
  ///
  /// In en, this message translates to:
  /// **'“{name}” is no longer listed.'**
  String manageGone(String name);

  /// Menu entry and title: the approvals saved for a project (#680)
  ///
  /// In en, this message translates to:
  /// **'Always allowed'**
  String get manageApprovalsTitle;

  /// Above the saved approvals: what they do and that all of them are listed
  ///
  /// In en, this message translates to:
  /// **'What matches a rule here runs without asking, in every conversation of the project. All saved rules are listed, whoever created them.'**
  String get manageApprovalsNote;

  /// No approval is saved for the project
  ///
  /// In en, this message translates to:
  /// **'This project has no saved rules. What is always allowed for the project appears here.'**
  String get manageApprovalsEmpty;

  /// A saved approval whose pattern is only *
  ///
  /// In en, this message translates to:
  /// **'Anything (*)'**
  String get manageApprovalsAnything;

  /// When an approval was saved; moment is a time or a date and time
  ///
  /// In en, this message translates to:
  /// **'Saved {moment}'**
  String manageApprovalsSaved(String moment);

  /// The saved approval also applies outside the project's folder
  ///
  /// In en, this message translates to:
  /// **'Also applies to other folders without a repository'**
  String get manageApprovalsShared;

  /// Button that removes a saved approval
  ///
  /// In en, this message translates to:
  /// **'Stop allowing'**
  String get manageApprovalsStop;

  /// Question before removing a saved approval
  ///
  /// In en, this message translates to:
  /// **'Stop allowing this?'**
  String get manageApprovalsStopTitle;

  /// What removing a saved approval does and does not do; Auto-approve is the app's mode of that name
  ///
  /// In en, this message translates to:
  /// **'This saved rule of {project} is removed and stops allowing it in every conversation of the project. The server then follows its own configuration: another rule or Auto-approve may still allow it.'**
  String manageApprovalsStopBody(String project);

  /// Menu entry and title: what the server runs by itself (#697)
  ///
  /// In en, this message translates to:
  /// **'Automations'**
  String get manageAutomationsTitle;

  /// Above the automations of the whole server
  ///
  /// In en, this message translates to:
  /// **'Everything scheduled on this server, by project. Projects where the server has automations turned off are not listed.'**
  String get manageAutomationsNote;

  /// The server lists no automation
  ///
  /// In en, this message translates to:
  /// **'Nothing is scheduled on this server. Projects where it has automations turned off are not listed.'**
  String get manageAutomationsEmpty;

  /// The server's configuration turns automations off for the project it was opened from
  ///
  /// In en, this message translates to:
  /// **'The server has automations turned off for {project}, and lists none of another project.'**
  String manageAutomationsOff(String project);

  /// Kind of an automation: a message to a conversation
  ///
  /// In en, this message translates to:
  /// **'Prompt'**
  String get manageAutomationPrompt;

  /// Kind of an automation: code that calls tools
  ///
  /// In en, this message translates to:
  /// **'Program'**
  String get manageAutomationProgram;

  /// When an active automation runs next
  ///
  /// In en, this message translates to:
  /// **'Next run {moment}'**
  String manageAutomationNext(String moment);

  /// State of an automation
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get manageAutomationPaused;

  /// State of an automation that will not run again
  ///
  /// In en, this message translates to:
  /// **'Finished'**
  String get manageAutomationFinished;

  /// When an automation last ran; how it went follows after a dot
  ///
  /// In en, this message translates to:
  /// **'Last run {moment}'**
  String manageAutomationLast(String moment);

  /// An automation that never ran
  ///
  /// In en, this message translates to:
  /// **'Has not run yet'**
  String get manageAutomationNeverRan;

  /// How the last run went: normally
  ///
  /// In en, this message translates to:
  /// **'ran'**
  String get manageAutomationRan;

  /// How the last run went: later than scheduled
  ///
  /// In en, this message translates to:
  /// **'ran late'**
  String get manageAutomationRanLate;

  /// How the last run went: skipped by the server
  ///
  /// In en, this message translates to:
  /// **'skipped'**
  String get manageAutomationSkipped;

  /// The last run did not happen: automations were turned off
  ///
  /// In en, this message translates to:
  /// **'automations were off'**
  String get manageAutomationWereOff;

  /// How the last run went: with an error
  ///
  /// In en, this message translates to:
  /// **'failed'**
  String get manageAutomationFailed;

  /// The automation passed its end date
  ///
  /// In en, this message translates to:
  /// **'expired'**
  String get manageAutomationExpired;

  /// Schedule: one time only
  ///
  /// In en, this message translates to:
  /// **'Once: {moment}'**
  String manageAutomationOnce(String moment);

  /// Schedule: an interval in minutes
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Every minute} other{Every {count} minutes}}'**
  String manageAutomationEveryMinutes(int count);

  /// Schedule: an interval in hours
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Every hour} other{Every {count} hours}}'**
  String manageAutomationEveryHours(int count);

  /// Schedule: an interval in days
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Every day} other{Every {count} days}}'**
  String manageAutomationEveryDays(int count);

  /// Schedule: an interval as the server wrote it, such as 90 seconds
  ///
  /// In en, this message translates to:
  /// **'Every {interval}'**
  String manageAutomationEvery(String interval);

  /// Schedule: a time of every day; its time zone may follow
  ///
  /// In en, this message translates to:
  /// **'Every day at {time}'**
  String manageAutomationDaily(String time);

  /// Schedule: a time from Monday to Friday; its time zone may follow
  ///
  /// In en, this message translates to:
  /// **'Monday to Friday at {time}'**
  String manageAutomationWeekdays(String time);

  /// Schedule: a time of one day of each month; its time zone may follow
  ///
  /// In en, this message translates to:
  /// **'Day {day} of each month at {time}'**
  String manageAutomationMonthly(int day, String time);

  /// Schedule: when an MCP server sends an event
  ///
  /// In en, this message translates to:
  /// **'When {server} sends {event}'**
  String manageAutomationOnEvent(String server, String event);

  /// Button that starts one run of an automation now
  ///
  /// In en, this message translates to:
  /// **'Run now'**
  String get manageAutomationRun;

  /// Button that opens the conversation an automation writes to
  ///
  /// In en, this message translates to:
  /// **'Open conversation'**
  String get manageAutomationOpen;

  /// Beside Run now of a program: its run ends with the connection
  ///
  /// In en, this message translates to:
  /// **'This program runs only while CodeWalk stays open and connected: closing the app or losing the connection stops it.'**
  String get manageAutomationHeld;

  /// Question before deleting an automation
  ///
  /// In en, this message translates to:
  /// **'Delete this automation?'**
  String get manageAutomationDeleteTitle;

  /// What deleting the named automation does
  ///
  /// In en, this message translates to:
  /// **'“{name}” is deleted from the server. A run in progress may be stopped. This cannot be undone.'**
  String manageAutomationDeleteBody(String name);

  /// Question before resuming a one-time automation that is overdue
  ///
  /// In en, this message translates to:
  /// **'Resume and run now?'**
  String get manageAutomationResumeTitle;

  /// Resuming the named automation runs it at once
  ///
  /// In en, this message translates to:
  /// **'The time of “{name}” passed while it was paused, so it runs as soon as it resumes.'**
  String manageAutomationResumeBody(String name);

  /// Menu entry and title: the MCP servers of a project (#698)
  ///
  /// In en, this message translates to:
  /// **'MCP servers'**
  String get manageMcpTitle;

  /// Above the MCP servers; the server that restarts is the one CodeWalk connects to
  ///
  /// In en, this message translates to:
  /// **'Connect and Disconnect last until the server restarts and do not change its configuration.'**
  String get manageMcpNote;

  /// Above the MCP servers, on a server that keeps the choice for the project
  ///
  /// In en, this message translates to:
  /// **'Connect and Disconnect are kept for this project. A running conversation follows them the next time it starts.'**
  String get manageMcpKeptNote;

  /// The project has no MCP server
  ///
  /// In en, this message translates to:
  /// **'No MCP server is configured for this project.'**
  String get manageMcpEmpty;

  /// State of an MCP server
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get manageMcpConnected;

  /// State of an MCP server that is connecting
  ///
  /// In en, this message translates to:
  /// **'Starting'**
  String get manageMcpStarting;

  /// State of an MCP server that is turned off
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get manageMcpOff;

  /// State of an MCP server that could not connect
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get manageMcpFailed;

  /// State of an MCP server that waits for a sign-in
  ///
  /// In en, this message translates to:
  /// **'Needs sign-in'**
  String get manageMcpNeedsSignIn;

  /// Button that connects an MCP server
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get manageMcpConnect;

  /// Button that disconnects an MCP server
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get manageMcpDisconnect;

  /// Button that signs in to an MCP server
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get manageMcpSignIn;

  /// Button that removes the sign-in of an MCP server
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get manageMcpSignOut;

  /// The app cannot sign in to this MCP server
  ///
  /// In en, this message translates to:
  /// **'Sign in to this one on the server’s computer.'**
  String get manageMcpElsewhere;

  /// Question before signing out of the named MCP server
  ///
  /// In en, this message translates to:
  /// **'Sign out of {name}?'**
  String manageMcpSignOutTitle(String name);

  /// What signing out of an MCP server reaches
  ///
  /// In en, this message translates to:
  /// **'It is signed out in every project of this server, together with anything else that uses the same sign-in.'**
  String get manageMcpSignOutBody;

  /// Names of what else uses the same sign-in
  ///
  /// In en, this message translates to:
  /// **'Known to use it too: {names}'**
  String manageMcpSharedWith(String names);

  /// Before signing out: the app could not sign in again
  ///
  /// In en, this message translates to:
  /// **'Signing in again needs the server’s computer.'**
  String get manageMcpBackElsewhere;

  /// Title of the sign-in of the named MCP server
  ///
  /// In en, this message translates to:
  /// **'Sign in to {name}'**
  String manageMcpSignInTitle(String name);

  /// The site the browser will open for the sign-in
  ///
  /// In en, this message translates to:
  /// **'The browser opens {site}.'**
  String manageMcpOpens(String site);

  /// What to do when the browser ends at an address it cannot load
  ///
  /// In en, this message translates to:
  /// **'If the last page does not load, copy its address from the browser, come back and paste it here. It goes once to this server and is not kept.'**
  String get manageMcpReturn;

  /// Before opening the browser: the sign-in cannot be finished from another device
  ///
  /// In en, this message translates to:
  /// **'Only a browser on the server’s computer can finish this sign-in.'**
  String get manageMcpHereOnly;

  /// Field for the address the browser ended at
  ///
  /// In en, this message translates to:
  /// **'Address of the last page'**
  String get manageMcpAddress;

  /// The address given is of something else; nothing was sent
  ///
  /// In en, this message translates to:
  /// **'This is not the address of this sign-in. Copy the whole address of the last page.'**
  String get manageMcpAddressWrong;

  /// The server refused the address given
  ///
  /// In en, this message translates to:
  /// **'The server did not take this address. Copy it again from the browser.'**
  String get manageMcpAddressRefused;

  /// Button that opens the sign-in page
  ///
  /// In en, this message translates to:
  /// **'Open browser'**
  String get manageMcpOpenBrowser;

  /// The server finishes the sign-in
  ///
  /// In en, this message translates to:
  /// **'Finishing the sign-in…'**
  String get manageMcpFinishing;

  /// The server did not begin the sign-in; its own words may follow
  ///
  /// In en, this message translates to:
  /// **'The sign-in could not begin.'**
  String get manageMcpNotBegun;

  /// The answer to the start of a sign-in was lost
  ///
  /// In en, this message translates to:
  /// **'It is not known whether the sign-in began. Wait a few minutes before trying again.'**
  String get manageMcpBeginUnknown;

  /// The server stopped waiting for the sign-in
  ///
  /// In en, this message translates to:
  /// **'The time to sign in ran out. Try again.'**
  String get manageMcpExpired;

  /// The sign-in ended without an account
  ///
  /// In en, this message translates to:
  /// **'The sign-in did not finish. Check the state in the list and try again.'**
  String get manageMcpSignInFailed;

  /// Setting for notifications while the app is closed
  ///
  /// In en, this message translates to:
  /// **'Notifications while CodeWalk is closed'**
  String get pushTitle;

  /// What it needs
  ///
  /// In en, this message translates to:
  /// **'Another app you choose, such as ntfy, brings them from your server, encrypted on the way. Experimental on the server too.'**
  String get pushDescription;

  /// A server that notifies
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get pushOn;

  /// A server that notifies, with the time of its last message
  ///
  /// In en, this message translates to:
  /// **'On. Last message: {time}'**
  String pushLastAt(String time);

  /// A server being checked
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get pushWorking;

  /// A server that paused them
  ///
  /// In en, this message translates to:
  /// **'Paused on the server'**
  String get pushPaused;

  /// A server that refused the credentials
  ///
  /// In en, this message translates to:
  /// **'Sign in to this server again'**
  String get pushNeedsSignIn;

  /// A server too old for them
  ///
  /// In en, this message translates to:
  /// **'This server version can\'\'t send them'**
  String get pushUnsupported;

  /// A server that did not answer
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t reach the server. CodeWalk tries again when you return.'**
  String get pushUnreachable;

  /// No receiving app is installed
  ///
  /// In en, this message translates to:
  /// **'No app to receive them. Install one, such as ntfy, then turn this on again.'**
  String get pushNoDistributor;

  /// The receiving app supports only another kind
  ///
  /// In en, this message translates to:
  /// **'The receiving app doesn\'\'t carry this kind of notification'**
  String get pushUnfit;

  /// The test message did not come back
  ///
  /// In en, this message translates to:
  /// **'The receiving app didn\'\'t deliver a test message'**
  String get pushTestFailed;

  /// The server said no
  ///
  /// In en, this message translates to:
  /// **'The server refused to register this phone'**
  String get pushRefused;

  /// No saved server supports them
  ///
  /// In en, this message translates to:
  /// **'None of your servers can send them'**
  String get pushNone;

  /// Link to a list of receiving apps
  ///
  /// In en, this message translates to:
  /// **'Apps that can receive them'**
  String get pushApps;

  /// When notifications arrive with this setting on
  ///
  /// In en, this message translates to:
  /// **'With CodeWalk closed, they come only from the servers listed in Experimental, and may be late or never arrive.'**
  String get pushLimitAndroid;

  /// Sent to the user's agent, in the user's voice; every placeholder is a literal
  ///
  /// In en, this message translates to:
  /// **'Add the CodeWalk instructions to my global agent instructions, or update them if they are already there.\n\n1. Find the instructions file that you load in every project ({agents}, {claude}, {gemini} or your own equivalent), not one of a single project. If there is none, create it. If it is a link, edit the file it points to.\n2. Download {url} word for word, for example with curl. If the download fails, or does not start with the {begin} comment and end with the {end} comment, change nothing and tell me.\n3. If my file already has those two comments, once each, compare what goes from the first through the second with the download. If they are identical, change nothing and tell me so; otherwise replace all of it with the download. If my file has only one of them or repeats them, ask me first.\n4. If it has an older section titled \"{section}\" without the comments, replace only the text that came from CodeWalk, which ends at \"{ending}\", and keep every line I added. If you are not sure where it ends, ask me first.\n5. Otherwise add the download at the end.\n6. Change nothing else. Compare the block you wrote with the download, and check that nothing outside it changed. Then tell me which file you changed and what is different.'**
  String agentRulesRequest(
    String agents,
    String claude,
    String gemini,
    String url,
    String begin,
    String end,
    String section,
    String ending,
  );

  /// Added to agentRulesRequest when the app itself sends it; the marker is a literal
  ///
  /// In en, this message translates to:
  /// **'Once my file holds the block exactly as downloaded, whether you wrote it now or it was already identical, end your last reply with this line alone, as plain text: {marker}\nIf anything failed, or you have a question for me, don\'\'t write that line.'**
  String agentRulesReport(String marker);

  /// The invite to teach the agent about CodeWalk: Invite
  ///
  /// In en, this message translates to:
  /// **'CodeWalk works much better when your agent knows it.'**
  String get agentRulesInvite;

  /// The invite to teach the agent about CodeWalk: Install
  ///
  /// In en, this message translates to:
  /// **'Install'**
  String get agentRulesInstall;

  /// The invite to teach the agent about CodeWalk: UpdateInvite
  ///
  /// In en, this message translates to:
  /// **'Make the most of what\'\'s new.'**
  String get agentRulesUpdateInvite;

  /// The invite to teach the agent about CodeWalk: Update
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get agentRulesUpdate;

  /// The invite to teach the agent about CodeWalk: Always
  ///
  /// In en, this message translates to:
  /// **'Always update'**
  String get agentRulesAlways;

  /// The invite to teach the agent about CodeWalk: Model
  ///
  /// In en, this message translates to:
  /// **'Uses {model}.'**
  String agentRulesModel(String model);

  /// The invite to teach the agent about CodeWalk: DefaultModel
  ///
  /// In en, this message translates to:
  /// **'Uses this server\'\'s default model, {model}, which may have a cost.'**
  String agentRulesDefaultModel(String model);

  /// The invite to teach the agent about CodeWalk: Already
  ///
  /// In en, this message translates to:
  /// **'If your agent already has the rules, it just updates them.'**
  String get agentRulesAlready;

  /// The invite to teach the agent about CodeWalk: Running
  ///
  /// In en, this message translates to:
  /// **'Teaching your agent about CodeWalk…'**
  String get agentRulesRunning;

  /// The invite to teach the agent about CodeWalk: NeedsAnswer
  ///
  /// In en, this message translates to:
  /// **'Your agent needs an answer from you.'**
  String get agentRulesNeedsAnswer;

  /// The invite to teach the agent about CodeWalk: Done
  ///
  /// In en, this message translates to:
  /// **'Your agent says it now knows CodeWalk.'**
  String get agentRulesDone;

  /// The invite to teach the agent about CodeWalk: Failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t send the request to your agent.'**
  String get agentRulesFailed;

  /// The invite to teach the agent about CodeWalk: Unknown
  ///
  /// In en, this message translates to:
  /// **'Your agent didn\'\'t confirm that it finished. Check the conversation.'**
  String get agentRulesUnknown;

  /// The invite to teach the agent about CodeWalk: View
  ///
  /// In en, this message translates to:
  /// **'View conversation'**
  String get agentRulesView;

  /// The invite to teach the agent about CodeWalk: AlwaysTitle
  ///
  /// In en, this message translates to:
  /// **'Always update the rules'**
  String get agentRulesAlwaysTitle;

  /// The invite to teach the agent about CodeWalk: AlwaysDescription
  ///
  /// In en, this message translates to:
  /// **'When CodeWalk brings new rules, your agent on {server} gets them without asking you.'**
  String agentRulesAlwaysDescription(String server);

  /// Settings > About: the card that asks the agent to write the CodeWalk rules in its own instructions file
  ///
  /// In en, this message translates to:
  /// **'Teach your agent about CodeWalk'**
  String get agentInstructionsTitle;

  /// What the request does
  ///
  /// In en, this message translates to:
  /// **'Its instructions file then says how to use diagrams, file links, reply buttons and more. Send the request again later to update it.'**
  String get agentInstructionsDescription;

  /// Writes the request in a new conversation without sending it
  ///
  /// In en, this message translates to:
  /// **'Write request'**
  String get agentInstructionsWrite;

  /// Copies the request
  ///
  /// In en, this message translates to:
  /// **'Copy request'**
  String get agentInstructionsCopy;

  /// Dictionary sync between the user's devices: Title
  ///
  /// In en, this message translates to:
  /// **'Sync with my devices'**
  String get voiceDictionarySyncTitle;

  /// Dictionary sync between the user's devices: Description
  ///
  /// In en, this message translates to:
  /// **'Keeps your words at kv.helio.me, a public service. Anyone with the key can read and change them.'**
  String get voiceDictionarySyncDescription;

  /// Dictionary sync between the user's devices: Key
  ///
  /// In en, this message translates to:
  /// **'Key'**
  String get voiceDictionarySyncKey;

  /// Dictionary sync between the user's devices: Help
  ///
  /// In en, this message translates to:
  /// **'On your other device, choose Use another key and paste this one.'**
  String get voiceDictionarySyncHelp;

  /// Dictionary sync between the user's devices: UseKey
  ///
  /// In en, this message translates to:
  /// **'Use another key'**
  String get voiceDictionarySyncUseKey;

  /// Dictionary sync between the user's devices: Hint
  ///
  /// In en, this message translates to:
  /// **'Leave it empty for a new random key'**
  String get voiceDictionarySyncHint;

  /// Dictionary sync between the user's devices: Invalid
  ///
  /// In en, this message translates to:
  /// **'Use 1 to 100 letters, numbers, hyphens or underscores.'**
  String get voiceDictionarySyncInvalid;

  /// Dictionary sync between the user's devices: Now
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get voiceDictionarySyncNow;

  /// Dictionary sync between the user's devices: Working
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get voiceDictionarySyncWorking;

  /// Dictionary sync between the user's devices: Done
  ///
  /// In en, this message translates to:
  /// **'Synced at {time}'**
  String voiceDictionarySyncDone(String time);

  /// Dictionary sync between the user's devices: Failed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t sync. CodeWalk tries again when it opens or a word changes.'**
  String get voiceDictionarySyncFailed;

  /// Dictionary sync between the user's devices: Foreign
  ///
  /// In en, this message translates to:
  /// **'This key holds something that isn\'\'t a CodeWalk dictionary. Use another key.'**
  String get voiceDictionarySyncForeign;

  /// Dictionary sync between the user's devices: Full
  ///
  /// In en, this message translates to:
  /// **'Together, your devices have more than {count} words. Remove some and sync again.'**
  String voiceDictionarySyncFull(int count);

  /// Dictionary sync between the user's devices: Delete
  ///
  /// In en, this message translates to:
  /// **'Delete online copy'**
  String get voiceDictionarySyncDelete;

  /// Dictionary sync between the user's devices: DeleteBody
  ///
  /// In en, this message translates to:
  /// **'This also turns sync off here. The words on this device stay. Another device that still uses this key puts its copy back.'**
  String get voiceDictionarySyncDeleteBody;

  /// Dictionary sync between the user's devices: DeleteFailed
  ///
  /// In en, this message translates to:
  /// **'Couldn\'\'t delete the online copy.'**
  String get voiceDictionarySyncDeleteFailed;

  /// Dictionary sync: what choosing another key does
  ///
  /// In en, this message translates to:
  /// **'Your words join the ones already kept with that key. The online copy of the current key stays until you delete it.'**
  String get voiceDictionarySyncJoins;

  /// Display menu toggle label for showing website favicons beside external links
  ///
  /// In en, this message translates to:
  /// **'Link favicons'**
  String get settingsAppearanceLinkFavicons;

  /// Light timeline note when the instructions the agent follows changed; sources are file or setting names
  ///
  /// In en, this message translates to:
  /// **'Instructions updated: {sources}'**
  String noticeInstructionsUpdated(String sources);

  /// Light timeline note when the agent went on with its work after its server restarted
  ///
  /// In en, this message translates to:
  /// **'Continued after the server restarted'**
  String get noticeResumed;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Parse SSH key'**
  String get diagnosticsSshKeyParse;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'SSH TCP connect'**
  String get diagnosticsSshConnect;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'SSH handshake and sign-in'**
  String get diagnosticsSshHandshake;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'SSH connection pool'**
  String get diagnosticsSshPool;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Open SSH channel'**
  String get diagnosticsSshChannelOpen;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Run SSH command'**
  String get diagnosticsSshExec;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'SSH connection dropped'**
  String get diagnosticsSshDrop;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Probe server'**
  String get diagnosticsServerProbe;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Switch session'**
  String get diagnosticsSessionSwitch;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Switch project'**
  String get diagnosticsProjectSwitch;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Resume app'**
  String get diagnosticsAppResume;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'UI stall'**
  String get diagnosticsUiStall;

  /// V2 finite diagnostics and archive UI
  ///
  /// In en, this message translates to:
  /// **'Update app'**
  String get diagnosticsAppUpdate;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'This computer'**
  String get hostsThisComputer;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'Only on this computer.'**
  String get hostsMethodLocalHint;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'Also from your phone.'**
  String get hostsMethodRemoteHint;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness} on this computer is already in your servers.'**
  String hostsLocalAdded(String harness);

  /// Shown when adding a harness whose project hooks run without asking (#643)
  ///
  /// In en, this message translates to:
  /// **'Commands a project sets as hooks run on that computer without asking you.'**
  String get hostsProjectHooks;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'installed'**
  String get hostsLocalInstalled;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness} was not found on this computer.'**
  String hostsLocalMissing(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness} is not signed in on this computer. Open it in a terminal, sign in, then check again.'**
  String hostsLocalSignedOut(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness} is running on this computer but did not answer.'**
  String hostsLocalNoAnswer(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness} is not running. It starts when you open this server or check the connection.'**
  String hostsLocalStopped(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness}’s background service is turned off in its own settings, so CodeWalk does not start it.'**
  String hostsLocalDisabled(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'{harness} could not start on this computer.'**
  String hostsLocalStartFailed(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'To install {harness}, run:'**
  String hostsInstallHarness(String harness);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'Update {harness} to {version} or newer:'**
  String hostsUpdateHarness(String harness, String version);

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get hostsCheckAgain;

  /// No description provided for @hostsLocalSetupFound.
  ///
  /// In en, this message translates to:
  /// **'Agent found. Save to check the connection.'**
  String get hostsLocalSetupFound;

  /// Installing a harness on this computer (#765)
  ///
  /// In en, this message translates to:
  /// **'Install {harness}'**
  String hostsInstallTitle(String harness);

  /// No description provided for @hostsInstallComputer.
  ///
  /// In en, this message translates to:
  /// **'Computer'**
  String get hostsInstallComputer;

  /// No description provided for @hostsInstallVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get hostsInstallVersion;

  /// No description provided for @hostsInstallSize.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get hostsInstallSize;

  /// No description provided for @hostsInstallDestination.
  ///
  /// In en, this message translates to:
  /// **'Program file'**
  String get hostsInstallDestination;

  /// Installing a harness on this computer (#765)
  ///
  /// In en, this message translates to:
  /// **'CodeWalk downloads this file, checks it and creates only this program. It does not start {harness} or change your terminal settings.'**
  String hostsInstallEffects(String harness);

  /// Installing a harness on this computer (#765)
  ///
  /// In en, this message translates to:
  /// **'{harness} {version} was installed.'**
  String hostsInstallDone(String harness, String version);

  /// Installing a harness on this computer (#765)
  ///
  /// In en, this message translates to:
  /// **'To use {harness} in a terminal too, add this line to the startup file of your shell:'**
  String hostsInstallPath(String harness);

  /// Installing a harness on this computer (#765)
  ///
  /// In en, this message translates to:
  /// **'{harness} or something of an earlier installation is already on this computer, or another installation is running. Nothing was changed.'**
  String hostsInstallNotFresh(String harness);

  /// Installing a harness on this computer (#765)
  ///
  /// In en, this message translates to:
  /// **'CodeWalk could not confirm that {harness} runs on this computer. Nothing was installed.'**
  String hostsInstallUnsupported(String harness);

  /// No description provided for @hostsInstallIntegrity.
  ///
  /// In en, this message translates to:
  /// **'The downloaded file is not the expected one. Nothing was installed.'**
  String get hostsInstallIntegrity;

  /// No description provided for @hostsInstallStorage.
  ///
  /// In en, this message translates to:
  /// **'Could not write to this computer. Check the free space and the folder permissions.'**
  String get hostsInstallStorage;

  /// A harness on this computer (#763)
  ///
  /// In en, this message translates to:
  /// **'Not running'**
  String get statusStopped;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'Your data could not be copied'**
  String get oldDataFailedTitle;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'This version keeps its data in a new place and could not copy the settings, drafts and downloaded models of the previous one. Nothing was deleted. If macOS asks, allow CodeWalk to access data from other apps.'**
  String get oldDataFailedBody;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'Start without old data'**
  String get oldDataSkip;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'Start without the old data?'**
  String get oldDataSkipTitle;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'CodeWalk will open as if newly installed. The old data stays where it is, and you can try again in Settings > Version and updates.'**
  String get oldDataSkipBody;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'Data from the previous version was not copied'**
  String get oldDataWaitingTitle;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'It is still on this Mac. A new try copies it and keeps whatever you changed since.'**
  String get oldDataWaitingBody;

  /// Data of the sandboxed macOS builds
  ///
  /// In en, this message translates to:
  /// **'Quit CodeWalk and open it again to copy the data.'**
  String get oldDataReopen;

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Enter at least {value}.'**
  String liveFormMinValue(String value);

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Enter at most {value}.'**
  String liveFormMaxValue(String value);

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Enter at least {count} characters.'**
  String liveFormMinLength(String count);

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Enter at most {count} characters.'**
  String liveFormMaxLength(String count);

  /// V2 interactive form cards
  ///
  /// In en, this message translates to:
  /// **'Enter a value matching the required format.'**
  String get liveFormInvalidFormat;

  /// Notice when a harness refuses an attachment type or undecodable image
  ///
  /// In en, this message translates to:
  /// **'This file or image isn’t supported here'**
  String get composerAttachUnsupported;

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'Cache'**
  String get cacheUsageTitle;

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'Whole conversation'**
  String get cacheUsageWholeConversation;

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'Cache unavailable'**
  String get cacheUsageUnavailable;

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'Cache: {percent}%'**
  String cacheUsageHitLabel(String percent);

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'{percent}% cache'**
  String msgInfoCacheSuffix(String percent);

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'{service}: {value} ({window})'**
  String providerQuotaRingValue(String service, String value, String window);

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'{service}: {percent}% used (over limit)'**
  String providerQuotaRingOverLimit(String service, String percent);

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'{service}: no percentage limit'**
  String providerQuotaRingNoLimit(String service);

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'{service}: {value} · reset time passed'**
  String providerQuotaRingResetPassed(String service, String value);

  /// Cache and provider quota ring labels and inline cache suffix (#762, #764)
  ///
  /// In en, this message translates to:
  /// **'{service}: reading quotas…'**
  String providerQuotaRingPending(String service);

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Set up CodeWalk'**
  String get setupTitle;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'CodeWalk is where you talk to your agents. The agents do the work, on your computer or on a server.'**
  String get setupIntro;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Where are your agents?'**
  String get setupWhere;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'CodeWalk looks for the agents installed here.'**
  String get setupLocalBody;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Another computer or server'**
  String get setupRemote;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Connect to agents that run somewhere else.'**
  String get setupRemoteBody;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'How do you connect?'**
  String get setupHow;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Pairing link, QR code or password'**
  String get setupLink;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Works with {agents}.'**
  String setupWorksWith(String agents);

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Look for agents'**
  String get setupSearch;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'What I found'**
  String get setupFound;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Looking for agents…'**
  String get setupSearching;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'No agent is ready yet. Set one up below.'**
  String get setupNoneReady;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Agents ready to use: {count}'**
  String setupSomeReady(int count);

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get setupUse;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get setupSignIn;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get setupUpdate;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Not signed in'**
  String get setupStateSignedOut;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Outdated'**
  String get setupStateOutdated;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Not installed'**
  String get setupStateMissing;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Does not run here'**
  String get setupStateCannotRun;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Could not check'**
  String get setupStateUnknown;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Added'**
  String get setupStateAdded;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get setupStateLooking;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get setupContinue;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'All set'**
  String get setupReadyTitle;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'{server} is ready. Write your first message.'**
  String setupReadyBody(String server);

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Start chatting'**
  String get setupStart;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Take a quick tour'**
  String get setupTour;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Set up another agent'**
  String get setupAnother;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Advanced setup'**
  String get setupAdvanced;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Skip for now'**
  String get setupSkip;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Connection help'**
  String get setupHelpTitle;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Check that the other computer is on and that this device can reach it: on the same network, or through a VPN such as Tailscale. For a pairing link, the agent’s server must be running. For SSH, use the same address, user and password or key that work in a terminal.'**
  String get setupHelpBody;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Setup assistant'**
  String get setupAssistant;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Find or connect your agents, step by step.'**
  String get setupAssistantDescription;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Quick tour'**
  String get tourTitle;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'See where the main things are.'**
  String get tourDescription;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Your projects and conversations are here.'**
  String get tourConversations;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Start a new conversation here.'**
  String get tourNewChat;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Choose the project folder the agent will work in.'**
  String get tourFolder;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Write here what you want the agent to do.'**
  String get tourMessage;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Send your message here. The answer appears as it is written.'**
  String get tourSend;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'{step} of {count}'**
  String tourStep(int step, int count);

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get tourNext;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get tourDone;

  /// First-run assistant and optional tour (#766)
  ///
  /// In en, this message translates to:
  /// **'Skip tour'**
  String get tourSkip;
}

class _V2LocalizationsDelegate extends LocalizationsDelegate<V2Localizations> {
  const _V2LocalizationsDelegate();

  @override
  Future<V2Localizations> load(Locale locale) {
    return SynchronousFuture<V2Localizations>(lookupV2Localizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'ar',
    'bn',
    'de',
    'en',
    'es',
    'fr',
    'hi',
    'it',
    'ja',
    'ko',
    'pt',
    'ru',
    'ur',
    'zh',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_V2LocalizationsDelegate old) => false;
}

V2Localizations lookupV2Localizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return V2LocalizationsAr();
    case 'bn':
      return V2LocalizationsBn();
    case 'de':
      return V2LocalizationsDe();
    case 'en':
      return V2LocalizationsEn();
    case 'es':
      return V2LocalizationsEs();
    case 'fr':
      return V2LocalizationsFr();
    case 'hi':
      return V2LocalizationsHi();
    case 'it':
      return V2LocalizationsIt();
    case 'ja':
      return V2LocalizationsJa();
    case 'ko':
      return V2LocalizationsKo();
    case 'pt':
      return V2LocalizationsPt();
    case 'ru':
      return V2LocalizationsRu();
    case 'ur':
      return V2LocalizationsUr();
    case 'zh':
      return V2LocalizationsZh();
  }

  throw FlutterError(
    'V2Localizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
