#!/usr/bin/env python3
"""Generate/check only v2 localizations using Flutter's official generator.

Run from any directory after activating the pinned Flutter toolchain:
    python3 tool/l10n/generate_v2_localizations.py [--check]

Generation runs in a temporary minimal Flutter project with the v2 l10n.yaml,
so no pub resolution or edit outside lib/shared/l10n is performed.
"""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from hosts_catalog import PORT_KEYS as HOST_KEYS, NEW_KEYS as HOST_NEW_KEYS
from pairing_catalog import KEYS as PAIRING_KEYS, QR_KEYS as PAIRING_QR_KEYS
from diagnostics_catalog import PORT_KEYS as DIAGNOSTICS_KEYS, NEW_KEYS as DIAGNOSTICS_NEW_KEYS
from sessions_catalog import PORT_KEYS as SESSION_KEYS, NEW_KEYS as SESSION_NEW_KEYS
from session_history_catalog import PORT_KEYS as HISTORY_KEYS, NEW_KEYS as HISTORY_NEW_KEYS
from session_live_catalog import (
    PORT_KEYS as LIVE_PORT_KEYS,
    NEW_KEYS as LIVE_NEW_KEYS,
)
from session_composer_catalog import NEW_KEYS as COMPOSER_NEW_KEYS
from session_attachments_catalog import NEW_KEYS as ATTACHMENTS_NEW_KEYS
from session_search_catalog import NEW_KEYS as SEARCH_NEW_KEYS, SWITCH_KEYS, VOICE_KEYS, BUBBLE_KEYS, IMAGE_KEYS, READ_ALOUD_KEYS, FORWARD_KEYS, TIP_KEYS
from session_command_catalog import (
    PORT_KEYS as COMMAND_PORT_KEYS,
    NEW_KEYS as COMMAND_NEW_KEYS,
)
from session_permission_catalog import NEW_KEYS as PERMISSION_NEW_KEYS
from session_stop_catalog import NEW_KEYS as STOP_NEW_KEYS
from session_form_catalog import NEW_KEYS as FORM_NEW_KEYS
from session_selection_catalog import NEW_KEYS as SELECTION_NEW_KEYS
from session_error_catalog import NEW_KEYS as ERROR_NEW_KEYS
from updates_catalog import PORT_KEYS as UPDATES_KEYS, NEW_KEYS as UPDATES_NEW_KEYS
from rendering_catalog import (
    PORT_KEYS as RENDERING_KEYS,
    NEW_KEYS as RENDERING_NEW_KEYS,
)
from workspace_catalog import (
    PORT_KEYS as WORKSPACE_KEYS,
    NEW_KEYS as WORKSPACE_NEW_KEYS,
)
from session_turn_catalog import (
    PORT_KEYS as TURN_PORT_KEYS,
    NEW_KEYS as TURN_NEW_KEYS,
)
from context_usage_catalog import NEW_KEYS as CONTEXT_USAGE_NEW_KEYS
from session_task_list_catalog import NEW_KEYS as TASK_LIST_NEW_KEYS
from session_compaction_catalog import NEW_KEYS as COMPACTION_NEW_KEYS
from session_tps_catalog import NEW_KEYS as TPS_NEW_KEYS
from session_deepseek_catalog import NEW_KEYS as DEEPSEEK_NEW_KEYS
from link_favicons_catalog import NEW_KEYS as LINK_FAVICONS_NEW_KEYS
from notice_summary_catalog import NEW_KEYS as NOTICE_SUMMARY_NEW_KEYS
from provider_quota_catalog import NEW_KEYS as PROVIDER_QUOTA_NEW_KEYS
from render_extras_catalog import NEW_KEYS as RENDER_EXTRAS_NEW_KEYS
from voice_api_catalog import NEW_KEYS as VOICE_API_NEW_KEYS
from voice_dictation_catalog import NEW_KEYS as VOICE_DICTATION_NEW_KEYS
from voice_mode_catalog import NEW_KEYS as VOICE_MODE_NEW_KEYS
from project_changes_catalog import NEW_KEYS as PROJECT_CHANGES_NEW_KEYS
from project_files_catalog import NEW_KEYS as PROJECT_FILES_NEW_KEYS
from file_editor_catalog import NEW_KEYS as FILE_EDITOR_NEW_KEYS
from terminal_catalog import NEW_KEYS as TERMINAL_NEW_KEYS
from session_goal_catalog import NEW_KEYS as GOAL_NEW_KEYS
from approval_choices_catalog import NEW_KEYS as APPROVAL_CHOICES_NEW_KEYS
from ssh_access_catalog import NEW_KEYS as SSH_ACCESS_NEW_KEYS
from local_computer_catalog import NEW_KEYS as LOCAL_COMPUTER_NEW_KEYS
from setup_assistant_catalog import NEW_KEYS as SETUP_ASSISTANT_NEW_KEYS
from session_quick_replies_catalog import NEW_KEYS as QUICK_REPLIES_NEW_KEYS
from session_prompt_list_catalog import NEW_KEYS as PROMPT_LIST_NEW_KEYS
from session_move_catalog import NEW_KEYS as MOVE_NEW_KEYS
from agent_instructions_catalog import NEW_KEYS as AGENT_INSTRUCTIONS_NEW_KEYS
from worktree_catalog import NEW_KEYS as WORKTREE_NEW_KEYS
from session_claude_wiring_catalog import NEW_KEYS as CLAUDE_WIRING_NEW_KEYS
from attention_catalog import NEW_KEYS as ATTENTION_NEW_KEYS
from manage_catalog import NEW_KEYS as MANAGE_NEW_KEYS
from old_data_catalog import NEW_KEYS as OLD_DATA_NEW_KEYS
from cache_quota_rings_catalog import NEW_KEYS as CACHE_QUOTA_RINGS_NEW_KEYS


ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / "lib/shared/l10n"
LOCALES = ("ar", "bn", "de", "en", "es", "fr", "hi", "it", "ja", "ko", "pt", "ru", "ur", "zh")
KEYS = {
    "chatConversations",
    "chatConversation",
    "settingsTitle",
    "settingsServersTitle",
    "onboardingConnectRunningServer",
    "chatAddServerToStart",
    "commonCancel",
    "serversCopy",
    "settingsBack",
    "unsupportedLink",
}
APPEARANCE_KEYS = {
    "settingsAppearanceTheme",
    "settingsAppearanceThemeDescription", "settingsAppearanceSystem",
    "settingsAppearanceLight", "settingsAppearanceDark",
    "settingsAppearanceCodeWalkClassic", "settingsAppearanceOpenCodePresets",
    "settingsAppearancePresetPalette", "settingsAppearancePresetHelper",
    "settingsAppearanceSearchPreset", "settingsAppearanceNoPresets",
    "settingsAppearanceAmoledDark", "settingsAppearanceAmoledDarkActive",
    "settingsAppearanceAmoledDarkInactive", "settingsAppearanceWallpaperColors",
    "settingsAppearanceWallpaperPresetBlocked", "settingsAppearanceWallpaperNormal",
    "settingsAppearanceBrandColor", "settingsAppearanceBrandColorDynamicBlocked",
    "settingsAppearanceBrandColorPresetBlocked", "settingsAppearanceBrandColorNormal",
    "settingsAppearanceContrast", "settingsAppearanceContrastDynamicBlocked",
    "settingsAppearanceContrastPresetBlocked", "settingsAppearanceContrastNormal",
    "settingsAppearanceContrastReduced", "settingsAppearanceContrastLow",
    "settingsAppearanceContrastStandard", "settingsAppearanceContrastMedium",
    "settingsAppearanceContrastMediumHigh", "settingsAppearanceContrastHigh",
    "settingsAppearanceDensity", "settingsAppearanceDensityDescription",
    "settingsAppearanceDensityExtraDense", "settingsAppearanceDensityDense",
    "settingsAppearanceDensityNormal", "settingsAppearanceDensitySpacious",
    "settingsAppearanceDensityExtraSpacious", "chatRetry",
    "settingsAppearanceMathRendering", "settingsAppearanceMathRenderingDescription",
    "settingsAppearanceFontSize", "settingsAppearanceSystemFontScale",
    "settingsAppearanceSystemFontScaleDescription", "settingsAppearanceChatFontScale",
    "settingsAppearanceChatFontScaleDescription",
    # The fonts of the conversation (#714).
    "settingsAppearanceFonts", "settingsAppearanceFontsDescription",
    "settingsAppearanceTextFont", "settingsAppearanceCodeFont",
    "settingsAppearanceSystemFont",
    # The names of CodeWalk's own palettes (#705).
    "settingsAppearancePaletteClassic", "settingsAppearancePaletteJade",
    "settingsAppearancePaletteOcean", "settingsAppearancePaletteCoral",
    "settingsAppearancePaletteAmber", "settingsAppearancePaletteAurora",
    "settingsAppearancePaletteGraphite", "settingsAppearancePaletteInspired",
    "settingsAppearanceThinkingBubbles",
    "settingsAppearanceThinkingBubblesDescription",
    "settingsAppearanceToolCallBubbles",
    "settingsAppearanceExpandedTools",
    "settingsAppearanceToolCallBubblesDescription",
    "settingsAppearanceComposerTips",
    "settingsAppearanceComposerTipsDescription",
    "settingsAppearanceSessionTabs",
    "settingsAppearanceRecentSessions",
    "settingsAppearanceSessionTabsDescription",
    "chatDisplayMenu",
    "sessionTabsGestureHint",
    "sessionTabsGestureHintDismiss",
}
KEYS |= APPEARANCE_KEYS | {"appearanceStorageError"}
SETTINGS_KEYS = {
    "settingsAppearanceTitle", "settingsAppearanceDescription",
    "settingsNavigationGroupSetup", "settingsNavigationGroupExperience",
    "settingsNavigationGroupInput", "settingsNavigationNoResults",
    "settingsNavigationSearchHint", "settingsShortcutsTitle",
    "settingsShortcutsDescription", "settingsShortcutsSearch",
    "settingsShortcutsEdit", "settingsShortcutsReset",
    "settingsProvenanceCodeWalkLocal",
    "shortcutsSearchEditBindings", "shortcutsTheseBindingsStored",
    "shortcutsReset", "shortcutsApply", "shortcutsSetShortcutWidget",
    "shortcutsPressKeyCombination", "shortcutsErrorInvalid",
    "shortcutsErrorUnsupportedKey", "shortcutsErrorConflict",
    "shortcutsConflictConflict", "shortcutGroupSession",
    "shortcutGroupGeneral", "shortcutGroupPrompt", "shortcutGroupNavigation",
    "shortcutGroupModelAndAgent", "shortcutGroupApplication",
    "settingsAboutTitle", "settingsAboutDescription", "aboutGitHub",
    "aboutTelegram", "settingsAboutOurGroup", "searchableDropdownSearchHint",
    "searchableDropdownEmptyText", "chatMessageUnableToOpenLink",
    "settingsBehaviorTitle", "settingsBehaviorChatRenderMode",
    "settingsBehaviorChatRenderModeDescription",
    "settingsBehaviorChatRenderModeLive",
    "settingsBehaviorChatRenderModeLiveDescription",
    "settingsBehaviorChatRenderModeBlock",
    "settingsBehaviorChatRenderModeBlockDescription",
    "settingsBehaviorComposerSpellCheck",
    "settingsBehaviorComposerSpellCheckDescription",
    "settingsBehaviorLanguage",
    "settingsBehaviorLanguageDescription",
    "settingsLanguageSystemDefault",
}
for name in (
    "NewConversation", "RefreshData", "FocusInput", "ToggleVoiceInput",
    "QuickOpenFiles", "OpenSettings", "NextRecentModel", "NextVariant",
    "FocusCloseDrawer", "NextAgent", "PreviousAgent", "NextTab",
    "PreviousTab", "CloseApp", "QuitApp", "SearchConversation", "ForwardMessages",
):
    SETTINGS_KEYS |= {f"shortcut{name}", f"shortcut{name}Desc"}
SETTINGS_NEW_KEYS = (
    "shortcutsUnassigned", "shortcutsUnassign", "shortcutsUnavailable",
    "settingsStorageError", "settingsSearchClear",
    # The desktop window band and its settings (#474).
    "desktopWindowMinimize", "desktopWindowMaximize", "desktopWindowRestore",
    "settingsBehaviorWindowChrome", "settingsBehaviorWindowChromeDescription",
    "settingsBehaviorWindowClose", "settingsBehaviorWindowCloseDescription",
    # Desktop timeline reading width (#578).
    "settingsBehaviorTimelineWidth", "settingsBehaviorTimelineWidthDescription",
    "settingsBehaviorTimelineWidthDefault",
    # How the provider quota bars look and what they count (#664, #665).
    "settingsAppearanceQuotaBars", "settingsAppearanceQuotaBarsDescription",
    "settingsAppearanceQuotaBarStyle", "settingsAppearanceQuotaBarBlocks",
    "settingsAppearanceQuotaBarContinuous", "settingsAppearanceQuotaShow",
    "settingsAppearanceQuotaUsed", "settingsAppearanceQuotaRemaining",
    # What the quota rings of the toolbar show (#781).
    "settingsAppearanceQuotaRing", "settingsAppearanceQuotaRingDescription",
    "settingsAppearanceQuotaRingEvery", "settingsAppearanceQuotaRingMostUsed",
)
KEYS |= SETTINGS_KEYS | set(SETTINGS_NEW_KEYS)
KEYS |= HOST_KEYS | set(HOST_NEW_KEYS)
KEYS |= set(PAIRING_KEYS) | set(PAIRING_QR_KEYS)
KEYS |= DIAGNOSTICS_KEYS | set(DIAGNOSTICS_NEW_KEYS)
KEYS |= SESSION_KEYS | set(SESSION_NEW_KEYS)
KEYS |= HISTORY_KEYS | set(HISTORY_NEW_KEYS)
KEYS |= LIVE_PORT_KEYS | set(LIVE_NEW_KEYS)
KEYS |= {
    "reportCount", "reportFailures", "reportUnnamed", "reportBy", "reportOpenChild",
    "liveSubagentsTitle", "liveSubagentsActive", "liveSubagentsCompleted",
    "liveSubagentsCount", "liveSubagentsEmpty", "liveSubagentsUnknown",
    "liveSubagentsCancelled", "liveSubagentsRecent",
    "liveActivityCapsuleCount", "liveActivityEmpty", "liveShellsTitle",
    "liveShellOutputEmpty", "liveShellOutputUnavailable", "liveShellLoadMore",
    "toolKindShell", "toolKindRead", "toolKindEdit", "toolKindWrite",
    "toolKindSearch", "toolKindFetch", "toolKindWebSearch", "toolKindSkill",
    "toolKindQuestion", "toolKindTool", "toolKindScript", "outputMediaPlayVideo",
    "chatThinkingHeading", "chatThought", "chatThoughtDuration",
    "activityEdited", "activityExplored", "activitySearched", "activityFetched",
    "activityCommands", "activitySkills", "activityThought", "activitySteps",
    "activityRunning", "activityFailed",
    "activityDetailsTitle", "activityDetailsTotalTime",
    "activityDetailsAverageSpeed", "activityDetailsSteps",
}
KEYS |= set(COMPOSER_NEW_KEYS)
KEYS |= set(ATTACHMENTS_NEW_KEYS)
KEYS |= set(SEARCH_NEW_KEYS) | set(SWITCH_KEYS) | set(VOICE_KEYS) | set(BUBBLE_KEYS) | set(IMAGE_KEYS) | set(READ_ALOUD_KEYS) | set(FORWARD_KEYS) | set(TIP_KEYS)
KEYS |= COMMAND_PORT_KEYS | set(COMMAND_NEW_KEYS)
KEYS |= set(PERMISSION_NEW_KEYS)
KEYS |= set(STOP_NEW_KEYS)
KEYS |= set(FORM_NEW_KEYS)
KEYS |= set(SELECTION_NEW_KEYS)
KEYS |= set(ERROR_NEW_KEYS)
KEYS |= UPDATES_KEYS | set(UPDATES_NEW_KEYS)
KEYS |= RENDERING_KEYS | set(RENDERING_NEW_KEYS)
KEYS |= WORKSPACE_KEYS | set(WORKSPACE_NEW_KEYS)
KEYS |= TURN_PORT_KEYS | set(TURN_NEW_KEYS)
KEYS |= set(CONTEXT_USAGE_NEW_KEYS)
KEYS |= set(TASK_LIST_NEW_KEYS)
KEYS |= set(COMPACTION_NEW_KEYS)
KEYS |= set(TPS_NEW_KEYS)
KEYS |= set(DEEPSEEK_NEW_KEYS)
KEYS |= set(LINK_FAVICONS_NEW_KEYS)
KEYS |= set(NOTICE_SUMMARY_NEW_KEYS)
KEYS |= set(PROVIDER_QUOTA_NEW_KEYS)
KEYS |= set(RENDER_EXTRAS_NEW_KEYS)
KEYS |= set(VOICE_API_NEW_KEYS)
KEYS |= set(VOICE_DICTATION_NEW_KEYS)
KEYS |= set(VOICE_MODE_NEW_KEYS)
KEYS |= set(PROJECT_FILES_NEW_KEYS)
KEYS |= set(PROJECT_CHANGES_NEW_KEYS)
KEYS |= set(FILE_EDITOR_NEW_KEYS)
KEYS |= set(TERMINAL_NEW_KEYS)
KEYS |= set(QUICK_REPLIES_NEW_KEYS)
KEYS |= set(PROMPT_LIST_NEW_KEYS)
KEYS |= set(MOVE_NEW_KEYS)
KEYS |= set(WORKTREE_NEW_KEYS)
KEYS |= set(OLD_DATA_NEW_KEYS)
KEYS |= set(CACHE_QUOTA_RINGS_NEW_KEYS)
KEYS |= set(AGENT_INSTRUCTIONS_NEW_KEYS)
KEYS |= set(GOAL_NEW_KEYS)
KEYS |= set(SSH_ACCESS_NEW_KEYS)
KEYS |= set(LOCAL_COMPUTER_NEW_KEYS)
KEYS |= set(SETUP_ASSISTANT_NEW_KEYS)
KEYS |= set(APPROVAL_CHOICES_NEW_KEYS)
KEYS |= set(CLAUDE_WIRING_NEW_KEYS)
KEYS |= set(ATTENTION_NEW_KEYS)
KEYS |= set(MANAGE_NEW_KEYS)


OUTPUT_NAMES = {"v2_localizations.dart"} | {
    f"v2_localizations_{locale}.dart" for locale in LOCALES
}


def validate_sources() -> None:
    arb_paths = {path.name for path in (SOURCE / "arb").glob("*.arb")}
    expected = {f"app_{locale}.arb" for locale in LOCALES}
    if arb_paths != expected:
        raise ValueError(f"Unexpected v2 ARB file set: {sorted(arb_paths ^ expected)}")
    for locale in LOCALES:
        path = SOURCE / "arb" / f"app_{locale}.arb"
        arb = json.loads(path.read_text(encoding="utf-8"))
        message_keys = {key for key in arb if not key.startswith("@")}
        if message_keys != KEYS:
            raise ValueError(f"Unexpected message keys in {path.name}: {sorted(message_keys ^ KEYS)}")
        if any(not isinstance(arb[key], str) or not arb[key].strip() for key in KEYS):
            raise ValueError(f"Missing translated UI copy in {path.name}")


def generate(check: bool) -> int:
    validate_sources()
    flutter = shutil.which("flutter")
    if flutter is None:
        raise ValueError("Flutter is not on PATH; activate the cloud/repository toolchain first.")
    with tempfile.TemporaryDirectory(prefix="codewalk-v2-l10n-") as directory:
        project = Path(directory)
        (project / "pubspec.yaml").write_text(
            "name: codewalk_v2_l10n_codegen\n"
            "publish_to: none\n"
            "environment:\n  sdk: ^3.12.0\n"
            "dependencies:\n  flutter:\n    sdk: flutter\n"
            "flutter:\n  generate: true\n",
            encoding="utf-8",
        )
        shutil.copyfile(SOURCE / "l10n.yaml", project / "l10n.yaml")
        shutil.copytree(SOURCE / "arb", project / "lib/l10n/arb")
        subprocess.run([flutter, "gen-l10n"], cwd=project, check=True)
        generated = project / "lib/l10n/generated"
        # Flutter 3.50 deprecated GlobalMaterialLocalizations and
        # GlobalCupertinoLocalizations in favor of material_ui/cupertino_ui,
        # which cannot replace flutter/material.dart until third-party widget
        # dependencies migrate. Scope the ignore to those two generated lines.
        main_generated = generated / "v2_localizations.dart"
        if main_generated.is_file():
            text = main_generated.read_text(encoding="utf-8")
            for delegate in (
                "GlobalMaterialLocalizations.delegate,",
                "GlobalCupertinoLocalizations.delegate,",
            ):
                target = f"        {delegate}\n"
                replacement = f"        // ignore: deprecated_member_use\n{target}"
                if target in text and replacement not in text:
                    text = text.replace(target, replacement, 1)
            main_generated.write_text(text, encoding="utf-8")
        actual = {path.name for path in generated.iterdir() if path.is_file()}
        if actual != OUTPUT_NAMES:
            raise ValueError(f"Unexpected generated files: {sorted(actual ^ OUTPUT_NAMES)}")
        destination = SOURCE / "generated"
        existing = {path.name for path in destination.glob("*") if path.is_file()}
        stale = existing - OUTPUT_NAMES
        if stale:
            raise ValueError(f"Remove unexpected v2 generated files after review: {sorted(stale)}")
        changed = [
            name for name in sorted(OUTPUT_NAMES)
            if not (destination / name).is_file()
            or (destination / name).read_bytes() != (generated / name).read_bytes()
        ]
        if check and changed:
            print("V2 localizations are stale: " + ", ".join(changed), file=sys.stderr)
            return 1
        if not check:
            destination.mkdir(parents=True, exist_ok=True)
            for name in changed:
                shutil.copyfile(generated / name, destination / name)
        print(f"V2 localizations {'checked' if check else 'generated'}: {len(OUTPUT_NAMES)} files.")
        return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail on stale outputs without editing files.")
    args = parser.parse_args()
    try:
        return generate(args.check)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        print(f"V2 localization generation failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
