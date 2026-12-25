import 'package:flutter_test/flutter_test.dart';
import 'package:linkstow/features/bookmarks/domain/duplicate_links.dart';
import 'package:linkstow/features/bookmarks/domain/entities/bookmark.dart';

import 'fakes.dart';

void main() {
  const url = 'https://example.org/page?x=1';
  const a = BookmarkTag(id: '1', name: 'news');
  const b = BookmarkTag(id: '2', name: 'work');

  test('only the exact address and the complete unordered tag set matter', () {
    final results = uniqueLinks([
      link('1', url: url, tags: [a, b]),
      link('2', url: url, tags: [b, a], archived: true, favourited: true),
      link('3', url: url, tags: [a]),
      link('4', url: url),
      link('5', url: '$url#section'),
      link('6', url: 'https://example.org/page?x=2'),
      link('7', url: 'https://example.org/Page?x=1'),
      link('8', url: url),
      Bookmark(
        id: 'note',
        createdAt: DateTime.utc(2026),
        content: const TextContent(text: 'Note', sourceUrl: url),
      ),
      Bookmark(
        id: 'picture',
        createdAt: DateTime.utc(2026),
        content: const AssetContent(
          assetType: AssetKind.image,
          assetId: 'a',
          sourceUrl: url,
        ),
      ),
    ]);
    expect(results.map((b) => b.id), [
      '1',
      '3',
      '4',
      '5',
      '6',
      '7',
      'note',
      'picture',
    ]);
  });
}
