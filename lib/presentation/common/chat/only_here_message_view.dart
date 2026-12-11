import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/classes/search_hit.dart';
import '../../../logic/services/clock_time.dart';
import '../../../logic/services/conversation_time.dart';
import '../../../logic/services/search/search_index.dart';
import '../../theme/app_text.dart';
import '../../theme/theme_context.dart';
import '../app_button.dart';
import '../app_modal.dart';
import '../context_menu/text_field_context_menu.dart';
import '../status_chip.dart';

/// Open a search result the server no longer has: the message on its own,
/// from the text this device kept.
Future<void> showOnlyHereMessage(BuildContext context, SearchHit hit) async {
  final text = await SearchIndex.instance.textOf(hit.slot, hit.messageId);
  if (!context.mounted) return;
  await showCustomDialog<void>(
    context: context,
    build: (_) => OnlyHereMessageView(hit: hit, text: text ?? ''),
  );
}

/// A message only this device still has, read-only.
///
/// Read-only because there is nobody to act with: the server has let it go,
/// so a reaction, a reply or a pin would land on nothing, and there is no
/// live chat to jump into. What is left is reading it and taking a copy
/// (DESIGN, *Retention and "Only on this device"*).
class OnlyHereMessageView extends StatefulWidget {
  final SearchHit hit;

  /// The whole stored text: a [SearchHit] carries only a snippet.
  final String text;

  const OnlyHereMessageView({super.key, required this.hit, required this.text});

  /// Why another device may not find it, which is the surprise.
  static const String tooltip =
      'The server no longer keeps this message. This device kept a copy; '
      'other devices may not have one.';

  @override
  State<OnlyHereMessageView> createState() => _OnlyHereMessageViewState();
}

class _OnlyHereMessageViewState extends State<OnlyHereMessageView> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final sent = widget.hit.createdAt.toLocal();
    final when =
        '${formatDayHeading(sent, DateTime.now())} at ${formatClock(sent)}';
    return AppModal(
      title: widget.hit.senderName,
      subtitle: when,
      maxWidth: 480,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusChip(
            icon: Icons.smartphone_rounded,
            label: 'Only on this device',
            color: theme.textTertiary,
            tooltip: OnlyHereMessageView.tooltip,
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SelectableText(
              contextMenuBuilder: TextFieldContextMenu.builder,
              widget.text,
              style: AppText.body.copyWith(color: theme.textPrimary),
            ),
          ),
        ],
      ),
      actions: [
        AppButton(
          label: _copied ? 'Copied' : 'Copy',
          variant: AppButtonVariant.secondary,
          onPressed: _copy,
        ),
        AppButton(label: 'Close', onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }
}
