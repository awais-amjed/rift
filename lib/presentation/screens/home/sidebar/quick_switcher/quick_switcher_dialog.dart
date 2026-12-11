import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/channel.dart';
import '../../../../../data/constants.dart';
import '../../../../../data/enums/channel_type.dart';
import '../../../../../data/enums/home_surface.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/channel_chat/channel_chat_cubit.dart';
import '../../../../../logic/cubits/server/server_cubit.dart';
import '../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../../logic/services/channel_search.dart';
import '../../../../common/context_menu/text_field_context_menu.dart';
import '../../../../common/scroll_lane.dart';
import '../../../../common/server_scope.dart';
import '../../../../common/tap_to_focus.dart';
import '../../../../theme/app_shadows.dart';
import '../../../../theme/app_text.dart';
import '../../../../theme/theme_context.dart';
import '../../channels/confirm_voice_switch.dart';
import 'widgets/quick_switcher_row.dart';
import 'widgets/quick_switcher_search_row.dart';

/// Over the widget budget and one job: type-to-jump over the server's channels.
///
/// Type-to-jump over the current server's channels, and a search of the
/// messages for the same words.
///
/// Deliberately not an [AppModal]: it has no title, no buttons, and its body
/// scrolls internally — it is a command surface, and the modal chrome would
/// be most of what you'd see.
class QuickSwitcherDialog extends StatefulWidget {
  /// Search the messages for what was typed, after the box shuts. Null
  /// leaves the row out: the web keeps nothing to search.
  ///
  /// The box finds channels by name only, so without it finding a message
  /// meant opening a channel first, which on a phone nobody would guess.
  final void Function(String words)? onSearchMessages;

  const QuickSwitcherDialog({super.key, this.onSearchMessages});

  @override
  State<QuickSwitcherDialog> createState() => _QuickSwitcherDialogState();
}

class _QuickSwitcherDialogState extends State<QuickSwitcherDialog> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  int _highlighted = 0;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  List<Channel> get _results => ChannelSearch.filter(
    context
            .read<ServerCubit>()
            .state
            .serverOn(ServerScope.readId(context))
            ?.channels ??
        const [],
    _controller.text,
  );

  /// What the search row would look for; null while there is no row.
  String? get _words {
    final words = _controller.text.trim();
    return words.isEmpty || widget.onSearchMessages == null ? null : words;
  }

  void _move(int delta) {
    final count = _results.length + (_words == null ? 0 : 1);
    if (count == 0) return;
    // Wraps, so holding the arrow key can't strand the highlight at an end.
    setState(() => _highlighted = (_highlighted + delta + count) % count);
  }

  void _openHighlighted() {
    final results = _results;
    final words = _words;
    if (words != null && _highlighted >= results.length) {
      return _searchMessages(words);
    }
    if (results.isEmpty) return;
    _open(results[_highlighted.clamp(0, results.length - 1)]);
  }

  void _searchMessages(String words) {
    final search = widget.onSearchMessages;
    Navigator.of(context).pop();
    search?.call(words);
  }

  Future<void> _open(Channel channel) async {
    final appCubit = context.read<AppCubit>();
    final chatCubit = context.read<ChannelChatCubit>();

    if (channel.channelType == ChannelType.text) {
      appCubit.setSurface(HomeSurface.server);
      final serverId = ServerScope.readId(context);
      if (serverId != null) {
        unawaited(chatCubit.openChannel(serverId, channel.id));
      }
      Navigator.of(context).pop();
      return;
    }
    // Over the switcher, which stays open behind it: cancelling goes back to
    // the search rather than throwing it away.
    if (!await confirmVoiceSwitch(context, channel)) return;
    if (!mounted) return;
    appCubit.setSurface(HomeSurface.server);
    // Voice takes over the centre pane, so any open chat has to close or it
    // would keep the stage hidden behind it.
    unawaited(chatCubit.closeChannel());
    appCubit.setSelectedChannelId(channel.id);
    Navigator.of(context).pop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _move(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _move(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        _openHighlighted();
        return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final results = _results;

    return Align(
      // Sits high rather than centred: the results grow downward and the
      // eye should stay on the field it is typing into.
      alignment: const Alignment(0, -0.55),
      child: Material(
        color: Colors.transparent,
        child: Container(
          // A cap, not a width. 520 is wider than a phone, and a Container
          // given a fixed width takes it whatever the window says — the
          // one shape in the app that overflowed rather than shrinking.
          // The margin keeps it off the edges once it does shrink.
          margin: const EdgeInsets.symmetric(horizontal: K.panelGutter),
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 420),
          decoration: BoxDecoration(
            color: themeState.bgElevated,
            borderRadius: BorderRadius.circular(K.radiusCard),
            border: Border.all(color: themeState.borderElevated),
            boxShadow: AppShadows.dialog,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildField(themeState),
              Divider(height: 1, color: themeState.borderPrimary),
              Flexible(child: _buildResults(themeState, results)),
            ],
          ),
        ),
      ),
    );
  }

  /// Tapping the header anywhere puts the caret back in the box. It opens
  /// focused, so this is for getting focus *back* after a click landed on the
  /// results list or the magnifier.
  Widget _buildField(ThemeState themeState) {
    return TapToFocus(focusNode: _focusNode, child: _buildFieldRow(themeState));
  }

  Widget _buildFieldRow(ThemeState themeState) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        spacing: 10,
        children: [
          Icon(
            Icons.search_rounded,
            size: K.iconButton,
            color: themeState.textTertiary,
          ),
          Expanded(
            child: Focus(
              onKeyEvent: _onKey,
              child: TextField(
                contextMenuBuilder: TextFieldContextMenu.builder,
                controller: _controller,
                focusNode: _focusNode,
                autofocus: true,
                onChanged: (_) => setState(() => _highlighted = 0),
                onSubmitted: (_) => _openHighlighted(),
                style: AppText.body.copyWith(color: themeState.textPrimary),
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: widget.onSearchMessages == null
                      ? 'Jump to a channel…'
                      : 'Jump to a channel or search…',
                  hintStyle: AppText.body.copyWith(
                    color: themeState.textQuaternary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResults(ThemeState themeState, List<Channel> results) {
    final words = _words;
    if (results.isEmpty && words == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Text(
          'No channels match',
          style: AppText.secondary.copyWith(color: themeState.textQuaternary),
        ),
      );
    }

    return ScrollLane(
      builder: (_, scroll, lane) => ListView.builder(
        controller: scroll,
        shrinkWrap: true,
        padding: ScrollLane.pad(const EdgeInsets.all(8), lane),
        itemCount: results.length + (words == null ? 0 : 1),
        itemBuilder: (context, index) => index < results.length
            ? QuickSwitcherRow(
                channel: results[index],
                isHighlighted: index == _highlighted,
                onTap: () => _open(results[index]),
              )
            : QuickSwitcherSearchRow(
                words: words!,
                isHighlighted: index == _highlighted,
                onTap: () => _searchMessages(words),
              ),
      ),
    );
  }
}
