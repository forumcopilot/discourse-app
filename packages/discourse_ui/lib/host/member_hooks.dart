import 'package:flutter/widgets.dart';
import 'package:forumcopilot_sdk/context/site_context.dart';

import 'discourse_host.dart';

enum DiscourseMemberPlace { post, chatMessage, profile, userCard }

@immutable
class DiscourseMember {
  const DiscourseMember({
    required this.siteContext,
    required this.place,
    required this.username,
    this.userId,
    this.name,
    this.avatarUrl,
    this.contentUrl,
    this.contentText,
    this.flag,
  });

  final SiteContext siteContext;
  final DiscourseMemberPlace place;
  final String username;
  final String? userId;
  final String? name;
  final String? avatarUrl;
  final String? contentUrl;
  final String? contentText;
  final Future<void> Function()? flag;
}

@immutable
class DiscourseMemberAction {
  const DiscourseMemberAction({
    required this.icon,
    required this.label,
    required this.onSelected,
  });

  final IconData icon;
  final String label;
  final Future<void> Function(BuildContext context) onSelected;
}

abstract class DiscourseMemberFilter implements Listenable {
  bool hides(String forumUrl, {String? userId, String? username});
}

List<DiscourseMemberAction> hostMemberActions(
    BuildContext context, DiscourseMember member) {
  final build = DiscourseHost.memberActions;
  if (build == null || member.username.trim().isEmpty) return const [];
  return build(context, member);
}

bool hostHidesMember(String forumUrl, {String? userId, String? username}) =>
    DiscourseHost.memberFilter
        ?.hides(forumUrl, userId: userId, username: username) ??
    false;

class DiscourseHiddenMember extends StatelessWidget {
  const DiscourseHiddenMember({
    super.key,
    required this.forumUrl,
    this.userId,
    this.username,
    required this.child,
  });

  final String forumUrl;
  final String? userId;
  final String? username;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final filter = DiscourseHost.memberFilter;
    if (filter == null) return child;
    return ListenableBuilder(
      listenable: filter,
      builder: (context, child) =>
          filter.hides(forumUrl, userId: userId, username: username)
              ? const SizedBox.shrink()
              : child!,
      child: child,
    );
  }
}
