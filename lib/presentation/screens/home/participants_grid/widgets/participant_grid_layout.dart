import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/participant_setting.dart';
import '../../../../../data/constants.dart';
import '../../../../../data/participant_identity.dart';
import '../../../../../logic/cubits/app/app_cubit.dart';
import '../../../../../logic/cubits/livekit/livekit_cubit.dart';
import '../../../../../logic/services/room_tiles.dart';
import '../../../../../logic/services/share_grid.dart';
import '../../../../../logic/services/stage_fit.dart';
import '../../../../../logic/services/voice_tiles.dart';
import '../../../../responsive/shell_scope.dart';
import '../../../../theme/app_motion.dart';
import '../participants_tile/participant_tile.dart';
import '../participants_tile/sound_share_tile.dart';
import 'camera_rail.dart';

/// Over the widget budget and one job: laying tiles out on the stage. The
/// fitting maths is shared, so it is all one pass.
///
/// Grid view displaying all participants with adaptive column count.
class ParticipantGridLayout extends StatefulWidget {
  final List<Participant> participants;
  final Map<String, ParticipantSetting> participantSettings;

  /// Told when a cell starts or stops filling the stage.
  final ValueChanged<bool>? onFocusChanged;

  /// How much of the top a floating bar covers while a cell is focused.
  final double focusTopInset;

  /// How much of the stage's foot the call controls cover right now: their
  /// full height while they show, nothing once they fade. Watched streams
  /// over a row of everyone else ([showsStreamRow]) keep it free, following
  /// the controls as they come and go, and a focused stream lifts its badges
  /// past it.
  final double controlsInset;

  /// What the grid keeps clear at its foot for the controls, whether they
  /// show or not. Room that came and went with them resized every tile each
  /// time the pointer moved.
  final double stageInset;

  /// A tap on a focused stream, where that only shows or hides the call's
  /// controls: on a phone, whose tap also brings them back, and so used to
  /// both bring them back and drop the stream to the grid. The stream's
  /// corner then has a button back to the grid instead. Null elsewhere,
  /// where a click on the focused stream goes back to the grid.
  final VoidCallback? onFocusedStreamTap;

  /// Whether the call's controls show, for a focused stream whose overlays
  /// follow them ([onFocusedStreamTap]).
  final bool controlsShown;

  const ParticipantGridLayout({
    super.key,
    required this.participants,
    required this.participantSettings,
    this.onFocusChanged,
    this.focusTopInset = 0,
    this.controlsInset = 0,
    this.stageInset = 0,
    this.onFocusedStreamTap,
    this.controlsShown = true,
  });

  /// Whether the stage shows the streams being watched with a row of everyone
  /// else under them, the one layout that grows into the call's bars' room
  /// while they are hidden. Unless a cell is focused, which only the layout's
  /// state knows.
  static bool showsStreamRow(
    List<Participant> participants,
    Set<String> watching,
  ) {
    final tiles = roomVoiceTiles(participants);
    final shares = tiles
        .where((t) => _ParticipantGridLayoutState._isShowingShare(t, watching))
        .length;
    return shares > 0 && shares < tiles.length;
  }

  @override
  State<ParticipantGridLayout> createState() => _ParticipantGridLayoutState();
}

class _ParticipantGridLayoutState extends State<ParticipantGridLayout> {
  /// Which cell is expanded, by [_keyOf] rather than by identity — one person
  /// sharing from a phone owns two cells under the same identity, and an
  /// identity alone cannot say which of them was tapped.
  String? _expandedKey;

  /// Held from [initState] so [dispose] can still reach it: leaving the call
  /// with a tile focused must not leave the member list hidden behind it.
  late final AppCubit _appCubit;

  /// Each share's picture shape, by [_keyOf], once its first frame arrives.
  final Map<String, double> _aspects = {};

  /// What the stage keeps clear at its foot, beyond its own 12px padding,
  /// for controls covering [inset] of it — tiles ran under them, names and
  /// all. A gap of 8 above them, like the gap between tiles.
  static double _roomFor(double inset) => max(0, inset + 8 - 12);

  /// What a share is drawn as until its picture says otherwise.
  static const _defaultAspect = 16 / 9;

  void _onAspectRatio(String key, double ratio) {
    if (!mounted || _aspects[key] == ratio) return;
    setState(() => _aspects[key] = ratio);
  }

  @override
  void initState() {
    super.initState();
    _appCubit = context.read<AppCubit>();
  }

  @override
  void dispose() {
    if (_expandedKey != null) _appCubit.setStageFocused(false);
    super.dispose();
  }

  /// Focus one cell, or none. The member list follows: hidden while a cell
  /// fills the stage, back to how it was after.
  void _setExpanded(String? key) {
    if (key == _expandedKey) return;
    final wasFocused = _expandedKey != null;
    setState(() => _expandedKey = key);
    if (key != null && key.endsWith(_shareSuffix)) {
      _appCubit.lookedAtStream(
        key.substring(0, key.length - _shareSuffix.length),
      );
    }
    if (wasFocused == (key != null)) return;
    _appCubit.setStageFocused(key != null);
    widget.onFocusChanged?.call(key != null);
  }

  /// The streams watched as of the last build, to tell when one stops.
  Set<String> _watchingBefore = const {};

  static String _keyOf(VoiceTile<Participant> tile) => roomTileKey(tile);

  /// What [roomTileKey] puts after a share's identity.
  static const _shareSuffix = '#share';

  /// The cells to draw. A share is a cell, not a participant — see
  /// [voiceTilesFor].
  List<VoiceTile<Participant>> get _tiles =>
      roomVoiceTiles(widget.participants);

  /// Whether this listener has muted [identity] for themselves.
  ///
  /// Absent means not muted: a person nobody has an opinion about has no row.
  bool _mutedFor(String identity) =>
      widget
          .participantSettings[ParticipantIdentity.userIdOf(identity)]
          ?.muted ??
      false;

  Widget _buildTile(VoiceTile<Participant> tile) {
    // A shared track has nothing to enlarge, so it is a cell and never a
    // stage: no tap to focus, and no focused layout to fall back to.
    if (tile.isSoundShare) {
      return SoundShareTile(participant: tile.participant);
    }
    final key = _keyOf(tile);
    return ParticipantTileWidget(
      participant: tile.participant,
      isScreenshare: tile.isScreenshare,
      isMuted: _mutedFor(tile.participant.identity),
      onTap: () => _onTileTapped(_keyOf(tile)),
      // Watching a share is asking to look at it, so it opens focused; a tap
      // on it brings the others back.
      onWatchStarted: () => _setExpanded(key),
      onAspectRatio: tile.isScreenshare
          ? (ratio) => _onAspectRatio(key, ratio)
          : null,
    );
  }

  /// Collapse if already expanded, otherwise expand this one.
  void _onTileTapped(String key) =>
      _setExpanded(_expandedKey == key ? null : key);

  /// Whether [tile] is a share with a picture on it: one this listener is
  /// watching. A share nobody has opened is a button on an empty card, and
  /// gets no more room than a person does.
  static bool _isShowingShare(
    VoiceTile<Participant> tile,
    Set<String> watching,
  ) => tile.isScreenshare && watching.contains(tile.participant.identity);

  @override
  Widget build(BuildContext context) {
    final tiles = _tiles;
    final watching = context.select<LiveKitCubit, Set<String>>(
      (cubit) => cubit.state.subscribedScreenshares,
    );
    // Watching ends away from the tile — the call bar's Stop watching, or
    // the stream's own menu — and the stream it had opened full size goes
    // back with it.
    final stopped = _watchingBefore.difference(watching);
    _watchingBefore = watching;
    if (stopped.any((identity) => _expandedKey == '$identity$_shareSuffix')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setExpanded(null);
      });
    }
    // A stream asked for from the sidebar opens the way one started here
    // does: full size. Asked through the cubit, since the sidebar has no tile
    // to press — and the stage may only now be built for it.
    final toOpen = context.select<LiveKitCubit, String?>(
      (cubit) => cubit.state.streamToOpen,
    );
    if (toOpen != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _setExpanded('$toOpen$_shareSuffix');
        context.read<LiveKitCubit>().streamOpened();
      });
    }

    // If a tile is expanded, show only that tile in full view
    if (_expandedKey != null) {
      final expanded = tiles
          .where((t) => _keyOf(t) == _expandedKey)
          .firstOrNull;
      if (expanded == null) {
        // The cell went away — the sharer stopped, or the participant left.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _setExpanded(null);
        });
      } else {
        final key = _keyOf(expanded);
        final tapShowsControls =
            widget.onFocusedStreamTap != null && expanded.isScreenshare;
        return ParticipantTileWidget(
          participant: expanded.participant,
          isScreenshare: expanded.isScreenshare,
          isMuted: _mutedFor(expanded.participant.identity),
          onTap: tapShowsControls
              ? widget.onFocusedStreamTap
              : () => _onTileTapped(key),
          onBack: tapShowsControls ? () => _setExpanded(null) : null,
          overlaysShown: tapShowsControls ? widget.controlsShown : null,
          isExpanded: true,
          topInset: widget.focusTopInset,
          bottomInset: widget.controlsInset,
        );
      }
    }

    // Streams over the row follow the controls as they fade in and out:
    // room at the foot while they show, the full height once they go.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.controlsInset),
      duration: AppMotion.enter,
      curve: Curves.easeInOut,
      builder: (context, inset, _) =>
          _stage(context, tiles, watching, streamRoom: _roomFor(inset)),
    );
  }

  /// Everything but a focused cell; watched streams over the row keep
  /// [streamRoom] clear at the foot.
  Widget _stage(
    BuildContext context,
    List<VoiceTile<Participant>> tiles,
    Set<String> watching, {
    required double streamRoom,
  }) {
    // Watched screenshares get a hero layout: each share's box is the shape
    // of its picture, as large as fits, side by side where that gives them
    // more room ([shareGrid]), with everything else in a row right under them. The row stays under the share rather than beside it so the
    // share keeps the width, and on a tall share it lands behind the floating
    // controls instead of pushing its name badge under them. Shares nobody has
    // opened go in the row too, or in the grid when nothing is being watched:
    // two unopened streams used to take the whole stage between them.
    final shares = tiles.where((t) => _isShowingShare(t, watching)).toList();
    // Unopened streams lead the row, as they lead the stage.
    final cameras = [
      ...tiles.where((t) => t.isScreenshare && !_isShowingShare(t, watching)),
      ...tiles.where((t) => !t.isScreenshare),
    ];
    if (shares.isNotEmpty && cameras.isNotEmpty) {
      // A phone's height is scarcer.
      final railHeight = context.layoutMode.isCompact ? 84.0 : 100.0;
      final barRoom = streamRoom;
      const padding = 12.0;
      const gap = 8.0;
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth - padding * 2;
          final shareSpace =
              constraints.maxHeight - padding * 2 - barRoom - gap - railHeight;
          final grid = shareGrid(
            aspects: [
              for (final share in shares)
                _aspects[_keyOf(share)] ?? _defaultAspect,
            ],
            bounds: Size(width, shareSpace),
            gap: gap,
          );
          Widget everyoneElse = CameraRail(
            count: cameras.length,
            height: railHeight,
            gap: gap,
            itemBuilder: (context, index) => _buildTile(cameras[index]),
          );
          // A tall stage, a phone's above all, has the share held by its
          // width and room to spare under it: everyone else fills that, two
          // to a row and squarer, rather than a strip of tiles too short for
          // their names.
          if (constraints.maxHeight > constraints.maxWidth) {
            final room =
                constraints.maxHeight -
                padding * 2 -
                barRoom -
                grid.height -
                gap;
            final fit = stageFit(
              width: width,
              height: room,
              people: cameras.length,
              streams: 0,
              gap: gap,
              personAspect: K.personTileAspectTall,
            );
            // Never wider than half: the share stays the thing on stage.
            final tileWidth = min(
              fit.tileWidth,
              ((width - gap) / 2).floorToDouble(),
            );
            if (tileWidth / K.personTileAspectTall > railHeight) {
              everyoneElse = Wrap(
                alignment: WrapAlignment.center,
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final tile in cameras)
                    SizedBox(
                      width: tileWidth,
                      height: tileWidth / K.personTileAspectTall,
                      child: _buildTile(tile),
                    ),
                ],
              );
            }
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(
              padding,
              padding,
              padding,
              padding + barRoom,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < shares.length; i += grid.columns) ...[
                  if (i > 0) const SizedBox(height: gap),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (
                        var j = i;
                        j < min(i + grid.columns, shares.length);
                        j++
                      ) ...[
                        if (j > i) const SizedBox(width: gap),
                        SizedBox.fromSize(
                          size: grid.sizes[j],
                          child: _buildTile(shares[j]),
                        ),
                      ],
                    ],
                  ),
                ],
                const SizedBox(height: gap),
                everyoneElse,
              ],
            ),
          );
        },
      );
    }

    // Everything else is one stage of 16:9 tiles, streams nobody has opened
    // first and a little larger, every row centred — a grid left its last row
    // hanging off to one side. Sized by [stageFit], which picks the column
    // count too: fixed counts put five tiles three to a row in a tall, narrow
    // window and left them a third of its width.
    final streams = tiles.where((t) => t.isScreenshare).toList();
    final people = tiles.where((t) => !t.isScreenshare).toList();
    final barRoom = _roomFor(widget.stageInset);
    const padding = 12.0;
    const gap = 8.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - padding * 2;
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight - padding * 2 - barRoom
            : width;
        // A tall stage, a phone's above all, gives people squarer tiles to
        // fill its height with.
        final personAspect = height > width ? K.personTileAspectTall : 16 / 9;
        final fit = stageFit(
          width: width,
          height: height,
          people: people.length,
          streams: streams.length,
          gap: gap,
          minStreamWidth: K.streamTileMinWidth,
          personAspect: personAspect,
        );
        Widget row(
          List<VoiceTile<Participant>> group,
          double tileWidth,
          double aspect,
        ) => Wrap(
          alignment: WrapAlignment.center,
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final tile in group)
              SizedBox(
                width: tileWidth,
                height: tileWidth / aspect,
                child: _buildTile(tile),
              ),
          ],
        );
        return Padding(
          padding: EdgeInsets.only(bottom: barRoom),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(padding),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (streams.isNotEmpty) row(streams, fit.streamWidth, 16 / 9),
                  if (streams.isNotEmpty && people.isNotEmpty)
                    const SizedBox(height: gap),
                  if (people.isNotEmpty)
                    row(people, fit.tileWidth, personAspect),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
