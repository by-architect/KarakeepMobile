import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/core_providers.dart';
import '../auth/auth_providers.dart';
import 'data/datasources/local/home_preferences_local_data_source.dart';
import 'data/datasources/remote/bookmarks_remote_data_source.dart';
import 'data/repositories/bookmarks_repository_impl.dart';
import 'data/repositories/media_downloader_impl.dart';
import 'data/repositories/media_repository_impl.dart';
import 'data/repositories/post_removal_checker.dart';
import 'domain/entities/bookmark.dart';
import 'domain/media_link.dart';
import 'domain/repositories/bookmarks_repository.dart';
import 'domain/repositories/home_preferences_repository.dart';
import 'domain/repositories/media_repository.dart';
import 'domain/social_post.dart';

/// Composition root for the bookmarks feature.
final bookmarksRepositoryProvider = Provider<BookmarksRepository>((ref) {
  return BookmarksRepositoryImpl(
    BookmarksRemoteDataSource(ref.watch(apiClientProvider)),
  );
});

final mediaRepositoryProvider = Provider.autoDispose<MediaRepository>((ref) {
  final repository = MediaRepositoryImpl(ref.watch(bookmarksRepositoryProvider));
  ref.onDispose(repository.close);
  return repository;
});

final postRemovalCheckProvider =
    Provider.autoDispose<Future<bool> Function(SocialPost)>((ref) {
      final checker = PostRemovalChecker();
      ref.onDispose(checker.close);
      return checker.isRemoved;
    });

final mediaDownloaderProvider = Provider<MediaDownloader>((ref) {
  final downloader = MediaDownloaderImpl(ref.watch(bookmarksRepositoryProvider));
  ref.onDispose(downloader.close);
  return downloader;
});

final bookmarkMediaProvider =
    FutureProvider.autoDispose.family<List<MediaItem>, LinkContent>((ref, link) {
  return ref.watch(mediaRepositoryProvider).resolve(link);
});

final homePreferencesProvider = Provider<HomePreferencesRepository>((ref) {
  return HomePreferencesLocalDataSource(ref.watch(sharedPreferencesProvider));
});

/// Scopes per-account preferences and caches: same user on another server
/// is a different account.
final accountKeyProvider = Provider<String>((ref) {
  final session = ref.watch(currentSessionProvider);
  return '${session.server.baseUrl}|${session.user.id}';
});
