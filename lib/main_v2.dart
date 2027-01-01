import 'package:flutter/widgets.dart';

import 'app/composition_root.dart';
import 'app/old_data_gate.dart';
import 'app/push_background.dart';
import 'app/v2_bootstrap.dart';
import 'platform/licenses/busybox_license.dart';
import 'platform/notifications/attention_notices.dart';
import 'platform/push/push_distributor.dart';
import 'platform/storage/old_data_factory.dart';
import 'platform/window/desktop_window.dart';
import 'shared/theme/conversation_font_loader.dart';
import 'shared/theme/conversation_fonts.dart';

/// Temporary explicit entry point while the legacy reference is retained.
Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  // A push arrived while the app is closed: nothing is drawn.
  if (args.contains('--unifiedpush-bg')) return runPushBackground();
  registerFontLicenses();
  registerBusyboxLicense();
  Uri? link;
  for (final argument in args.take(8)) {
    if (argument.length <= 4096) {
      final candidate = Uri.tryParse(argument);
      if (candidate?.scheme == 'codewalk' && candidate?.host == 'pair') {
        link = candidate;
        break;
      }
    }
  }
  final waiting = await settleOldData(createOldDataPort());
  runApp(
    CodeWalkV2Bootstrap(
      dependencies: await loadAppDependencies(
        initialLink: link,
        listenNativeLinks: true,
        listenNetwork: true,
        desktopWindow: platformDesktopWindow(),
        attentionNotices: platformAttentionNotices(),
        pushDistributor: platformPushDistributor(),
        conversationFonts: ConversationFontLoader(),
        waitingOldData: waiting,
      ),
    ),
  );
}
