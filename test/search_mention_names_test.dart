import 'package:flutter_test/flutter_test.dart';
import 'package:rift/data/classes/search_hit.dart';
import 'package:rift/logic/services/search/search_mention_names.dart';

const _s = SearchHit.markStart;
const _e = SearchHit.markEnd;

void main() {
  const names = {'macfinal': 'Mac Final', 'ann': 'Ann Lee'};

  group('names in a snippet', () {
    test('a mention reads as the name, as the chat draws it', () {
      expect(
        SearchMentionNames.apply('@macfinal icon ${_s}test$_e', names),
        '@Mac Final icon ${_s}test$_e',
      );
    });

    test('case is ignored, and a name nobody answers to is left', () {
      expect(
        SearchMentionNames.apply('@MacFinal and @ghost', names),
        '@Mac Final and @ghost',
      );
    });

    test('mail is not a mention', () {
      expect(SearchMentionNames.apply('a@ann.com', names), 'a@ann.com');
    });

    test('a match inside the handle marks the whole name', () {
      expect(
        SearchMentionNames.apply('hi @mac${_s}fin${_e}al there', names),
        'hi @${_s}Mac Final$_e there',
      );
    });

    test('a match running into the handle from before stays balanced', () {
      expect(
        SearchMentionNames.apply('${_s}hi @mac${_e}final', names),
        '${_s}hi @Mac Final$_e',
      );
    });

    test('a match running out of the handle stays open past it', () {
      expect(
        SearchMentionNames.apply('@macf${_s}inal there$_e ok', names),
        '@${_s}Mac Final there$_e ok',
      );
    });

    test('the names a snippet asks about, its marks taken out', () {
      expect(SearchMentionNames.namesIn('@mac${_s}fin${_e}al and @Ann, @all'), [
        'macfinal',
        'ann',
      ]);
    });
  });
}
