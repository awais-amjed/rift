part of 'chat_message_row.dart';

/// What can be done to a message, and doing it: the checks behind each
/// action, the desktop context menu, the phone's action sheet, and the copy
/// and delete they both end in.
///
/// Split out because none of it draws the row. It decides what the menus
/// offer and answers what was picked; the row only says where the pointer is.
mixin _MessageRowActionsMixin on State<ChatMessageRow> {
  /// Implemented by the State class.
  ChatMessage get message;
  ThemeState get themeState;
  void _startEditing();

  /// Whether a reaction could be shown at all — the surface supports them and
  /// this message is one that can carry one. Separate from [_canReact], which
  /// also asks whether this member may add their own.
  bool get _canReactAtAll =>
      widget.onToggleReaction != null &&
      !message.isPending &&
      // Reacting to a message you cannot read is a mis-click waiting to
      // happen, and the tally would be visible to everyone who can.
      !message.isLocked;

  bool get _canReact => _canReactAtAll && widget.canReact;
  bool get _canCopy => message.text.isNotEmpty;
  bool get _canReply =>
      widget.onReply != null &&
      !message.isPending &&
      // Answering something you cannot read yet would seal a reference to a
      // message whose author and content you are guessing at.
      !message.isLocked &&
      // A bot's answer only you were shown: everybody else's quote of it
      // would say the original was deleted.
      !message.isEphemeral;
  bool get _canForward =>
      widget.onForward != null && ForwardPayload.canForward(message);
  bool get _canEdit =>
      widget.onEdit != null && MessagePermissions.canEdit(message);
  bool get _canPin =>
      widget.onTogglePin != null && MessagePermissions.canPin(message);

  /// Anything somebody else said that this reader could read. Not a message
  /// still locked: reporting words you have not seen is a guess.
  bool get _canReport =>
      widget.onReport != null &&
      !message.isMine &&
      !message.isPending &&
      !message.isLocked;

  /// What Save is called for this message, or null when it has none: a
  /// message carrying one attachment, readable here. With several, each card
  /// saves its own.
  String? get _saveLabel {
    final loader = widget.attachmentLoader;
    if (loader == null || message.isPending || message.isLocked) return null;
    if (message.attachments.length != 1) return null;
    return switch (message.attachments.single.kind) {
      AttachmentKind.image => 'Save picture',
      AttachmentKind.audio => 'Save audio',
      AttachmentKind.video => 'Save video',
      AttachmentKind.file => 'Save file',
    };
  }

  Future<void> _save() async {
    final loader = widget.attachmentLoader;
    if (loader == null || message.attachments.length != 1) return;
    await saveAttachment(context, loader, message.attachments.single);
  }

  /// A message that failed on the way out is deleted from this device only:
  /// nobody else ever had it. Every other action needs it sent.
  bool get _canDelete => message.sendFailed
      ? widget.onDiscard != null
      : widget.onDelete != null &&
            MessagePermissions.canDelete(
              message,
              isModerator: widget.isModerator,
            );

  /// Whether this row has a menu. A send still going has none; a failed one
  /// has Copy and Delete, so a message that will never go is not stuck
  /// there with Retry as the only way out.
  bool get _hasMenu =>
      !message.isPending || (message.sendFailed && widget.onDiscard != null);

  void _toggle(String emoji) =>
      widget.onToggleReaction?.call(message.id, emoji);

  void _reply() => widget.onReply?.call(message);

  void _togglePin() => widget.onTogglePin?.call(message);

  void _forward() => widget.onForward?.call(message);

  void _pickReaction(BuildContext anchorContext) =>
      showReactionPicker(anchorContext, themeState, _toggle);

  /// The touch way in. A long press is a right-click without a right button,
  /// and the buzz is the only sign it has registered — the menu opens after
  /// the press is held, so without it the finger spends half a second on a
  /// screen that looks like it is ignoring it.
  void _openContextMenuByTouch(Offset position) {
    if (!_hasMenu) return;
    if (HostPlatform.isMobile) HapticFeedback.mediumImpact();
    unawaited(_openContextMenu(position));
  }

  /// Whether the menu is up. A right-click reaches this twice on a row whose
  /// text holds a mention: the text's own listener answers the pointer-down
  /// and, with a mention span breaking the selection recognizer's hold on the
  /// gesture, the row's detector answers the same click as a secondary tap.
  /// Two menus then stack, and it takes two clicks to be rid of them.
  bool _menuOpen = false;

  Future<void> _openContextMenu(Offset position) async {
    if (!_hasMenu || _menuOpen) return;
    _menuOpen = true;
    try {
      await _showContextMenu(position);
    } finally {
      _menuOpen = false;
    }
  }

  Future<void> _showContextMenu(Offset position) async {
    if (context.layoutMode.isCompact) return _showActionSheet();
    final action = await showMessageContextMenu(
      context: context,
      position: position,
      themeState: themeState,
      message: message,
      canReact: _canReact,
      canReply: _canReply,
      canForward: _canForward,
      canPin: _canPin,
      canEdit: _canEdit,
      canReport: _canReport,
      canDelete: _canDelete,
      saveLabel: _saveLabel,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case MessageMenuAction.reply:
        _reply();
      case MessageMenuAction.forward:
        _forward();
      case MessageMenuAction.react:
        // Anchored to the row rather than to the menu entry, which is gone by
        // the time this runs.
        _pickReaction(context);
      case MessageMenuAction.copy:
        await _copy();
      case MessageMenuAction.save:
        await _save();
      case MessageMenuAction.pin:
        _togglePin();
      case MessageMenuAction.edit:
        _startEditing();
      case MessageMenuAction.report:
        widget.onReport?.call(message);
      case MessageMenuAction.delete:
        await _confirmDelete();
    }
  }

  /// A phone's long press: the same actions as a sheet, with the quick
  /// reactions across its top, and the full picker behind "Add reaction".
  Future<void> _showActionSheet() async {
    final choice = await showMessageActionSheet(
      context: context,
      message: message,
      canReact: _canReact,
      canReply: _canReply,
      canForward: _canForward,
      canPin: _canPin,
      canEdit: _canEdit,
      canReport: _canReport,
      canDelete: _canDelete,
      saveLabel: _saveLabel,
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case QuickReaction(:final emoji):
        _toggle(emoji);
      case MenuActionChoice(action: MessageMenuAction.reply):
        _reply();
      case MenuActionChoice(action: MessageMenuAction.forward):
        _forward();
      case MenuActionChoice(action: MessageMenuAction.react):
        final emoji = await showEmojiReactionSheet(context);
        if (mounted && emoji != null) _toggle(emoji);
      case MenuActionChoice(action: MessageMenuAction.copy):
        await _copy();
      case MenuActionChoice(action: MessageMenuAction.save):
        await _save();
      case MenuActionChoice(action: MessageMenuAction.pin):
        _togglePin();
      case MenuActionChoice(action: MessageMenuAction.edit):
        _startEditing();
      case MenuActionChoice(action: MessageMenuAction.report):
        widget.onReport?.call(message);
      case MenuActionChoice(action: MessageMenuAction.delete):
        await _confirmDelete();
    }
  }

  Future<void> _confirmDelete() async {
    // Never sent, so there is nobody else to remove it for, and Retry
    // was the other choice on the same row.
    if (message.sendFailed) {
      widget.onDiscard?.call(message.id);
      return;
    }
    final confirmed = await showConfirmDialog(
      context: context,
      title: 'Delete message?',
      // Only a message that is nothing but its files is "the attachment": a
      // forwarded message has no text of its own either (Dec 7 2026).
      message: message.text.isEmpty && message.attachments.isNotEmpty
          ? 'This removes the attachment for everyone. It cannot be undone.'
          : 'This removes it for everyone. It cannot be undone.',
      confirmLabel: 'Delete',
      icon: Icons.delete_outline_rounded,
      isDestructive: true,
    );
    if (!confirmed) return;
    widget.onDelete?.call(message.id);
  }

  /// Ending a poll early cannot be taken back, and it ends it for everyone.
  Future<void> _confirmClosePoll() async {
    final confirmed = await confirmEndPoll(context);
    if (confirmed) widget.onClosePoll?.call(message.id);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: message.text));
    HelperMethods.showToast(title: 'Copied', description: 'Message copied.');
  }
}
