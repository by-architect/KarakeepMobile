import '../entities/bookmark.dart';
import '../media_link.dart';

abstract interface class MediaRepository {
  /// Empty for a normal web page or a post with no accessible media.
  Future<List<MediaItem>> resolve(LinkContent link);

  /// A player may have no file when first shown. Recheck for a saved
  /// server copy or a public file for the selected item when asked.
  Future<MediaFile?> findDownload(
    Bookmark bookmark, {
    MediaItem? item,
    required bool inGallery,
  });
}

abstract interface class MediaDownloader {
  /// Returns the final file name, or null on cancellation.
  Future<String?> download(
    MediaFile file, {
    required String? title,
    required String? folder,
    required Future<void> cancel,
    required void Function(int received, int total) onProgress,
    required void Function() onSaving,
  });
}
