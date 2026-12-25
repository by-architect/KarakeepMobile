import '../entities/bookmark.dart';
import '../media_link.dart';

abstract interface class MediaRepository {
  /// Empty for a normal web page or a post with no accessible media.
  Future<List<MediaItem>> resolve(LinkContent link);
}
