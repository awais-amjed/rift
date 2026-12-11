part of 'app_modal.dart';

/// Over the widget budget and one job: a modal's phone layout, in its three
/// shapes.
///
/// The three shapes an [AppModal] takes on a phone: a dialog sized to what
/// is in it, a bottom sheet, and a page.
///
/// Split out because a phone is a different layout rather than a narrower
/// one, and none of that has anything to say about the desktop dialog.
extension _AppModalPhone on AppModal {
  /// A phone: the width of the screen less a margin, and only as tall as what
  /// is in it, the way a phone's own dialogs are. It filled the screen once,
  /// to keep the buttons at the bottom, but that left a short form as a
  /// header, a few fields and a tall empty card. A form taller than the
  /// screen stops at the margins and scrolls; a [body] that scrolls itself
  /// takes the room it is given, as on the desktop.
  Widget _buildForPhone(BuildContext context) {
    final themeState = context.theme;
    final borderColor = themeState.borderPrimary;
    final safe = MediaQuery.paddingOf(context);
    const margin = 10.0;

    return Dialog(
      backgroundColor: themeState.bgSecondary,
      insetPadding: EdgeInsets.fromLTRB(
        margin,
        margin + safe.top + titleBarInset(),
        margin,
        margin + safe.bottom,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(K.radiusCard),
        side: BorderSide(color: themeState.borderElevated),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppModalHeader(
            title: title,
            subtitle: subtitle,
            titleIcon: titleIcon,
            count: count,
            actions: headerActions,
            closable: closable,
          ),
          Divider(height: 1, color: borderColor),
          Flexible(
            child:
                body ??
                ScrollLane(
                  builder: (_, scroll, lane) => SingleChildScrollView(
                    controller: scroll,
                    padding: ScrollLane.pad(
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                      lane,
                    ),
                    child: _form,
                  ),
                ),
          ),
          if (actions != null) ...[
            Divider(height: 1, color: borderColor),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: ButtonFooter(buttons: actions!),
            ),
          ],
        ],
      ),
    );
  }

  /// See [sheetOnPhone].
  ///
  /// No [Dialog] and no surface of its own: the sheet route paints both, so
  /// drawing another here would be a card inside a card.
  Widget _buildSheetForPhone(BuildContext context) {
    final themeState = context.theme;
    final borderColor = themeState.borderPrimary;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            MediaQuery.sizeOf(context).height * AppModal._sheetMaxFraction,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The grabber says the whole sheet is draggable, which is the
          // gesture that dismisses it — there is no other affordance for
          // that, and a sheet you can only close by reaching for the X is a
          // dialog wearing a rounded top.
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: themeState.textPrimary.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(K.radiusPill),
              ),
            ),
          ),
          AppModalHeader(
            title: title,
            subtitle: subtitle,
            titleIcon: titleIcon,
            count: count,
            actions: headerActions,
            closable: closable,
          ),
          Divider(height: 1, color: borderColor),
          Flexible(
            child:
                body ??
                ScrollLane(
                  builder: (_, scroll, lane) => SingleChildScrollView(
                    controller: scroll,
                    padding: ScrollLane.pad(
                      const EdgeInsets.fromLTRB(16, 16, 16, 20),
                      lane,
                    ),
                    child: _form,
                  ),
                ),
          ),
          if (actions != null) ...[
            Divider(height: 1, color: borderColor),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: ButtonFooter(buttons: actions!),
            ),
          ],
        ],
      ),
    );
  }

  /// See [pageOnPhone].
  Widget _buildPageForPhone(BuildContext context) {
    final themeState = context.theme;
    final actions = this.actions ?? const <Widget>[];
    final commit = actions.length >= 2 ? actions.last : null;

    final onBack = this.onBack;
    final backButton = BackChevronButton(
      onPressed: closable ? onBack ?? () => Navigator.of(context).pop() : null,
    );
    return PopScope(
      // The system back gesture is the arrow: a step goes back a step rather
      // than closing the whole flow out from under it.
      canPop: onBack == null && closable,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && closable) onBack?.call();
      },
      child: Dialog.fullscreen(
        backgroundColor: themeState.bgSecondary,
        child: SafeArea(
          // Clears the window's own title bar as well as the phone's status
          // bar: a full-screen page starts at y=0, and the back arrow below is
          // the first thing the title bar would cover — and swallow the click
          // for.
          minimum: EdgeInsets.only(top: titleBarInset()),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (titleBesideBack)
                SizedBox(
                  height: context.layoutMode.paneHeaderHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      spacing: 10,
                      children: [
                        backButton,
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.panelTitle.copyWith(
                              color: themeState.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: backButton,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Text(
                        title,
                        style: AppText.modalPageTitle.copyWith(
                          color: themeState.textPrimary,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: AppText.body.copyWith(
                            color: themeState.textTertiary,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              Expanded(
                child:
                    body ??
                    ScrollLane(
                      builder: (_, scroll, lane) => SingleChildScrollView(
                        controller: scroll,
                        padding: ScrollLane.pad(
                          const EdgeInsets.fromLTRB(16, 14, 16, 16),
                          lane,
                        ),
                        child: _form,
                      ),
                    ),
              ),
              if (commit != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SizedBox(width: double.infinity, child: commit),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
