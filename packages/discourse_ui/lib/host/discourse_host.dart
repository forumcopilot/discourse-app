import 'package:discourse_core/discourse_core.dart' show DiscoursePostSignature;
import 'package:flutter/widgets.dart';
import 'package:forumcopilot_sdk/forumcopilot_sdk.dart';

import '../services/notification_route.dart';
import 'member_hooks.dart';

export 'member_hooks.dart';

/// What a multi-forum host app (ForumCopilot, ABDA) can plug into the
/// module. Everything here is optional: the single-forum template sets
/// nothing and behaves exactly as before.
///
/// Static on purpose. The module is mounted per forum by pushing
/// `SingleForumBootstrapPage(site:)`, and these hooks describe the host,
/// not a forum, so they are set once at startup.
class DiscourseHost {
  DiscourseHost._();

  /// Resolves the forum a push notification belongs to. Receives the
  /// notification's `site_id` (the host directory's id, if any) and the raw
  /// payload so a host without directory ids can match on a URL. Return
  /// null when the forum is unknown. When this hook is installed, its answer
  /// is authoritative; the configured single-forum fallback is not used.
  static Future<Site?> Function(int siteId, Map<String, dynamic> data)?
      resolveForum;

  /// Opens [forum] the way the host opens any of its forums — typically
  /// back to its chooser, then `SingleForumBootstrapPage(site: forum,
  /// route: route)` — and takes the reader to [route] inside it (null: the
  /// forum's home). A push notification for a forum other than the one on
  /// screen goes through this when it is set; without it the module
  /// replaces the whole navigation stack with its own single-forum
  /// bootstrap page, which in a multi-forum host is the configured
  /// template forum rather than the host's chooser.
  static Future<void> Function(Site forum, DiscourseNotificationRoute? route)?
      openForum;

  /// Whether the forum drawer offers the Appearance (System / Light / Dark)
  /// row. It is an app setting, not a forum one, so a host with a screen
  /// outside the forums turns this off and puts it there instead:
  ///
  /// * a host whose `MaterialApp` reads `AppTheme.themeMode` (ABDA) embeds
  ///   `AppearanceChoices` in its own settings screen;
  /// * a host with its own theme setting (ForumCopilot) calls
  ///   `AppearanceSync.apply(mode)` when that setting changes, so forum
  ///   pages in web views and native UI still follow it.
  static bool showAppearanceSetting = true;

  /// A small "Sent from ABDA" line (the host names the app) at the end of
  /// each new topic, reply and message a member writes, the name linked to
  /// the app's homepage where the forum lets them post the link.
  /// DiscoursePostSignature has the rules: never on an edit or in chat, and
  /// never on a post the forum would refuse without it. Null (the default):
  /// posts go as written.
  ///
  /// A host that sets it puts `PostSignatureSwitch` in its settings, so
  /// members can turn the line off.
  static DiscoursePostSignature? get postSignature =>
      DiscoursePostSignature.current;
  static set postSignature(DiscoursePostSignature? signature) =>
      DiscoursePostSignature.current = signature;

  static List<DiscourseMemberAction> Function(
      BuildContext context, DiscourseMember member)? memberActions;

  static DiscourseMemberFilter? memberFilter;
}
