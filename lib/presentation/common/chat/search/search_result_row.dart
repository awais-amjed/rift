import 'package:material_ui/material_ui.dart';

import '../../../../data/classes/search_hit.dart';
import '../../../../data/constants.dart';
import '../../../../logic/services/conversation_time.dart';
import '../../../../logic/services/search/search_mention_names.dart';
import '../../../theme/app_text.dart';
import '../../../theme/custom_colors.dart';
import '../../../theme/theme_context.dart';
import '../../status_chip.dart';
import '../message_row/message_row_avatar.dart';
import '../only_here_message_view.dart';
import 'search_snippet.dart';

/// One search result, laid out like the message it is: avatar, name, where
/// and when, and the words round the match.
///
/// A message the server could read says so here as it does in the
/// conversation, and one only this device still has says that.
class SearchResultRow extends StatelessWidget {
  final SearchHit hit;

  /// The conversation, when the search looks wider than the one it was
  /// opened in. Null leaves it out.
  final String? where;

  /// Lower-cased username → name for the `@names` in [hit]'s text.
  final Map<String, String> names;
  final VoidCallback onOpen;

  const SearchResultRow({
    super.key,
    required this.hit,
    required this.onOpen,
    this.where,
    this.names = const {},
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: BorderRadius.circular(K.radiusRow),
        hoverColor: theme.bgHover,
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              SizedBox(
                width: K.messageGutter,
                child: MessageRowAvatar(
                  authorName: hit.senderName,
                  authorId: hit.senderId,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    _header(context),
                    SearchSnippet(
                      snippet: SearchMentionNames.apply(hit.snippet, names),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = context.theme;
    final where = this.where;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          hit.senderName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.strong.copyWith(color: theme.textPrimary),
        ),
        if (where != null)
          Text(
            where,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.meta.copyWith(color: theme.textSecondary),
          ),
        Text(
          formatMessageMoment(hit.createdAt, DateTime.now()),
          style: AppText.meta.copyWith(color: theme.textTertiary),
        ),
        if (hit.unencrypted)
          const StatusChip(
            icon: Icons.lock_open_rounded,
            label: 'Not encrypted',
            color: CustomColors.warning,
            tooltip: StatusChip.notEncryptedTooltip,
          ),
        if (hit.onlyHere)
          StatusChip(
            icon: Icons.smartphone_rounded,
            label: 'Only on this device',
            color: theme.textTertiary,
            tooltip: OnlyHereMessageView.tooltip,
          ),
      ],
    );
  }
}
