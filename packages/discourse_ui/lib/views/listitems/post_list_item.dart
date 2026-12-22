import 'dart:async';

import 'package:discourse_core/discourse_core.dart'
    show
        DiscourseAcceptedAnswer,
        DiscourseLink,
        DiscourseLiveReactions,
        DiscourseMessageDetails,
        DiscoursePostProxy,
        DiscourseReactionUpdate,
        DiscourseTopicSlugs,
        DiscourseValidReactions,
        stripHtmlToText;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/discourse_link_handler.dart';
import '../../utils/post_reactions.dart';
import '../../utils/snackbar_helper.dart';
import 'package:discourse_ui/views/widgets/solution_summary_card.dart';
import 'package:forumcopilot_sdk/context/site_context.dart';
import 'package:forumcopilot_sdk/models/entities/fc_attachment.dart';
import 'package:forumcopilot_sdk/models/entities/fc_post.dart';
import 'package:forumcopilot_sdk/models/entities/fc_post_vote.dart';
import 'package:forumcopilot_sdk/models/entities/fc_post_reaction.dart';
import '../widgets/post_content_callbacks.dart' show PostContentCallbacks;
import '../widgets/rich_text_content.dart';
import '../widgets/user_avatar.dart';
import '../widgets/reaction_picker_sheet.dart';
import '../widgets/reaction_users_sheet.dart';
import '../widgets/post_action_button.dart';
import '../widgets/post_vote_column.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../utils/like_cooldown.dart';
import '../widgets/post_actions.dart';
import '../widgets/thread_poll_card.dart';
import 'small_action_notice.dart';
import '../widgets/topic_status.dart';
import '../../controllers/post_controller.dart';
import 'package:forumcopilot_sdk/models/entities/fc_poll.dart';
import '../../utils/cooked_content.dart';
import '../../utils/emoji_shortcodes.dart';
import '../../utils/url_utils.dart';
import '../../theme/design_tokens.dart';
import '../widgets/topic_taxonomy_chips.dart';
import 'post_list_item_header.dart';
import 'post_list_item_attachment.dart';
import 'post_list_item_social.dart';
import 'package:discourse_ui/core/logging/app_logger.dart';
import '../profile/user_card_sheet.dart';
import 'package:forumcopilot_sdk/models/entities/fc_bookmark.dart';
import 'package:discourse_core/discourse_core.dart'
    show DiscourseBookmarkProxy, DiscourseBookmarkAutoDelete;
import '../widgets/bookmark_reminder_sheet.dart';
import '../private_messaging/message_participants_row.dart';
import '../../services/site_proxy_service.dart';
import '../../theme/forum_colors.dart';
import '../../l10n/kit_strings.dart';
import '../../host/discourse_host.dart';

class _PostContentData {
  /// Cooked HTML ready for `RichTextContent`, which draws the post's
  /// embeds (videos, tweets, iframes) in place.
  final String html;
  final List<FCAttachment> attachments;
  final List<FCAttachment> inlineAttachments;
  _PostContentData({
    required this.html,
    required this.attachments,
    required this.inlineAttachments,
  });
}

/// Callback class for post-related actions
class PostActions {
  /// Called when replying to a post
  final Future<void> Function(String postId)? onReply;

  /// Called when quoting a post
  final Future<void> Function(
      String postId, String authorName, String postText)? onQuote;

  /// Called when editing a post
  final Future<void> Function(String postId, String currentText)? onEdit;

  /// Called when deleting a post
  final Future<void> Function(String postId)? onDelete;

  /// Called when reporting a post
  final Future<void> Function(String postId)? onReport;

  /// Called when viewing a post's Discourse edit history
  final Future<void> Function(String postId)? onViewHistory;

  /// Called when toggling a post's Discourse wiki status
  /// (`wiki` = the desired new state)
  final Future<void> Function(String postId, bool wiki)? onToggleWiki;

  /// Called when viewing an image in the post
  final Function(String imageUrl, BuildContext context, String heroTag)?
      onShowImage;

  /// Called when the post needs to be refreshed
  final VoidCallback? onRefresh;

  /// Called when login is required for restricted attachments
  final Function(BuildContext context)? onLoginRequired;

  const PostActions({
    this.onReply,
    this.onQuote,
    this.onEdit,
    this.onDelete,
    this.onReport,
    this.onViewHistory,
    this.onToggleWiki,
    this.onShowImage,
    this.onRefresh,
    this.onLoginRequired,
  });
}

/// Widget para representar un ítem de la lista de foros
class PostListItem extends StatefulWidget {
  final SiteContext siteContext;
  final FCPost post;
  final String threadId;
  final String? forumId;
  final String topicTitle;

  /// The topic's category name and tags. Only ever non-empty on the
  /// opening post — they describe the topic, not the reply.
  final String topicCategory;
  final List<String> topicTags;
  final PostActions? actions;
  final void Function(String userId, String userName)? onAvatarTap;
  final PostController postController;
  final bool isHighlighted;

  /// Poll for the thread. When non-null and this is the first post, the poll card is shown above the body.
  final FCPoll? poll;

  /// discourse-solved's accepted answer for this TOPIC. Rendered under the first
  /// post only, matching Discourse's own web placement. Null on XenForo and on
  /// unsolved topics.
  final DiscourseAcceptedAnswer? acceptedAnswer;

  /// Jumps to the accepted answer's post.
  final void Function(int postNumber)? onJumpToAcceptedAnswer;

  /// Jumps to an arbitrary post number in this topic. Used by the
  /// "in reply to" indicator so a reader can follow a thread upwards.
  final void Function(int postNumber)? onJumpToPost;

  /// Called after a successful vote to update the thread's poll in state.
  final void Function(FCPoll updatedPoll)? onVoteSuccess;

  /// Optional translated content to display instead of original post content.
  /// When provided, the post will show translated text with a visual indicator.
  final String? translatedContent;

  /// Whether translation is currently in progress for this thread.
  final bool isTranslating;

  /// Whether the post rendered directly below this one replies to it.
  /// With a single reply that is already on screen, the "1 reply"
  /// disclosure is noise — Discourse's `suppress_reply_directly_below`
  /// (on by default) hides it, the counterpart of the "in reply to" row's
  /// `suppress_reply_directly_above`.
  final bool replyDirectlyBelow;

  /// The rule under the post. Off for the opening post, which the list
  /// closes with the topic summary and a section gap instead.
  final bool showBottomDivider;

  const PostListItem({
    super.key,
    required this.siteContext,
    required this.post,
    required this.threadId,
    required this.topicTitle,
    this.topicCategory = '',
    this.topicTags = const [],
    required this.postController,
    this.forumId,
    this.actions,
    this.onAvatarTap,
    this.isHighlighted = false,
    this.poll,
    this.acceptedAnswer,
    this.onJumpToAcceptedAnswer,
    this.onJumpToPost,
    this.onVoteSuccess,
    this.translatedContent,
    this.isTranslating = false,
    this.replyDirectlyBelow = false,
    this.showBottomDivider = true,
  });

  @override
  _PostListItemState createState() => _PostListItemState();
}

class _PostListItemState extends State<PostListItem> {
  // Local state for bookmark
  late bool _isBookmarked;
  bool _bookmarkInFlight = false;
  bool _repliesExpanded = false;
  bool _isLoadingReplies = false;
  List<FCPost>? _replies;
  String? _repliesError;
  late final PostController _postsController;
  late final PostActionsHandler _postActionsHandler;

  // discourse-reactions local copy. Mirrors widget.post.reactions at
  // parse time; mutated locally on toggle so the chips row updates
  // without a full thread refetch. Phase 5.36 — lifted from a
  // DiscoursePostProxy Expando sidecar to a proper FCPost field.
  late List<FCPostReaction> _reactions;

  /// Whether the reader may add a reaction now: Discourse's `can_act` for
  /// a like, which it leaves off once they have acted, so it turns true
  /// here when they remove their reaction.
  late bool _canAct;

  /// A reaction change is on its way to the server; its result, not a
  /// live update that crossed it, decides what is shown.
  bool _reactionInFlight = false;

  /// Reaction changes other people make while the topic is open (see
  /// DiscourseLiveReactions, watched by the topic page).
  StreamSubscription<DiscourseReactionUpdate>? _liveReactions;

  // discourse-post-voting local copy. Null when voting isn't enabled
  // on this topic, in which case the vote column is hidden.
  FCPostVote? _vote;

  /// Ticks once a second while this post's like/reaction budget is spent,
  /// so the chips row can count down instead of looking tappable.
  Timer? _cooldownTicker;

  @override
  void initState() {
    super.initState();
    _postsController = widget.postController;
    _postActionsHandler =
        PostActionsHandler(_postsController, widget.siteContext);
    // Set the default refresh callback for attachment login prompts
    _postActionsHandler.setDefaultRefreshCallback(widget.actions?.onRefresh);
    _isBookmarked = widget.post.bookmarked;
    _reactions = List.of(widget.post.reactions, growable: false);
    _canAct = widget.post.canLike;
    _vote = widget.post.vote;
    _liveReactions = DiscourseLiveReactions.updates.listen(_onLiveReactions);
  }

  @override
  void dispose() {
    _cooldownTicker?.cancel();
    _liveReactions?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(PostListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keyed items survive a refresh, so the state copied in initState goes
    // stale when the parent hands us a fresh FCPost. Re-sync whenever the
    // post instance changes (same-instance rebuilds keep local mutations).
    if (!identical(oldWidget.post, widget.post) ||
        oldWidget.translatedContent != widget.translatedContent) {
      _contentData = null;
    }
    if (!identical(oldWidget.post, widget.post)) {
      _canAct = widget.post.canLike;
      // Don't clobber an in-flight optimistic bookmark toggle.
      if (!_bookmarkInFlight) {
        _isBookmarked = widget.post.bookmarked;
      }
      _reactions = List.of(widget.post.reactions, growable: false);
      _vote = widget.post.vote;
    }
  }

  /// Pulls the renderable HTML and the attachments out of the post.
  ///
  /// Discourse serves server-rendered HTML in `cooked`, so everything here
  /// reads the DOM. The previous implementation ran the HTML through the
  /// inherited XenForo `BBCodeProcessor`: the BBCode tag regexes never
  /// matched anything (cooked HTML contains no BBCode) and the fallback
  /// `findPlainUrls` swept the markup with a bare URL regex, so every
  /// `href`, onebox thumbnail, favicon and avatar `src` came back as a
  /// link in the post and got its own preview card.
  /// Cache of [_extractPostContentData] for the current post instance.
  _PostContentData? _contentData;

  _PostContentData _extractPostContentData() {
    // Use translated content if available, otherwise use original.
    final cooked = widget.translatedContent ?? widget.post.content;
    final content = CookedContent.parse(
      cooked,
      forumBaseUrl: widget.siteContext.site.url,
    );

    // Filter out attachments that are already displayed inline.
    // The isInline flag is set by the backend to indicate the attachment
    // is embedded inline in the post content.
    final nonInlineAttachments = widget.post.attachments
        .where((att) => !(att.isInline ?? false))
        .toList();

    // No cards below the post: videos, tweets and other embeds are drawn
    // in place by RichTextContent, where the web shows them, and plain
    // links get no preview — web shows only what the forum oneboxed.
    return _PostContentData(
      // The web's click-count badges after followed links.
      html: CookedContent.withLinkClicks(
        content.html,
        widget.post.linkClicks,
        forumBaseUrl: widget.siteContext.site.url,
      ),
      attachments: nonInlineAttachments,
      inlineAttachments: widget.post.inlineAttachments,
    );
  }

  /// The "↩ in reply to alice" row above a threaded post's body.
  ///
  /// Tapping scrolls to the parent. Falls back to the post number when the
  /// payload names no user — Discourse omits `reply_to_user` when the target
  /// is the opening post, so a missing name is not a missing parent.

  /// "2 replies ⌄" disclosure, as web shows under a post that was
  /// answered — at the start of the action row, where web puts it, rather
  /// than on a line of its own that made every answered post's footer two
  /// rows tall. The previews it expands render below the row
  /// ([_buildReplyPreviews]).
  ///
  /// The counterpart to the "in reply to" row above the body: that one
  /// walks a conversation upwards, this one walks it down. Together they
  /// are what makes a Discourse topic navigable as a conversation rather
  /// than a list.
  ///
  /// Collapsed by default and fetched only on expand — a topic can have
  /// dozens of answered posts, and pre-loading every child would cost a
  /// request each for replies most readers never open.
  Widget? _buildRepliesToggle(
      BuildContext context, ColorScheme colorScheme, TextTheme textTheme) {
    final count = widget.post.replyCount;
    if (count <= 0) return null;
    // The one reply is the next post: already on screen.
    if (count == 1 && widget.replyDirectlyBelow) return null;
    final label = AppLocalizations.of(context)!.nReplies(count);

    return Semantics(
      button: true,
      expanded: _repliesExpanded,
      child: InkWell(
        onTap: _isLoadingReplies ? null : _toggleReplies,
        borderRadius: BorderRadius.circular(DesignTokens.radiusS),
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(minHeight: kMinInteractiveDimension),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Squeezed first when the actions need the width.
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                  ),
                ),
              ),
              if (_isLoadingReplies)
                Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: DesignTokens.spacingXS),
                  child: SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                Icon(
                  _repliesExpanded
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  size: DesignTokens.iconSizeM,
                  color: colorScheme.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// What the replies disclosure expands to: the replies themselves, or
  /// why they could not be loaded.
  Widget _buildReplyPreviews(ColorScheme colorScheme, TextTheme textTheme) {
    if (!_repliesExpanded) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: DesignTokens.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_repliesError != null)
            Text(
              _repliesError!,
              style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
            ),
          if (_replies != null)
            for (final reply in _replies!)
              _buildReplyPreview(reply, colorScheme, textTheme),
        ],
      ),
    );
  }

  /// A compact rendering of a child post. Deliberately not a full
  /// PostListItem: these are nested inside another post, and a second set
  /// of avatars, action rows and dividers would read as the topic having
  /// restarted.
  Widget _buildReplyPreview(
      FCPost reply, ColorScheme colorScheme, TextTheme textTheme) {
    return Container(
      margin: EdgeInsets.only(top: DesignTokens.spacingS),
      padding: EdgeInsets.all(DesignTokens.spacingM),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: colorScheme.outlineVariant, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(
                username: reply.authorName,
                iconUrl: reply.authorIconUrl,
                radius: 10,
              ),
              SizedBox(width: DesignTokens.spacingS),
              Flexible(
                child: Text(
                  reply.authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: DesignTokens.fontWeightMedium,
                  ),
                ),
              ),
              if (reply.postNumber != null) ...[
                SizedBox(width: DesignTokens.spacingS),
                Text(
                  '#${reply.postNumber}',
                  style: textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
          SizedBox(height: DesignTokens.spacingXS),
          Text(
            stripHtmlToText(reply.content),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium
                ?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleReplies() async {
    if (_repliesExpanded) {
      setState(() => _repliesExpanded = false);
      return;
    }
    // Fetched once and kept — collapsing and reopening should not re-ask.
    if (_replies != null) {
      setState(() => _repliesExpanded = true);
      return;
    }
    setState(() {
      _isLoadingReplies = true;
      _repliesError = null;
    });
    final proxy = SiteProxyService.getPostProxy();
    final replies = proxy is DiscoursePostProxy
        ? await proxy.getPostRepliesAsync(widget.post.id,
            topicId: widget.threadId)
        : null;
    if (!mounted) return;
    setState(() {
      _isLoadingReplies = false;
      _repliesExpanded = true;
      _replies = replies;
      _repliesError = replies == null
          ? AppLocalizations.of(context)!.postRepliesLoadFailed
          : null;
    });
  }

  Widget _buildReplyToIndicator(
      BuildContext context, ColorScheme colorScheme, TextTheme textTheme) {
    final target = widget.post.replyToPostNumber!;
    final username = widget.post.replyToUsername;
    final l10n = AppLocalizations.of(context)!;
    final label = username != null && username.isNotEmpty
        ? l10n.inReplyToUser(username)
        : l10n.inReplyToPost(target);
    final color = colorScheme.onSurfaceVariant;

    return InkWell(
      onTap: widget.onJumpToPost == null
          ? null
          : () => widget.onJumpToPost!(target),
      borderRadius: BorderRadius.circular(DesignTokens.radiusS),
      // 48dp high to tap (it was ~24).
      child: ConstrainedBox(
        constraints:
            const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.subdirectory_arrow_right,
                size: textTheme.bodySmall?.fontSize ?? 12, color: color),
            SizedBox(width: DesignTokens.spacingXS),
            if (username != null && username.isNotEmpty) ...[
              UserAvatar(
                username: username,
                iconUrl: widget.post.replyToIconUrl,
                radius: 8,
              ),
              SizedBox(width: DesignTokens.spacingXS),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPostHeader(BuildContext context) {
    return PostListItemHeader(
      siteContext: widget.siteContext,
      post: widget.post,
      onAvatarTap: widget.onAvatarTap,
      onMenuSelected: _onMenuSelected,
      buildPopupMenuItems: _buildPopupMenuItems,
      context: context,
      postActionsHandler: _postActionsHandler,
      onRefresh: widget.actions?.onRefresh,
    );
  }

  Widget _buildPostContent(BuildContext context, _PostContentData data,
      ColorScheme colorScheme, TextTheme textTheme) {
    final callbacks = PostContentCallbacks(
      // This forum's pages open on the app's own screens; another post of
      // this topic is scrolled to in place, as the web does.
      onUrlTap: (url) => DiscourseLinkHandler.open(
        context,
        widget.siteContext,
        url,
        currentTopicId: widget.post.topicId,
        onJumpToPost: widget.onJumpToPost,
      ),
      onImageTap: (String imageUrl, BuildContext context, String heroTag) {
        if (widget.actions?.onShowImage != null) {
          widget.actions!.onShowImage!(imageUrl, context, heroTag);
        } else {
          AppLogger.debug('No onShowImage action defined');
        }
      },
      onMentionTap: (username) => showUserCard(
        context,
        siteContext: widget.siteContext,
        username: username,
        topicId: int.tryParse(widget.post.topicId),
      ),
    );
    // No padding of its own under the body: PostListItemSocial opens with
    // 12dp, and the body no longer ends in a paragraph margin. Text posts
    // had 24dp here as well, ~60dp between the last line and the actions.
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          DesignTokens.spacingL, 0.0, DesignTokens.spacingL, 0.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // discourse-post-voting vertical arrows. Only renders on
          // posts in Q&A-style topics where the plugin populated
          // post_voting_* fields on the JSON.
          if (_vote != null) ...[
            Padding(
              padding: EdgeInsets.only(bottom: DesignTokens.spacingS),
              child: Align(
                alignment: Alignment.centerLeft,
                child: PostVoteColumn(
                  postId: widget.post.id,
                  vote: _vote!,
                  isLoggedIn: widget.siteContext.isLoggedIn,
                  onVoteChanged: (next) {
                    setState(() {
                      _vote = next;
                      widget.post.vote = next;
                    });
                  },
                ),
              ),
            ),
          ],
          // Discourse "solved" banner: shown on the post that was
          // marked as the accepted answer for this topic.
          if (widget.post.isSolution) ...[
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: DesignTokens.spacingS,
                vertical: DesignTokens.spacingXS,
              ),
              margin: EdgeInsets.only(bottom: DesignTokens.spacingS),
              decoration: BoxDecoration(
                color: ForumColors.of(context).success.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(DesignTokens.radiusXS),
                border: Border.all(
                  color: ForumColors.of(context).success.withValues(alpha: 0.45),
                  width: 0.75,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle,
                    color: ForumColors.of(context).success,
                    size: DesignTokens.iconSizeS,
                  ),
                  const SizedBox(width: DesignTokens.spacingXS),
                  Text(
                    AppLocalizations.of(context)!.solution,
                    style: textTheme.labelMedium?.copyWith(
                      color: ForumColors.of(context).success,
                    ),
                  ),
                ],
              ),
            ),
          ],
          // Show topic title for the first post (topic starter)
          if (widget.post.postNumber == 1 && widget.topicTitle.isNotEmpty) ...[
            // The page's headline: titleLarge, as the app bar sets the
            // same title (it was 16sp w700, smaller than the bar's). Led,
            // as on web, by the topic's status icons: closed, pinned,
            // unlisted.
            TopicStatusBuilder(
              siteContext: widget.siteContext,
              topicId: widget.threadId,
              builder: (context, status) => Text.rich(
                TextSpan(children: [
                  ...topicStatusSpans(context, status,
                      size: MediaQuery.textScalerOf(context).scale(
                          (textTheme.titleLarge?.fontSize ?? 22) * 0.8)),
                  TextSpan(text: withEmojiShortcodes(widget.topicTitle)),
                ]),
                style: textTheme.titleLarge?.copyWith(
                  color: colorScheme.onSurface,
                ),
              ),
            ),
            // A message has no category: who is on it goes here instead.
            if (DiscourseMessageDetails.forTopic(widget.threadId)
                case final message?)
              MessageParticipantsRow(
                siteContext: widget.siteContext,
                topicId: widget.threadId,
                details: message,
                onChanged: widget.actions?.onRefresh,
                padding: const EdgeInsets.only(top: DesignTokens.spacingXS),
              )
            // Where the topic lives. The page named the topic and
            // nothing else, so the one thing Discourse organises
            // everything by was invisible until you went back out.
            else if (widget.topicCategory.isNotEmpty ||
                widget.topicTags.isNotEmpty)
              TopicTaxonomyChips(
                siteContext: widget.siteContext,
                categoryId: widget.forumId ?? '',
                categoryName: widget.topicCategory,
                tags: widget.topicTags,
                large: true,
                padding: const EdgeInsets.only(top: DesignTokens.spacingS),
              ),
            const SizedBox(height: DesignTokens.spacingM),
          ],
          // "in reply to X" — Discourse's defining reading affordance. Without
          // it a branching topic renders as one flat run and a reader cannot
          // tell who is answering whom.
          //
          // Suppressed when the target is the post directly above, mirroring
          // Discourse's own `suppress_reply_directly_above`: in that case the
          // parent is already on screen and the label is noise on every row.
          if (widget.post.replyToPostNumber != null &&
              widget.post.replyToPostNumber !=
                  (widget.post.postNumber ?? 0) - 1) ...[
            _buildReplyToIndicator(context, colorScheme, textTheme),
            const SizedBox(height: DesignTokens.spacingS),
          ],
          // Polls are drawn where the author put them, by RichTextContent
          // (see _pollWidget). Only a topic poll whose post body has no
          // poll markup to stand in for (should not happen on Discourse)
          // still gets the card above the text.
          if (widget.post.postNumber == 1 &&
              widget.poll != null &&
              widget.onVoteSuccess != null &&
              !data.html.contains('data-poll-name')) ...[
            ThreadPollCard(
              poll: widget.poll!,
              topicId: widget.threadId,
              siteContext: widget.siteContext,
              onVoteSuccess: widget.onVoteSuccess!,
            ),
            const SizedBox(height: DesignTokens.spacingM),
          ],
          // Translation indicator badge - show "Translating..." or "Translated"
          if (widget.isTranslating || widget.translatedContent != null) ...[
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: DesignTokens.spacingS,
                vertical: DesignTokens.spacingXS / 2,
              ),
              margin: EdgeInsets.only(bottom: DesignTokens.spacingS),
              decoration: BoxDecoration(
                color: widget.isTranslating && widget.translatedContent == null
                    ? colorScheme.secondaryContainer.withValues(alpha: 0.5)
                    : colorScheme.primaryContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(DesignTokens.radiusXS),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.isTranslating &&
                      widget.translatedContent == null) ...[
                    SizedBox(
                      width: DesignTokens.iconSizeXS,
                      height: DesignTokens.iconSizeXS,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: colorScheme.secondary,
                      ),
                    ),
                  ] else ...[
                    Icon(
                      Icons.translate_rounded,
                      size: DesignTokens.iconSizeXS,
                      color: colorScheme.primary,
                    ),
                  ],
                  const SizedBox(width: DesignTokens.spacingXS),
                  Text(
                    widget.isTranslating && widget.translatedContent == null
                        ? AppLocalizations.of(context)!.translating
                        : AppLocalizations.of(context)!.translated,
                    style: textTheme.labelMedium?.copyWith(
                      color: widget.isTranslating &&
                              widget.translatedContent == null
                          ? colorScheme.secondary
                          : colorScheme.primary,
                      fontWeight: DesignTokens.fontWeightMedium,
                    ),
                  ),
                ],
              ),
            ),
          ],
          // Discourse posts arrive as server-rendered HTML in the
          // `cooked` field, so we render it directly with flutter_html
          // via RichTextContent, which also draws the embeds in place.
          _moderatorTint(
            colorScheme,
            RichTextContent(
              siteContext: widget.siteContext,
              content: data.html,
              callbacks: callbacks,
              pollBuilder: _pollWidget,
              webUrl: _webUrl,
            ),
          ),
          if (data.attachments.isNotEmpty) ...[
            const SizedBox(height: DesignTokens.spacingS),
            PostListItemAttachment(
              attachments: data.attachments,
              actions: widget.actions,
              context: context,
              isInline: false,
              title: AppLocalizations.of(context)!.attachments,
            ),
          ],
          if (data.inlineAttachments.isNotEmpty) ...[
            const SizedBox(height: DesignTokens.spacingS),
            PostListItemAttachment(
              attachments: data.inlineAttachments,
              actions: widget.actions,
              context: context,
            ),
          ],
          // Reactions, as on Discourse web: the summary of everyone's (a
          // tap lists who) beside the react button (a tap likes or removes
          // the reader's reaction, a long press opens the picker). On
          // forums without the reactions plugin the proxy synthesizes one
          // heart entry from the like count, so the same row serves both.
          PostListItemSocial(
            post: widget.post,
            likeCooldownSeconds: LikeCooldown.secondsLeft(widget.post.id),
            reactions: _reactions,
            reactionSiteContext: widget.siteContext,
            mainReaction: _mainReaction,
            canAct: _canAct,
            hasMoreReactions: _hasMoreReactions,
            onShowReactors: _showReactionUsers,
            isLoggedIn: widget.siteContext.isLoggedIn,
            onReact: _onReactTap,
            onMoreReactions: _openReactionPicker,
            isBookmarked: _isBookmarked,
            onBookmark: _handleBookmarkAction,
            // Long-press opens the Discourse bookmark-reminder sheet
            // (create with reminder / edit reminder / remove).
            onLongPressBookmark: _handleBookmarkLongPress,
            leading: _buildRepliesToggle(context, colorScheme, textTheme),
            trailing: (widget.siteContext.isLoggedIn &&
                    (_postsController.threadDataOutput.value?.topic.canReply ??
                        false))
                ? _buildReplyButtonWithMenu(context, colorScheme, textTheme)
                : null,
          ),
          _buildReplyPreviews(colorScheme, textTheme),
        ],
      ),
    );
  }

  // Posts are full-width; one 1dp full-strength rule between them, the
  // same weight as the app's other dividers (was 2dp at 30%).
  Widget _buildBottomDivider(ColorScheme colorScheme) {
    return Divider(
      height: 1,
      thickness: 1,
      color: colorScheme.outlineVariant,
    );
  }

  @override
  Widget build(BuildContext context) => DiscourseHiddenMember(
        forumUrl: widget.siteContext.site.url,
        userId: widget.post.authorId,
        username: widget.post.authorName,
        child: Builder(builder: _buildPost),
      );

  Widget _buildPost(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    // A post that records an action (closed, pinned, invited…) is one line,
    // as on the web, not a post with an author and an empty body.
    if (widget.post.actionCode != null) {
      return SmallActionNotice(
        post: widget.post,
        siteContext: widget.siteContext,
        onAvatarTap: widget.onAvatarTap == null
            ? null
            : () => widget.onAvatarTap!(widget.post.authorId, widget.post.authorName),
      );
    }
    // Parsed once per post instance, not per frame: the parse is a full
    // HTML DOM build plus six selector sweeps, and this build runs for
    // every visible post whenever the list rebuilds.
    final data = _contentData ??= _extractPostContentData();

    // Determine background color based on highlight state
    // Use a more visible highlight color
    final backgroundColor = widget.isHighlighted
        ? colorScheme.primaryContainer.withValues(alpha: 0.4)
        : colorScheme.surface;

    // Only the highlighted post animates; every other post used to carry
    // an AnimatedContainer (a ticker each) for a fade it never showed.
    final body = Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPostHeader(context),
          _buildPostContent(context, data, colorScheme, textTheme),
          // Accepted answer panel, first post only — the same condition Discourse's
          // own plugin uses (post_number === 1 && topic.accepted_answer) and the same
          // position (immediately after the cooked content).
          if (widget.post.postNumber == 1 && widget.acceptedAnswer != null)
            // Bottom gap: the topic summary's rule follows, and would
            // otherwise sit on the card's edge.
            Padding(
              padding: EdgeInsets.fromLTRB(DesignTokens.spacingL, 0,
                  DesignTokens.spacingL, DesignTokens.spacingM),
              child: SolutionSummaryCard(
                siteContext: widget.siteContext,
                answer: widget.acceptedAnswer!,
                onJumpToAnswer: widget.onJumpToAcceptedAnswer == null
                    ? null
                    : () => widget.onJumpToAcceptedAnswer!(
                        widget.acceptedAnswer!.postNumber),
              ),
            ),
          if (widget.showBottomDivider) _buildBottomDivider(colorScheme),
        ],
      ),
    );
    // A post the community flagged and hid is shown faded, as on the web
    // (viewers who may not see it get Discourse's notice as its body).
    final shown = widget.post.isHidden ? Opacity(opacity: 0.5, child: body) : body;
    if (widget.isHighlighted) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
        color: backgroundColor,
        child: shown,
      );
    }
    return ColoredBox(color: backgroundColor, child: shown);
  }

  /// The post on the web (Discourse's `/p/{id}` short link).
  String get _webUrl {
    var base = widget.siteContext.site.url;
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return '$base/p/${widget.post.id}';
  }

  /// A moderator's official post (Discourse post_type 2) has its body set
  /// off with the highlight colour, as on the web.
  Widget _moderatorTint(ColorScheme colorScheme, Widget content) {
    if (!widget.post.isModeratorAction) return content;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(DesignTokens.spacingS),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          const Color(0xFFFFD54F).withValues(alpha: dark ? 0.12 : 0.22),
          colorScheme.surface,
        ),
        borderRadius: BorderRadius.circular(DesignTokens.radiusXS),
      ),
      child: content,
    );
  }

  /// The live poll named [name] in this post, for RichTextContent to draw
  /// where the body places it. The first post's topic poll comes from the
  /// thread (kept current by the mini poll bar too) when it is this post's;
  /// any other poll from the post itself, updated in place after a vote.
  /// Names alone do not identify a poll: most are "poll".
  Widget? _pollWidget(String name) {
    final candidate = widget.poll;
    final topicPoll = widget.post.postNumber == 1 &&
            candidate != null &&
            candidate.pollId == name &&
            (candidate.postId == null || candidate.postId == widget.post.id)
        ? candidate
        : null;
    final polls = widget.post.polls;
    final index = polls.indexWhere((p) => p.pollId == name);
    final poll = topicPoll ?? (index < 0 ? null : polls[index]);
    if (poll == null) return null;
    return ThreadPollCard(
      key: ValueKey('poll-${widget.post.id}-$name'),
      poll: poll,
      topicId: widget.threadId,
      siteContext: widget.siteContext,
      onVoteSuccess: (updated) {
        final i = widget.post.polls.indexWhere((p) => p.pollId == name);
        if (i >= 0) {
          final next = List.of(widget.post.polls)..[i] = updated;
          widget.post.polls = next;
        }
        if (topicPoll != null) widget.onVoteSuccess?.call(updated);
        if (mounted) setState(() {});
      },
    );
  }

  Widget _buildReplyButtonWithMenu(
      BuildContext context, ColorScheme colorScheme, TextTheme textTheme) {
    // Phase 5.29 — Reply uses the same PostActionButton recipe as
    // Like and Bookmark (48×48 target, text-scaled icon), emphasized as
    // the row's primary action, last in the row as on web. Tap opens the
    // Reply / Reply-with-Quote chooser dialog; there's no active state.
    return PostActionButton(
      icon: Icons.reply_rounded,
      emphasized: true,
      semanticLabel: AppLocalizations.of(context)!.kit.reply,
      onTap: () {
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              title: Text(
                AppLocalizations.of(context)!.replyOptions,
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading:
                        Icon(Icons.reply_rounded, color: colorScheme.primary),
                    title: Text(
                      AppLocalizations.of(context)!.kit.reply,
                      style: textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      _handleReply();
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.format_quote_rounded,
                        color: colorScheme.primary),
                    title: Text(
                      AppLocalizations.of(context)!.replyWithQuote,
                      style: textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurface,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      _handleQuote();
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // Handles menu item selection for the post header
  void _onMenuSelected(String value) {
    switch (value) {
      case 'edit':
        _handleEdit();
        break;
      case 'delete':
        _handleDelete();
        break;
      case 'report':
        _handleReport();
        break;
      case 'share':
        _handleShare();
        break;
      case 'copy_link':
        _handleCopyLink();
        break;
      case 'history':
        _handleViewHistory();
        break;
      case 'accept_answer':
      case 'unaccept_answer':
        _handleToggleAcceptAnswer();
        break;
      case 'make_wiki':
        _handleToggleWiki(true);
        break;
      case 'remove_wiki':
        _handleToggleWiki(false);
        break;
      default:
        final i = value.startsWith('host:') ? int.tryParse(value.substring(5)) : null;
        if (i != null && i < _hostActions.length) {
          unawaited(_hostActions[i].onSelected(context));
        }
    }
  }

  List<DiscourseMemberAction> _hostActions = const [];

  DiscourseMember get _member => DiscourseMember(
        siteContext: widget.siteContext,
        place: DiscourseMemberPlace.post,
        username: widget.post.authorName,
        userId: widget.post.authorId,
        name: widget.post.authorDisplayName,
        avatarUrl: widget.post.authorIconUrl,
        contentUrl: _postUrl,
        contentText: stripHtmlToText(widget.post.content),
        flag: widget.post.canReport ? _handleReport : null,
      );

  // Builds the popup menu items for the post header
  List<PopupMenuEntry<String>> _buildPopupMenuItems(BuildContext context) {
    final items = <PopupMenuEntry<String>>[];
    // Share and Copy link come first and are offered to everyone,
    // logged in or not — web puts a share control on every post, and
    // without it the app had no way to link to a specific reply. Only
    // hidden when the post carries no number to link to.
    if (_postUrl != null) {
      items.add(
        PopupMenuItem<String>(
          value: 'share',
          child: Row(
            children: [
              Icon(Icons.share_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Text(AppLocalizations.of(context)!.kit.share),
            ],
          ),
        ),
      );
      items.add(
        PopupMenuItem<String>(
          value: 'copy_link',
          child: Row(
            children: [
              Icon(Icons.link,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Text(AppLocalizations.of(context)!.copyLink),
            ],
          ),
        ),
      );
    }
    // discourse-solved: mark or unmark this reply as the topic's solution.
    // Offered only where the server says this reader may (the topic's
    // owner and staff: the plugin's per-post `can_accept_answer`), which
    // covers unmarking too — web gates its unaccept button the same way.
    if (widget.siteContext.isLoggedIn && widget.post.canAcceptAnswer) {
      final solved = widget.post.isSolution;
      final l10n = AppLocalizations.of(context)!;
      items.add(
        PopupMenuItem<String>(
          value: solved ? 'unaccept_answer' : 'accept_answer',
          child: Row(
            children: [
              Icon(solved ? Icons.remove_done : Icons.check_circle_outline,
                  color: solved
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : ForumColors.of(context).success),
              const SizedBox(width: DesignTokens.spacingM),
              // Wraps rather than overflows: the menu is at most 280dp,
              // and "Lösungsmarkierung entfernen" at a large text size is
              // wider than that.
              Flexible(
                child: Text(
                    solved ? l10n.unmarkAsSolution : l10n.markAsSolution),
              ),
            ],
          ),
        ),
      );
    }
    if (widget.siteContext.isLoggedIn && widget.post.canEdit) {
      items.add(
        PopupMenuItem<String>(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.edit,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Text(AppLocalizations.of(context)!.kit.edit),
            ],
          ),
        ),
      );
    }
    if (widget.siteContext.isLoggedIn && widget.post.canDelete) {
      items.add(
        PopupMenuItem<String>(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete,
                  color: Theme.of(context).colorScheme.error),
              const SizedBox(width: DesignTokens.spacingM),
              Text(AppLocalizations.of(context)!.kit.delete),
            ],
          ),
        ),
      );
    }
    _hostActions = hostMemberActions(context, _member);
    for (var i = 0; i < _hostActions.length; i++) {
      items.add(
        PopupMenuItem<String>(
          value: 'host:$i',
          child: Row(
            children: [
              Icon(_hostActions[i].icon,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Flexible(child: Text(_hostActions[i].label)),
            ],
          ),
        ),
      );
    }
    if (widget.post.canReport) {
      items.add(
        PopupMenuItem<String>(
          value: 'report',
          child: Row(
            children: [
              Icon(Icons.flag,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Text(AppLocalizations.of(context)!.flagAction),
            ],
          ),
        ),
      );
    }
    // Discourse wiki toggle — a single direction-aware item driven by
    // FCPost.isWiki (the server still rejects non-staff/TL3 with a
    // clean message).
    if (widget.siteContext.isLoggedIn &&
        widget.post.canEdit &&
        widget.actions?.onToggleWiki != null) {
      final isWiki = widget.post.isWiki;
      items.add(
        PopupMenuItem<String>(
          value: isWiki ? 'remove_wiki' : 'make_wiki',
          child: Row(
            children: [
              Icon(isWiki ? Icons.edit_off : Icons.edit_note,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Text(isWiki
                  ? AppLocalizations.of(context)!.postRemoveWiki
                  : AppLocalizations.of(context)!.postMakeWiki),
            ],
          ),
        ),
      );
    }
    // Edit history — only for posts that were actually edited
    // (FCPost.editVersion > 1; Discourse's `version` starts at 1 and
    // bumps on each public revision).
    if (widget.actions?.onViewHistory != null &&
        (widget.post.editVersion ?? 1) > 1) {
      items.add(
        PopupMenuItem<String>(
          value: 'history',
          child: Row(
            children: [
              Icon(Icons.history,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(width: DesignTokens.spacingM),
              Text(AppLocalizations.of(context)!.editHistory),
            ],
          ),
        ),
      );
    }
    return items;
  }

  /// This post's address on the forum's website — what its own share
  /// button gives: `/t/{slug}/{topic_id}/{post_number}`, or the topic's
  /// address for the first post. The slug comes from the topic payload that
  /// loaded this thread ([DiscourseTopicSlugs]). Null when the post has no
  /// number, which is the one case there is nothing to link to.
  String? get _postUrl {
    final number = widget.post.postNumber;
    final topicId = widget.post.topicId;
    if (number == null || number <= 0 || topicId.isEmpty) return null;
    final base = widget.siteContext.site.url;
    if (base.isEmpty) return null;
    return DiscourseLink.webUrl(base,
        topicId: topicId,
        slug: DiscourseTopicSlugs.of(base, topicId),
        postNumber: number);
  }

  void _handleShare() async {
    final url = _postUrl;
    if (url == null) return;
    await UrlUtils.shareUrl(url);
  }

  void _handleCopyLink() async {
    final url = _postUrl;
    if (url == null) return;
    await UrlUtils.copyUrlToClipboard(url);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context)!.linkCopied)),
    );
  }

  void _handleQuote() async {
    if (widget.actions?.onQuote != null) {
      AppLogger.debug('Post Quote action: ${widget.post.id}');
      await widget.actions!.onQuote!(
          widget.post.id, widget.post.authorName, widget.post.content);
    }
  }

  void _handleReply() async {
    AppLogger.debug('Post Reply action: ${widget.post.id}');
    if (widget.actions?.onReply != null) {
      await widget.actions!.onReply!(widget.post.id);
    }
  }

  void _handleEdit() async {
    AppLogger.debug('Post Edit action: ${widget.post.id}');
    if (widget.actions?.onEdit != null) {
      await widget.actions!.onEdit!(widget.post.id, widget.post.content);
    }
  }

  void _handleDelete() async {
    AppLogger.debug('Post Delete action: ${widget.post.id}');
    if (widget.actions?.onDelete != null) {
      await widget.actions!.onDelete!(widget.post.id);
    }
  }

  Future<void> _handleReport() async {
    AppLogger.debug('Post Report action: ${widget.post.id}');
    if (widget.actions?.onReport != null) {
      await widget.actions!.onReport!(widget.post.id);
    }
  }

  void _handleViewHistory() async {
    AppLogger.debug('Post View History action: ${widget.post.id}');
    if (widget.actions?.onViewHistory != null) {
      await widget.actions!.onViewHistory!(widget.post.id);
    }
  }

  void _handleToggleWiki(bool wiki) async {
    AppLogger.debug('Post Toggle Wiki action: ${widget.post.id} → $wiki');
    if (widget.actions?.onToggleWiki != null) {
      await widget.actions!.onToggleWiki!(widget.post.id, wiki);
    }
  }

  /// Toggle bookmark on the current post via IFCBookmarkProxy
  /// (Phase 5.33 — was a DiscoursePostProxy sidecar pre-lift).
  /// Optimistically flips state; reverts on failure.
  void _handleBookmarkAction() async {
    if (_bookmarkInFlight) return;
    final wasBookmarked = _isBookmarked;
    setState(() {
      _isBookmarked = !wasBookmarked;
      _bookmarkInFlight = true;
    });
    final proxy = SiteProxyService.getBookmarkProxy();
    bool ok;
    String? errText;
    try {
      if (wasBookmarked) {
        final result = await proxy.removePostBookmarkAsync(widget.post.id);
        ok = result.result;
        errText = result.resultText;
      } else {
        final result = await proxy.addPostBookmarkAsync(widget.post.id);
        ok = result.result;
        errText = result.resultText;
      }
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      if (!ok) {
        // Revert on failure.
        _isBookmarked = wasBookmarked;
      } else {
        // Mirror the new value back onto the FCPost so reopening
        // the thread continues to reflect the latest state.
        widget.post.bookmarked = _isBookmarked;
      }
      _bookmarkInFlight = false;
    });
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errText?.isNotEmpty == true
              ? errText!
              : (wasBookmarked
                  ? AppLocalizations.of(context)!.postBookmarkRemoveFailed
                  : AppLocalizations.of(context)!.postBookmarkFailed)),
        ),
      );
    }
  }

  /// Long-press on the bookmark button: Discourse-native bookmark
  /// reminders. Not bookmarked → "Bookmark with reminder" preset sheet
  /// (create). Already bookmarked → chooser between editing the
  /// reminder and removing the bookmark. Quick tap keeps the plain
  /// toggle in [_handleBookmarkAction].
  Future<void> _handleBookmarkLongPress() async {
    if (!widget.siteContext.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.pleaseLogInToBookmark)),
      );
      return;
    }
    if (_bookmarkInFlight) return;
    final proxy = SiteProxyService.getBookmarkProxy();
    if (proxy is! DiscourseBookmarkProxy) {
      // Reminders are Discourse-only; fall back to the plain toggle.
      _handleBookmarkAction();
      return;
    }
    if (!_isBookmarked) {
      final choice = await BookmarkReminderSheet.show(context);
      if (choice == null || !mounted) return;
      await _createBookmarkWithReminder(proxy, choice.reminderAt);
      return;
    }
    // Already bookmarked: offer edit-reminder / remove.
    final colorScheme = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.alarm, color: colorScheme.primary),
              title: Text(AppLocalizations.of(context)!.editReminder),
              onTap: () => Navigator.pop(sheetContext, 'edit'),
            ),
            ListTile(
              leading: Icon(Icons.bookmark_remove_outlined,
                  color: colorScheme.error),
              title: Text(AppLocalizations.of(context)!.removeBookmark),
              onTap: () => Navigator.pop(sheetContext, 'remove'),
            ),
            const SizedBox(height: DesignTokens.spacingS),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'remove') {
      _handleBookmarkAction(); // existing optimistic un-bookmark path
    } else if (action == 'edit') {
      await _editBookmarkReminder(proxy);
    }
  }

  /// Create the bookmark with an optional reminder. Same optimistic
  /// flip + in-flight guard + revert-on-failure shape as
  /// [_handleBookmarkAction].
  Future<void> _createBookmarkWithReminder(
      DiscourseBookmarkProxy proxy, DateTime? reminderAt) async {
    if (_bookmarkInFlight) return;
    final postId = int.tryParse(widget.post.id);
    if (postId == null) return;
    setState(() {
      _isBookmarked = true;
      _bookmarkInFlight = true;
    });
    bool ok;
    String? errText;
    try {
      final result = await proxy.createBookmarkAsync(
        postId: postId,
        reminderAt: reminderAt,
        // Discourse's default for reminder bookmarks: keep the
        // bookmark, clear reminder_at once the reminder fires.
        autoDeletePreference:
            reminderAt != null ? DiscourseBookmarkAutoDelete.clearReminder : null,
      );
      ok = result.result;
      errText = result.resultText;
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      if (!ok) {
        _isBookmarked = false; // revert
      } else {
        widget.post.bookmarked = true;
      }
      _bookmarkInFlight = false;
    });
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(errText?.isNotEmpty == true
              ? errText!
              : AppLocalizations.of(context)!.postBookmarkFailed),
        ),
      );
    }
  }

  /// Edit the reminder on an existing bookmark. FCPost only carries the
  /// `bookmarked` flag, so resolve the bookmark row (id + current
  /// reminder/note) from the user's bookmark list first. The update
  /// endpoint overwrites rather than patches, so the existing note is
  /// passed back through untouched.
  Future<void> _editBookmarkReminder(DiscourseBookmarkProxy proxy) async {
    final messenger = ScaffoldMessenger.of(context);
    final entry = await _findBookmarkEntry(proxy);
    if (!mounted) return;
    if (entry == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.couldNotFindBookmark)),
      );
      return;
    }
    final choice = await BookmarkReminderSheet.show(
      context,
      title: AppLocalizations.of(context)!.editReminder,
      currentReminderAt: entry.reminderAt,
    );
    if (choice == null || !mounted) return;
    final result = await proxy.updateBookmarkAsync(
      entry.id,
      reminderAt: choice.reminderAt, // omitting clears — intended for "No reminder"
      name: entry.name, // overwrite semantics: resend the note
      autoDeletePreference: choice.reminderAt != null
          ? DiscourseBookmarkAutoDelete.clearReminder
          : null,
    );
    if (!mounted) return;
    if (!result.result) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(result.resultText?.isNotEmpty == true
              ? result.resultText!
              : AppLocalizations.of(context)!.postBookmarkReminderUpdateFailed),
        ),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(choice.reminderAt != null
              ? AppLocalizations.of(context)!.postBookmarkReminderSet
              : AppLocalizations.of(context)!.postBookmarkReminderCleared),
        ),
      );
    }
  }

  /// Scan the user's bookmark list for this post's bookmark row.
  /// Page-capped like DiscourseBookmarkProxy.removePostBookmarkAsync's
  /// lookup so a huge list can't loop forever.
  Future<FCBookmark?> _findBookmarkEntry(
      DiscourseBookmarkProxy proxy) async {
    final postId = int.tryParse(widget.post.id);
    if (postId == null) return null;
    const maxPages = 25;
    for (var page = 0; page < maxPages; page++) {
      final result = await proxy.getBookmarksWithRemindersAsync(page: page);
      if (!result.result || result.entries.isEmpty) return null;
      for (final entry in result.entries) {
        if (entry.bookmarkableType == 'Post' &&
            entry.bookmarkableId == postId) {
          return entry;
        }
      }
      if (!result.hasMore) return null;
    }
    return null;
  }

  /// Phase 5.31 — toggle the topic's accepted-answer state for this
  /// post. Routes through `IFCPostProxy.acceptAnswerAsync` /
  /// `unacceptAnswerAsync` (the SDK-aligned interface — no
  /// Discourse-only sidecar). Optimistic flip with revert on
  /// failure; surfaces the proxy's `resultText` in a snackbar so
  /// the "plugin not installed" case reads clearly.
  Future<void> _handleToggleAcceptAnswer() async {
    if (!widget.siteContext.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.pleaseLogInToMarkAnswers)),
      );
      return;
    }
    final wasSolution = widget.post.isSolution;
    setState(() {
      widget.post.isSolution = !wasSolution;
    });
    final messenger = ScaffoldMessenger.of(context);
    final proxy = SiteProxyService.getPostProxy();
    try {
      final result = wasSolution
          ? await proxy.unacceptAnswerAsync(widget.post.id)
          : await proxy.acceptAnswerAsync(widget.post.id);
      if (!mounted) return;
      if (result.result) {
        // The change reaches beyond this post: the opening post's
        // solution card, and the post that was the solution before (the
        // server unmarks it). Reload so they follow, as web updates the
        // whole topic.
        widget.actions?.onRefresh?.call();
      } else {
        setState(() {
          widget.post.isSolution = wasSolution;
        });
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              result.resultText?.isNotEmpty == true
                  ? result.resultText!
                  : (wasSolution
                      ? AppLocalizations.of(context)!.solutionUnmarkFailed
                      : AppLocalizations.of(context)!.solutionMarkFailed),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        widget.post.isSolution = wasSolution;
      });
      messenger.showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.kit.error(e.toString()))),
      );
    }
  }

  void _startCooldownTicker() {
    _cooldownTicker?.cancel();
    _cooldownTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (!LikeCooldown.isCoolingDown(widget.post.id)) {
        timer.cancel();
        _cooldownTicker = null;
      }
      setState(() {});
    });
  }

  String get _siteUrl => widget.siteContext.site.url;

  /// The reaction a like stands for on this forum (`heart` unless it chose
  /// another).
  String get _mainReaction => DiscourseValidReactions.mainReaction(_siteUrl);

  /// Whether the forum offers more than the like. Unknown counts as yes:
  /// the picker then finds out.
  bool get _hasMoreReactions {
    final known = DiscourseValidReactions.forSite(_siteUrl);
    return known == null || known.length > 1;
  }

  FCPostReaction? get _mine => viewerReactionOf(_reactions);

  /// The reader reacted and Discourse no longer lets them change it (its
  /// undo window, `post_undo_action_window_mins`, 10 by default).
  bool get _locked {
    final mine = _mine;
    return mine != null && !mine.canUndo;
  }

  bool _requireSignIn() {
    if (widget.siteContext.isLoggedIn) return true;
    SnackbarHelper.showInfo(context, AppLocalizations.of(context)!.pleaseLogInToReact);
    return false;
  }

  /// Tap on the react button: like, or remove the reader's reaction, as a
  /// click on the web's button does; once it can no longer be changed, say
  /// so instead of sending a request the server refuses.
  void _onReactTap() {
    if (!_requireSignIn()) return;
    final mine = _mine;
    if (mine != null && !mine.canUndo) {
      SnackbarHelper.showInfo(context, AppLocalizations.of(context)!.reactionLockedMessage);
      return;
    }
    // ignore: discarded_futures
    _toggleReaction(mine?.id ?? _mainReaction, fromButton: true);
  }

  /// Long press on the react button, or the button in the who-reacted
  /// sheet: the picker, which hands back the reaction to toggle.
  Future<void> _openReactionPicker() async {
    if (!_requireSignIn()) return;
    final chosen = await ReactionPickerSheet.show(
      context: context,
      siteContext: widget.siteContext,
      reactions: _reactions,
      locked: _locked,
    );
    if (!mounted || chosen == null) return;
    await _toggleReaction(chosen);
  }

  /// A tap on the reactions summary: who reacted, and with what.
  void _showReactionUsers() {
    final signedIn = widget.siteContext.isLoggedIn;
    final mayChange = _mine != null ? !_locked : _canAct;
    ReactionUsersSheet.show(
      context: context,
      siteContext: widget.siteContext,
      postId: widget.post.id,
      reactions: _reactions,
      // The way to the picker without a long press; a forum with nothing
      // but the like has the heart for that.
      onReact: signedIn && mayChange && _hasMoreReactions ? _openReactionPicker : null,
    );
  }

  /// Applies [reactionId] (the reader's own again removes it) at once, then
  /// sends it; the server's answer replaces the guess, and a refusal puts
  /// the reactions back and says why.
  Future<void> _toggleReaction(String reactionId, {bool fromButton = false}) async {
    if (_reactionInFlight) return;
    final l10n = AppLocalizations.of(context)!;
    final postId = widget.post.id;
    if (LikeCooldown.isCoolingDown(postId)) {
      SnackbarHelper.showInfo(context, l10n.reactAgainInSeconds(LikeCooldown.secondsLeft(postId)));
      _startCooldownTicker();
      return;
    }
    final before = _reactions;
    final mine = viewerReactionOf(before);
    final isNewLike = mine == null && reactionId == _mainReaction;
    setState(() {
      _reactionInFlight = true;
      _reactions = toggledReactions(before, reactionId);
    });
    // ignore: discarded_futures
    HapticFeedback.selectionClick();

    final proxy = SiteProxyService.getPostProxy();
    final result = proxy is DiscoursePostProxy
        // Whether to like or unlike, for forums without the plugin.
        ? await proxy.toggleReactionAsync(postId, reactionId, viewerReacted: mine != null)
        : await proxy.toggleReactionAsync(postId, reactionId);
    if (!mounted) return;

    if (result.result) {
      final after = result.reactions;
      setState(() {
        _reactionInFlight = false;
        _reactions = after;
        widget.post.reactions = after;
        if (viewerReactionOf(after) == null) _canAct = true;
      });
      DiscourseLiveReactions.noteOwnChange(_siteUrl, postId);
      DiscourseLiveReactions.publish(
          DiscourseReactionUpdate(siteUrl: _siteUrl, postId: postId, reactions: after));
      if (isNewLike && fromButton) {
        // ignore: discarded_futures
        _maybeShowHoldTip();
      }
      return;
    }

    final cooldown = LikeCooldown.noteFromLastResponse(widget.siteContext, postId);
    setState(() {
      _reactionInFlight = false;
      _reactions = before;
    });
    if (cooldown != null) {
      _startCooldownTicker();
      SnackbarHelper.showInfo(context, l10n.reactAgainInSeconds(LikeCooldown.secondsLeft(postId)));
    } else {
      final text = result.resultText;
      SnackbarHelper.showError(
          context, text != null && text.isNotEmpty ? text : l10n.reactionUpdateFailed);
    }
  }

  void _onLiveReactions(DiscourseReactionUpdate update) {
    if (!mounted || _reactionInFlight) return;
    if (update.postId != widget.post.id || update.siteUrl != _siteUrl) return;
    setState(() {
      _reactions = update.reactions;
      widget.post.reactions = update.reactions;
    });
  }

  static const String holdTipKey = 'reaction_hold_tip_shown';

  /// After the reader's first like with the button, once: the long press
  /// that opens the other reactions is not something anyone guesses.
  Future<void> _maybeShowHoldTip() async {
    if (!_hasMoreReactions) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(holdTipKey) == true) return;
      await prefs.setBool(holdTipKey, true);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    SnackbarHelper.showInfo(context, AppLocalizations.of(context)!.reactionHoldTip);
  }
}
