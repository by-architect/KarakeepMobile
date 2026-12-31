import 'media_link.dart';

enum SocialSite {
  reddit('Reddit', ['reddit.com', 'redd.it']),
  facebook('Facebook', ['facebook.com', 'fb.com', 'fb.watch', 'fb.me']),
  instagram('Instagram', ['instagram.com', 'instagr.am']),
  youtube('YouTube', ['youtube.com', 'youtu.be', 'youtube-nocookie.com']);

  const SocialSite(this.label, this.domains);
  final String label;
  final List<String> domains;

  static SocialSite? fromUrl(String url) {
    final host = webUri(url)?.host;
    if (host == null) return null;
    return values
        .where(
          (site) => site.domains.any(
            (domain) => host == domain || host.endsWith('.$domain'),
          ),
        )
        .firstOrNull;
  }
}

/// Only check public post addresses. Never probe arbitrary bookmark hosts,
/// media files, profiles, player embeds or links to individual comments.
typedef SocialPost = ({SocialSite site, Uri url, bool share});

SocialPost? socialPost(String address) {
  final uri = webUri(address);
  if (uri == null || uri.hasPort) return null;
  try {
    return _post(uri);
  } on FormatException {
    return null;
  }
}

SocialPost? _post(Uri uri) {
  final host = uri.host.replaceFirst(RegExp(r'^(?:www|m)\.'), '');
  final path = uri.path;
  final query = uri.queryParameters;
  SocialPost post(SocialSite site, Uri url, {bool share = false}) =>
      (site: site, url: url, share: share);

  switch (host) {
    case 'reddit.com' || 'old.reddit.com' || 'new.reddit.com' || 'redd.it':
      if (host != 'redd.it' &&
          RegExp(r'^/(?:r/\w+/)?s/[\w-]+/?$').hasMatch(path)) {
        return post(
          SocialSite.reddit,
          Uri.https('www.reddit.com', path),
          share: true,
        );
      }
      final id =
          (host == 'redd.it'
                  ? RegExp(r'^/([a-zA-Z0-9]+)/?$')
                  : RegExp(
                      r'^/(?:(?:r/\w+/)?comments|gallery)/([a-zA-Z0-9]+)(?:/[^/]+)?/?$',
                    ))
              .firstMatch(path)?[1];
      if (id == null || query.containsKey('comment')) return null;
      return post(
        SocialSite.reddit,
        Uri.https('www.reddit.com', '/comments/$id.json', {
          'raw_json': '1',
          'limit': '1',
        }),
      );

    case 'fb.watch' || 'fb.me':
      if (!RegExp(r'^/[\w-]+/?$').hasMatch(path)) return null;
      return post(SocialSite.facebook, Uri.https(host, path), share: true);
    case 'facebook.com' || 'fb.com':
      const site = SocialSite.facebook;
      const domain = 'www.facebook.com';
      if (query.containsKey('comment_id')) return null;
      if (RegExp(r'^/share/(?:[prv]/)?[\w-]+/?$').hasMatch(path)) {
        return post(site, Uri.https(domain, path), share: true);
      }
      if (RegExp(
        r'^/(?:reels?|[\w.]+/videos|[\w.]+/posts|groups/[\w.]+/(?:posts|permalink))/(?:\d+|pfbid\w+)/?$',
      ).hasMatch(path)) {
        return post(site, Uri.https(domain, path));
      }
      final key = switch (path) {
        '/watch' || '/watch/' || '/video.php' => 'v',
        '/photo' || '/photo/' || '/photo.php' => 'fbid',
        '/story.php' || '/permalink.php' => 'story_fbid',
        _ => null,
      };
      if (key == null ||
          !RegExp(r'^(?:\d+|pfbid\w+)$').hasMatch(query[key] ?? '')) {
        return null;
      }
      return post(
        site,
        Uri.https(domain, path, {
          key: query[key],
          if (key == 'story_fbid' &&
              RegExp(r'^\d+$').hasMatch(query['id'] ?? ''))
            'id': query['id'],
        }),
      );

    case 'instagram.com' || 'instagr.am':
      if (RegExp(r'^/share/(?:reel/)?[\w-]+/?$').hasMatch(path)) {
        return post(
          SocialSite.instagram,
          Uri.https('www.instagram.com', path),
          share: true,
        );
      }
      final match = RegExp(r'^/(?:[\w.]+/)?(p|reel|tv)/([\w-]+)/?$')
          .firstMatch(path);
      if (match == null || match[2] == 'audio') return null;
      return post(
        SocialSite.instagram,
        Uri.https('www.instagram.com', '/${match[1]}/${match[2]}/'),
      );

    case 'youtube.com' || 'youtu.be':
      final target = mediaLink(uri.toString());
      if (target?.source != MediaSource.youtube) return null;
      return post(
        SocialSite.youtube,
        Uri.https('www.youtube.com', '/watch', {
          'v': target!.url.pathSegments.last,
        }),
      );
  }
  return null;
}
