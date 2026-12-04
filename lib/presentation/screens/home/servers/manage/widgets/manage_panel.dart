import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../../../logic/cubits/theme/theme_cubit.dart';
import '../../../../../common/button_footer.dart';
import '../../../../../common/hint_card.dart';
import '../../../../../common/message_banner.dart';
import '../../../../../common/modal_columns.dart';
import '../../../../../common/more_below_fade.dart';
import '../../../../../common/scroll_lane.dart';
import '../../../../../common/scrolled_under_rule.dart';
import '../../../../../theme/app_text.dart';
import '../../../../../theme/theme_context.dart';
import 'manage_heading_above.dart';
import 'manage_read_only.dart';

/// Over the widget budget and one job: one manage-server page with its own
/// heading and footer.
///
/// One page of the manage-server dialog: a heading, the page, and its own
/// footer.
///
/// Each page owns its buttons rather than the dialog owning one footer for
/// all of them, because the pages do different things — one saves a form,
/// one mints a link, one only lists — and a shared footer would be a row of
/// buttons that mean something on one page and nothing on the next. The
/// footer sits on the left, as it does in settings.
///
/// Under a [ManageReadOnly], the page is shown but can't be changed: a note
/// says so, the page's controls take no input, and its footer isn't drawn.
class ManagePanel extends StatelessWidget {
  final String title;
  final String? subtitle;

  /// A page that scrolls as a whole. Exactly one of this and [body].
  final Widget? child;

  /// A page that owns its own scrolling — a list that pages as it goes.
  final Widget? body;

  final List<Widget> footer;

  /// A failure to show above the page, where it cannot shift the page's own
  /// layout — see [fill].
  final String? error;

  /// Hand [child] at least the height the page has left, rather than letting
  /// it stop where its text does.
  ///
  /// For a page of [ModalColumns], whose rule runs the height of its columns:
  /// on a short form it used to end halfway down an empty page. The error sits
  /// in its own slot for the same reason — inside the child it would be a
  /// column above the columns, and the height would reach it, not them.
  final bool fill;

  const ManagePanel({
    super.key,
    required this.title,
    this.subtitle,
    this.child,
    this.body,
    this.footer = const [],
    this.error,
    this.fill = false,
  }) : assert((child == null) != (body == null));

  /// The page's own title, which travels with whichever half needs it.
  ///
  /// A page that scrolls as a whole scrolls this too — it is the top of the
  /// page, not furniture bolted above it, and the dialog's own header already
  /// says which dialog this is. A page that is a *list* keeps it, because
  /// there the title sits with a search field over rows that page as they
  /// go, and scrolling that away would take the search with it.
  Widget _heading(ThemeState themeState, {required bool scrollsAway}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 18, 24, scrollsAway ? 14 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppText.panelTitle.copyWith(color: themeState.textPrimary),
          ),
          if (subtitle case final subtitle?) ...[
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: AppText.secondary.copyWith(color: themeState.textTertiary),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final themeState = context.theme;
    final readOnly = ManageReadOnly.of(context);
    final headingAbove = ManageHeadingAbove.of(context);
    final child = this.child;
    final body = this.body;

    // A list that pages as it goes cannot carry its own title away, so there
    // the heading stays put and the rows pass under a rule. Everywhere else
    // the page scrolls whole and needs neither.
    if (body != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!headingAbove) _heading(themeState, scrollsAway: false),
          Expanded(
            child: ScrolledUnderRule(
              child: MoreBelowFade(color: themeState.bgSecondary, child: body),
            ),
          ),
          if (footer.isNotEmpty && !readOnly) ..._footer(themeState),
        ],
      );
    }

    final content = readOnly
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              const HintCard(
                icon: Icons.visibility_outlined,
                text:
                    'View only on a phone. This page is easy to '
                    'get wrong on a small screen, so changing it '
                    'needs Rift on a computer.',
              ),
              // Inside the scroll view, so the page still scrolls
              // while nothing on it can be pressed.
              AbsorbPointer(child: ExcludeFocus(child: child!)),
            ],
          )
        : child!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          // Faded at the foot, or the page is sliced against the footer
          // wherever the cut falls — a field label cut through the middle of
          // its letters, with a hairline under it that reads as the end of
          // the panel rather than the middle of it.
          child: MoreBelowFade(
            color: themeState.bgSecondary,
            // The scrollbar at the panel's edge (`ScrollLane`); the page's
            // 24px inset already keeps clear of it.
            child: ScrollLane(
              builder: (_, scroll, _) => CustomScrollView(
                controller: scroll,
                slivers: [
                  if (!headingAbove)
                    SliverToBoxAdapter(
                      child: _heading(themeState, scrollsAway: true),
                    ),
                  if (error case final error?)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        24,
                        headingAbove ? 14 : 0,
                        24,
                        18,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: MessageBanner(
                          message: error,
                          kind: MessageBannerKind.error,
                        ),
                      ),
                    ),
                  // Measured as a sliver because what is left depends on the
                  // heading and the error above, which only layout knows.
                  SliverLayoutBuilder(
                    builder: (context, constraints) => SliverToBoxAdapter(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: fill
                              ? math.max(
                                  0,
                                  constraints.viewportMainAxisExtent -
                                      constraints.precedingScrollExtent,
                                )
                              : 0,
                        ),
                        child: Padding(
                          // The heading supplied the top gap; without it the
                          // content would start flush against the header above.
                          padding: EdgeInsets.fromLTRB(
                            24,
                            headingAbove && error == null ? 14 : 0,
                            24,
                            18,
                          ),
                          child: content,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (footer.isNotEmpty && !readOnly) ..._footer(themeState),
      ],
    );
  }

  /// The page's own buttons, on a rule. Both shapes end the same way.
  List<Widget> _footer(ThemeState themeState) => [
    Divider(height: 1, color: themeState.borderPrimary),
    Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
      child: ButtonFooter(alignment: MainAxisAlignment.start, buttons: footer),
    ),
  ];
}
