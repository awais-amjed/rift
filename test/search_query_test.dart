import 'package:flutter_test/flutter_test.dart';
import 'package:rift/logic/services/search/search_query.dart';

void main() {
  test('a long term is a quoted match, a short one a LIKE', () {
    final q = SearchQuery.compile('raspberry pi');
    expect(q.match, '"raspberry"');
    expect(q.likes, ['pi']);
  });

  test('long terms are joined with AND', () {
    expect(
      SearchQuery.compile('raspberry  pie').match,
      '"raspberry" AND "pie"',
    );
  });

  test('FTS5 syntax is quoted, never passed through', () {
    final q = SearchQuery.compile('say "hi" NEAR(x AND* col:umn -not');
    // Every term is one quoted string; any quote inside is doubled.
    for (final term in q.match!.split(' AND ')) {
      expect(term.startsWith('"') && term.endsWith('"'), isTrue, reason: term);
      final inner = term.substring(1, term.length - 1);
      expect(inner.replaceAll('""', ''), isNot(contains('"')), reason: term);
    }
    expect(q.match, contains('"NEAR(x"'));
    expect(q.match, contains('"""hi"""'));
  });

  test('LIKE wildcards in a short term are escaped', () {
    expect(SearchQuery.compile('%_').likes, [r'\%\_']);
  });

  test('an empty or blank input matches nothing', () {
    final q = SearchQuery.compile('   ');
    expect(q.match, isNull);
    expect(q.likes, isEmpty);
    expect(SearchQuery.compile('').match, isNull);
  });
}
