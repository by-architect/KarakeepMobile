import 'entities/bookmark.dart';

enum MediaKind { photo, video, player, webVideo }

/// A download source. Resolve temporary links only when Download is pressed.
class MediaFile {
  const MediaFile._({
    this.url,
    this.assetId,
    this.youtubeId,
    this.video = false,
    this.pdf = false,
  });

  const MediaFile.network(Uri url, {required bool video})
    : this._(url: url, video: video);
  const MediaFile.asset(String assetId, {required bool video})
    : this._(assetId: assetId, video: video);
  const MediaFile.pdfAsset(String assetId)
    : this._(assetId: assetId, pdf: true);
  const MediaFile.pdfLink(Uri url) : this._(url: url, pdf: true);
  const MediaFile.youtube(String id) : this._(youtubeId: id, video: true);

  final Uri? url;
  final String? assetId;
  final String? youtubeId;
  final bool video;
  final bool pdf;

  static MediaFile? videoFile(Uri url) {
    if (_playlist.hasMatch(url.path)) return null;
    return MediaFile.network(url, video: true);
  }
}

/// A playable stream, a photo or a provider's dedicated embedded player.
class MediaItem {
  const MediaItem(this.kind, this.url, {this.assetId, this.fileUrl});

  MediaItem.imageAsset(String id)
    : kind = MediaKind.photo,
      assetId = id,
      fileUrl = null,
      url = Uri(scheme: 'asset', path: id);

  final MediaKind kind;
  final Uri url;
  final String? assetId;
  final Uri? fileUrl;

  MediaFile? get download {
    if (assetId case final id?) {
      return MediaFile.asset(id, video: kind == MediaKind.video);
    }
    if (kind == MediaKind.photo) return MediaFile.network(url, video: false);
    if (kind != MediaKind.video && fileUrl == null) return null;
    return MediaFile.videoFile(fileUrl ?? url);
  }
}

final _playlist = RegExp(r'\.(m3u8|mpd)$', caseSensitive: false);

enum MediaSource {
  photo,
  video,
  youtube,
  reel,
  facebookVideo,
  facebookPhoto,
  instagram,
  reddit,
  share,
}

typedef MediaLink = ({MediaSource source, Uri url});

bool hasMediaLink(LinkContent link) =>
    (link.videoAssetId?.isNotEmpty ?? false) || mediaLink(link.url) != null;

bool isReelCandidate(Bookmark bookmark) => switch (bookmark.content) {
  LinkContent link => hasMediaLink(link),
  AssetContent(assetType: AssetKind.image) => true,
  _ => false,
};

MediaFile? documentDownload(BookmarkContent? content) {
  if (content case AssetContent(assetType: AssetKind.pdf, :final assetId)) {
    return MediaFile.pdfAsset(assetId);
  }
  if (content is LinkContent) {
    final asset = content.pdfAssetId;
    if (asset != null && asset.isNotEmpty) return MediaFile.pdfAsset(asset);
    final uri = webUri(content.url);
    if (uri != null && uri.path.toLowerCase().endsWith('.pdf')) {
      return MediaFile.pdfLink(uri);
    }
  }
  return null;
}

bool isRedditPost(String url) {
  final target = mediaLink(url);
  if (target == null) return false;
  return target.source == MediaSource.reddit ||
      (target.source == MediaSource.share &&
          (target.url.host == 'reddit.com' ||
              target.url.host.endsWith('.reddit.com')));
}

/// Only classify actual post and file addresses. A card's banner or screenshot
/// says nothing about whether the bookmark itself is a photo.
MediaLink? mediaLink(String url) {
  final uri = webUri(url);
  if (uri == null) return null;
  try {
    return _classify(uri);
  } on FormatException {
    // Path segments and query parameters are decoded lazily. A malformed
    // escape in a bookmark must not break the viewer or its neighbours.
    return null;
  }
}

MediaLink? _classify(Uri uri) {
  final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  final host = uri.host;
  bool site(String domain) => host == domain || host.endsWith('.$domain');
  final first = parts.firstOrNull;
  final second = parts.elementAtOrNull(1);

  if (site('youtube.com') || site('youtube-nocookie.com') || site('youtu.be')) {
    final id = site('youtu.be')
        ? first
        : switch (first) {
            'watch' => uri.queryParameters['v'],
            'shorts' || 'embed' || 'live' || 'v' => second,
            _ => null,
          };
    if (id == null || !RegExp(r'^[\w-]{11}$').hasMatch(id)) return null;
    final start = _youtubeStart(uri);
    return (
      source: MediaSource.youtube,
      url: Uri.https('www.youtube-nocookie.com', '/embed/$id', {
        'playsinline': '1',
        'autoplay': '1',
        if (start > 0) 'start': '$start',
      }),
    );
  }

  if (site('instagram.com') || site('instagr.am')) {
    if (first == 'share' && second != null) {
      return (source: MediaSource.share, url: uri);
    }
    // Instagram also shares /<username>/reel/<code>/ links.
    final index = parts.indexWhere(const {'p', 'reel', 'reels', 'tv'}.contains);
    final code = parts.elementAtOrNull(index + 1);
    if (index < 0 ||
        index > 1 ||
        code == null ||
        code == 'audio' ||
        !RegExp(r'^[\w-]+$').hasMatch(code)) {
      return null;
    }
    if (parts[index] != 'p') {
      return (
        source: MediaSource.reel,
        url: Uri.https('www.instagram.com', '/reel/$code/'),
      );
    }
    return (
      source: MediaSource.instagram,
      url: Uri.https('www.instagram.com', '/p/$code/embed/'),
    );
  }

  if (site('fb.watch') || site('fb.me')) {
    return first == null ? null : (source: MediaSource.share, url: uri);
  }
  if (site('facebook.com') || site('fb.com')) {
    if (first == 'share' && second != null) {
      return (source: MediaSource.share, url: uri);
    }
    if (first == 'photo' ||
        first == 'photo.php' ||
        (parts.contains('photos') && parts.last != 'photos')) {
      return (source: MediaSource.facebookPhoto, url: uri);
    }
    final index = parts.indexWhere(const {'videos', 'reel', 'reels'}.contains);
    final id = index >= 0
        ? parts.skip(index + 1).where(_numericId.hasMatch).firstOrNull
        : const {'watch', 'video.php'}.contains(first)
        ? uri.queryParameters['v']
        : null;
    if (id == null || !_numericId.hasMatch(id)) return null;
    if (index >= 0 && parts[index] != 'videos') {
      return (
        source: MediaSource.reel,
        url: Uri.https('www.facebook.com', '/reel/$id'),
      );
    }
    return (
      source: MediaSource.facebookVideo,
      url: Uri.https('www.facebook.com', '/plugins/video.php', {
        'href': 'https://www.facebook.com/watch/?v=$id',
        'show_text': 'false',
        'autoplay': 'true',
      }),
    );
  }

  if (host == 'v.redd.it' && parts.length == 1 && _postId.hasMatch(parts[0])) {
    return (
      source: MediaSource.video,
      url: Uri.https(host, '/$first/HLSPlaylist.m3u8'),
    );
  }
  if (site('reddit.com') || host == 'redd.it') {
    if (first == 'media') {
      final target = webUri(uri.queryParameters['url']);
      if (target != null &&
          const {'i.redd.it', 'preview.redd.it'}.contains(target.host)) {
        return (source: MediaSource.photo, url: target);
      }
      return null;
    }
    if (parts case ['s', _] || ['r', _, 's', _]) {
      return (source: MediaSource.share, url: uri);
    }
    final index = parts.indexWhere(const {'comments', 'gallery'}.contains);
    final id = host == 'redd.it'
        ? first
        : index < 0
        ? null
        : parts.elementAtOrNull(index + 1);
    if (id == null || !_postId.hasMatch(id)) return null;
    return (
      source: MediaSource.reddit,
      url: Uri.https('www.reddit.com', '/comments/$id.json', {
        'raw_json': '1',
        'limit': '1',
      }),
    );
  }

  final file = parts.lastOrNull?.toLowerCase() ?? '';
  if (_videoFile.hasMatch(file)) return (source: MediaSource.video, url: uri);
  if (_imageFile.hasMatch(file)) return (source: MediaSource.photo, url: uri);
  return null;
}

final _numericId = RegExp(r'^\d+$');
final _postId = RegExp(r'^[a-zA-Z0-9]+$');
final _videoFile = RegExp(r'\.(mp4|m4v|mov|webm|m3u8|mpd)$');
final _imageFile = RegExp(r'\.(jpe?g|png|webp|gif|avif|heic|heif|bmp)$');

Uri? webUri(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !(uri.isScheme('https') || uri.isScheme('http')) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

int _youtubeStart(Uri uri) {
  final time =
      uri.queryParameters['start'] ??
      uri.queryParameters['t'] ??
      (uri.fragment.startsWith('t=') ? uri.fragment.substring(2) : '');
  final match = RegExp(r'^(?:(\d+)h)?(?:(\d+)m)?(\d+)?s?$').firstMatch(time);
  int value(int i) => int.tryParse(match?.group(i) ?? '') ?? 0;
  return value(1) * 3600 + value(2) * 60 + value(3);
}
