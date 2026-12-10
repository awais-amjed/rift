import 'package:material_ui/material_ui.dart';

import '../../../../../data/classes/share_about.dart';
import 'stream_about_badge.dart';
import 'stream_watchers.dart';
import 'watch_stream_button.dart';

/// A stream tile's top row: what the share shows on the left, who is
/// watching on the right. The badge takes all the room the watchers leave
/// and gives way first; on a tile too short for it (the row under a watched
/// stream, where the Watch button goes compact) it is left out, since it
/// would cover that button and have no room for a word.
class StreamTileTopRow extends StatelessWidget {
  final ShareAbout? about;
  final String? shareIdentity;

  const StreamTileTopRow({
    super.key,
    required this.about,
    required this.shareIdentity,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, tile) {
          final roomy = tile.maxHeight >= WatchStreamButton.compactHeight;
          final about = roomy ? this.about : null;
          final share = shareIdentity;
          if (about == null && share == null) return const SizedBox.shrink();
          return Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: about == null
                          ? null
                          : StreamAboutBadge(about: about),
                    ),
                  ),
                  if (share != null) StreamWatchers(shareIdentity: share),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
