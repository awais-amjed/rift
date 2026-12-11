import '../../../data/apis/members_api.dart';
import '../../../data/classes/message_cache_slot.dart';
import '../../../data/classes/search_hit.dart';
import '../../../data/repositories/session_repository.dart';
import '../mentions.dart';

/// Lower-cased username → display name for [names] in [slot]'s channel. An
/// empty answer is "nobody" or a failed read alike.
typedef MentionLookup =
    Future<Map<String, String>> Function(
      MessageCacheSlot slot,
      List<String> names,
    );

/// A result's `@names` drawn as the chat draws them: the person's name.
///
/// The index keeps a message's text as it was sent, which names people by
/// username, and the chat looks each name up in its channel
/// (`members_by_usernames`). A result is looked up the same way, so the two
/// agree, and a name nobody answers to stays as it was typed, as in the chat.
class SearchMentionNames {
  const SearchMentionNames._();

  static final RegExp _marks = RegExp(
    '[${SearchHit.markStart}${SearchHit.markEnd}]',
  );
  static final RegExp _nameChar = RegExp(r'[A-Za-z0-9_.-]');
  static final RegExp _wordish = RegExp(r'[A-Za-z0-9]');

  /// The names [snippet] says, as `Mentions.namesIn` reads them once the
  /// match marks are out.
  static List<String> namesIn(String snippet) =>
      Mentions.namesIn(snippet.replaceAll(_marks, ''));

  /// [snippet] with every `@name` in [names] written as the name.
  ///
  /// A match that falls inside a username marks the whole name instead, and a
  /// match that runs into or out of one stays as long as it was.
  static String apply(String snippet, Map<String, String> names) {
    if (names.isEmpty || !snippet.contains('@')) return snippet;
    final out = StringBuffer();
    var open = false;
    var i = 0;
    while (i < snippet.length) {
      final c = snippet[i];
      if (c == SearchHit.markStart || c == SearchHit.markEnd) {
        open = c == SearchHit.markStart;
        out.write(c);
        i++;
        continue;
      }
      if (c != '@' || _wordBefore(snippet, i)) {
        out.write(c);
        i++;
        continue;
      }
      // The username after the `@`, marks and all.
      var end = i + 1;
      var openAfter = open;
      var marked = false;
      final handle = StringBuffer();
      while (end < snippet.length && handle.length < 32) {
        final d = snippet[end];
        if (d == SearchHit.markStart || d == SearchHit.markEnd) {
          openAfter = d == SearchHit.markStart;
          marked = true;
        } else if (_nameChar.hasMatch(d)) {
          handle.write(d);
        } else {
          break;
        }
        end++;
      }
      final name = names[handle.toString().toLowerCase()];
      if (name == null) {
        out.write(snippet.substring(i, end));
      } else if (!marked) {
        out.write('@$name');
      } else {
        out
          ..write('@')
          ..write(open ? '' : SearchHit.markStart)
          ..write(name)
          ..write(openAfter ? '' : SearchHit.markEnd);
      }
      open = openAfter;
      i = end;
    }
    return out.toString();
  }

  /// Whether the `@` at [at] follows a letter or digit, past any marks:
  /// `a@b.com` is mail.
  static bool _wordBefore(String s, int at) {
    var i = at - 1;
    while (i >= 0 && _marks.hasMatch(s[i])) {
      i--;
    }
    return i >= 0 && _wordish.hasMatch(s[i]);
  }

  /// Looks names up on the result's server, in its channel, as the chat
  /// does. Nothing for a DM, whose chat draws `@names` as typed.
  static MentionLookup lookupOn(SessionRepository session) =>
      (slot, names) async {
        final place = slot.server;
        final channelId = slot.channelId;
        if (place == null || channelId == null) return const {};
        final server = session.servers
            .where(
              (s) =>
                  s.id == place.serverId && s.supabaseUrl == place.supabaseUrl,
            )
            .firstOrNull;
        if (server == null) return const {};
        final found = await MembersApi(
          session.on(server.id),
        ).membersByUsernames(names, channelId: channelId);
        return {
          for (final member in Mentions.among(found))
            member.username.toLowerCase(): member.displayName,
        };
      };
}
