import 'search_index.dart';

/// Whether a server (or central) can tell this device what was deleted while
/// it was away: answered by the catch-up (`SearchCatchUp`), which asks the
/// server and keeps the answer in the index (`supported:<scope>`).
///
/// A scope never asked is **not** supported. An older server answers no, and
/// gets no search at all: a deleted message there could stay findable on a
/// device that was away for the delete (`docs/message-search/DESIGN.md`,
/// *Older servers*).
class SearchSupport {
  final SearchIndex _index;

  SearchSupport({SearchIndex? index}) : _index = index ?? SearchIndex.instance;

  static final SearchSupport instance = SearchSupport();

  static String keyOf(String scope) => 'supported:$scope';

  Future<bool> allows(String scope) async =>
      await _index.meta(keyOf(scope)) == 'true';

  /// Asked, and answered no: an older server, which settings name. One
  /// never asked (out of reach so far) is not counted.
  Future<bool> refuses(String scope) async =>
      await _index.meta(keyOf(scope)) == 'false';

  /// What [scope] answered: null if it was never asked.
  Future<bool?> answer(String scope) async =>
      switch (await _index.meta(keyOf(scope))) {
        'true' => true,
        'false' => false,
        _ => null,
      };

  Future<void> set(String scope, bool supported) =>
      _index.setMeta(keyOf(scope), supported ? 'true' : 'false');
}
