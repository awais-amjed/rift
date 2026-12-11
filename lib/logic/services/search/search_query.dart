import '../../../data/classes/message_cache_slot.dart';

/// What a search box's words become: the index's MATCH for the terms of
/// three characters or more, which the trigram index can answer, and a
/// LIKE for each shorter one, which it cannot.
///
/// Every term is quoted, so nothing typed is ever FTS5 syntax: `NEAR(`,
/// `AND`, `*`, `-` and `col:` are searched for as text.
abstract final class SearchQuery {
  static ({String? match, List<String> likes}) compile(String input) {
    final long = <String>[];
    final short = <String>[];
    for (final term in input.split(RegExp(r'\s+'))) {
      if (term.isEmpty) continue;
      if (term.runes.length >= 3) {
        long.add('"${term.replaceAll('"', '""')}"');
      } else {
        short.add(
          term
              .replaceAll(r'\', r'\\')
              .replaceAll('%', r'\%')
              .replaceAll('_', r'\_'),
        );
      }
    }
    return (match: long.isEmpty ? null : long.join(' AND '), likes: short);
  }
}

/// Where a search looks.
sealed class SearchScope {
  const SearchScope();

  /// One channel or DM: what the search field starts on.
  const factory SearchScope.conversation(MessageCacheSlot slot) =
      ConversationScope;

  /// A server's channels and its DMs (`MessageCacheSlot.scopesOfServer`).
  const factory SearchScope.scopes(List<String> scopes) = ScopesScope;

  /// Everything this device keeps.
  const factory SearchScope.everything() = EverythingScope;
}

final class ConversationScope extends SearchScope {
  final MessageCacheSlot slot;
  const ConversationScope(this.slot);

  @override
  bool operator ==(Object other) =>
      other is ConversationScope && other.slot == slot;

  @override
  int get hashCode => slot.hashCode;
}

final class ScopesScope extends SearchScope {
  final List<String> scopes;
  const ScopesScope(this.scopes);

  @override
  bool operator ==(Object other) =>
      other is ScopesScope &&
      other.scopes.length == scopes.length &&
      other.scopes.every(scopes.contains);

  @override
  int get hashCode => Object.hashAllUnordered(scopes);
}

final class EverythingScope extends SearchScope {
  const EverythingScope();

  @override
  bool operator ==(Object other) => other is EverythingScope;

  @override
  int get hashCode => 0;
}

/// How many messages a conversation holds in the index, and its oldest and
/// newest ids (null when it holds none).
typedef SearchBounds = ({int count, int? oldest, int? newest});

/// The index's file size, and what it holds: what settings' estimates are
/// worked out from.
typedef SearchStats = ({int bytes, int messages, int conversations});
