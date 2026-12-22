import 'package:discourse_ui/host/discourse_host.dart';
import 'package:discourse_ui/l10n/generated/app_localizations.dart';
import 'package:discourse_ui/theme/app_theme.dart';
import 'package:discourse_ui/views/chat/widgets/chat_message_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forumcopilot_sdk/forumcopilot_sdk.dart';

const _site = 'https://members.example';

SiteContext _ctx() => SiteContext(
      siteType: 'member-test',
      site: Site(
        id: null,
        name: 'Test',
        url: _site,
        description: '',
        endpoint: null,
        baseUrl: _site,
        logoUrl: null,
        backgroundUrl: null,
        siteType: 'member-test',
      ),
    );

class _Hidden extends ChangeNotifier implements DiscourseMemberFilter {
  final Set<String> names = {};

  void hide(String username) {
    names.add(username.toLowerCase());
    notifyListeners();
  }

  @override
  bool hides(String forumUrl, {String? userId, String? username}) =>
      forumUrl == _site && names.contains(username?.toLowerCase());
}

Widget _app(Widget home) => MaterialApp(
      theme: AppTheme.lightTheme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: home),
    );

void main() {
  tearDown(() {
    DiscourseHost.memberFilter = null;
    DiscourseHost.memberActions = null;
  });

  testWidgets('without a filter every member shows', (tester) async {
    await tester.pumpWidget(_app(const DiscourseHiddenMember(
      forumUrl: _site,
      username: 'troll',
      child: Text('a post by troll'),
    )));
    expect(find.text('a post by troll'), findsOneWidget);
    expect(hostHidesMember(_site, username: 'troll'), isFalse);
  });

  testWidgets('a member the host hides goes at once, others stay',
      (tester) async {
    final hidden = _Hidden();
    DiscourseHost.memberFilter = hidden;
    await tester.pumpWidget(_app(const Column(children: [
      DiscourseHiddenMember(
          forumUrl: _site, username: 'TROLL', child: Text('a post by troll')),
      DiscourseHiddenMember(
          forumUrl: _site, username: 'friend', child: Text('a post by friend')),
      DiscourseHiddenMember(
          forumUrl: 'https://elsewhere.example',
          username: 'troll',
          child: Text('troll on another forum')),
    ])));
    expect(find.text('a post by troll'), findsOneWidget);

    hidden.hide('troll');
    await tester.pump();

    expect(find.text('a post by troll'), findsNothing);
    expect(find.text('a post by friend'), findsOneWidget);
    expect(find.text('troll on another forum'), findsOneWidget);
    expect(hostHidesMember(_site, username: 'Troll'), isTrue);
  });

  testWidgets('member actions come from the host, never for a nameless author',
      (tester) async {
    final seen = <DiscourseMember>[];
    DiscourseHost.memberActions = (context, member) {
      seen.add(member);
      return [
        DiscourseMemberAction(
            icon: Icons.block, label: 'Hide them', onSelected: (_) async {}),
      ];
    };
    late BuildContext context;
    await tester.pumpWidget(_app(Builder(builder: (c) {
      context = c;
      return const SizedBox();
    })));

    final actions = hostMemberActions(
      context,
      DiscourseMember(
        siteContext: _ctx(),
        place: DiscourseMemberPlace.post,
        username: 'troll',
        userId: '42',
        contentUrl: '$_site/t/hello/7/3',
        contentText: 'Buy followers now',
      ),
    );
    expect(actions.single.label, 'Hide them');
    expect(seen.single.contentText, 'Buy followers now');
    expect(seen.single.place, DiscourseMemberPlace.post);

    expect(
        hostMemberActions(
            context,
            DiscourseMember(
                siteContext: _ctx(),
                place: DiscourseMemberPlace.post,
                username: ' ')),
        isEmpty);
    DiscourseHost.memberActions = null;
    expect(
        hostMemberActions(
            context,
            DiscourseMember(
                siteContext: _ctx(),
                place: DiscourseMemberPlace.post,
                username: 'troll')),
        isEmpty);
  });

  testWidgets('a chat message sheet lists host actions and returns the one chosen',
      (tester) async {
    final action = DiscourseMemberAction(
        icon: Icons.block, label: 'Hide them', onSelected: (_) async {});
    ChatMessageChoice? choice;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          choice = await showChatMessageActions(
            context,
            message: FCChatMessage(
              id: 5,
              channelId: 1,
              message: 'Buy followers now',
              cooked: '',
              authorId: 42,
              authorUsername: 'troll',
              createdAt: DateTime.utc(2026, 12, 22),
            ),
            siteContext: _ctx(),
            can: ChatMessagePermissions(hostActions: [action]),
          );
        },
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide them'));
    await tester.pumpAndSettle();

    expect(choice, isA<ChatHostActionChoice>());
    expect((choice! as ChatHostActionChoice).action, same(action));
  });
}
