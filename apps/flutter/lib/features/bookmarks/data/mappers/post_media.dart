import 'dart:convert';

import 'package:html/parser.dart' as html;

import '../../domain/media_link.dart';

/// Reads public post data only. Never evaluate a script from a bookmark.
abstract final class PostMedia {
  static MediaLink? sharedLink(String page) {
    final doc = html.parse(page);
    final url =
        doc.querySelector('link[rel="canonical"]')?.attributes['href'] ??
        doc.querySelector('meta[property="og:url"]')?.attributes['content'];
    return url == null ? null : mediaLink(url);
  }

  // The embed includes JSON strings inside its page scripts. Let jsonDecode
  // handle quotes, Unicode and escaped query strings in the stream URLs.
  static String? _field(String page, String name) {
    final match = RegExp(
      '"$name"'
      r'\s*:\s*("(?:[^"\\]|\\.)*")',
    ).firstMatch(page);
    if (match == null) return null;
    return _decode(match[1]!) as String?;
  }

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  static List<MediaItem> instagram(String page) {
    final context = _field(page, 'contextJSON');
    if (context != null) {
      final data = _decode(context);
      if (data case {'gql_data': {'shortcode_media': final Map post}}) {
        if (post['edge_sidecar_to_children'] case {'edges': final List edges}) {
          final items = [
            for (final edge in edges)
              if (edge case {'node': final Map node}) ?_instagramItem(node),
          ];
          if (items.isNotEmpty) return items;
        }
        final item = _instagramItem(post);
        if (item != null) return [item];
        if (post['is_video'] == true) return const [];
      }
    }
    // Single photos may be plain HTML.
    return _htmlMedia(page, photos: true);
  }

  static MediaItem? _instagramItem(Map node) {
    final video = webUri(node['video_url']);
    if (video != null) return MediaItem(MediaKind.video, video);
    if (node['is_video'] == true) {
      final code = node['shortcode'];
      if (code is! String || !RegExp(r'^[\w-]+$').hasMatch(code)) return null;
      return MediaItem(
        MediaKind.webVideo,
        Uri.https('www.instagram.com', '/reel/$code/'),
      );
    }
    final photo = webUri(node['display_url']);
    return photo == null ? null : MediaItem(MediaKind.photo, photo);
  }

  static List<MediaItem> facebook(String page, {required bool video}) {
    if (video) {
      for (final key in [
        'hd_src',
        'sd_src',
        'browser_native_hd_url',
        'browser_native_sd_url',
      ]) {
        final url = webUri(_field(page, key));
        if (url != null) return [MediaItem(MediaKind.video, url)];
      }
    }
    return _htmlMedia(page, photos: !video);
  }

  static List<MediaItem> _htmlMedia(String page, {required bool photos}) {
    final doc = html.parse(page);
    for (final element in doc.querySelectorAll(
      'video[src], video source[src], meta[property="og:video"], '
      'meta[property="og:video:url"], meta[property="og:video:secure_url"]',
    )) {
      final url = webUri(
        element.attributes['src'] ?? element.attributes['content'],
      );
      if (url != null && !url.path.endsWith('.php')) {
        return [MediaItem(MediaKind.video, url)];
      }
    }
    if (!photos ||
        doc.querySelector('meta[property="og:type"][content^="video"]') !=
            null) {
      return const [];
    }
    final images = <Uri>{
      for (final element in doc.querySelectorAll(
        'img.EmbeddedMediaImage, meta[property="og:image"], meta[property="og:image:url"]',
      ))
        ?webUri(element.attributes['src'] ?? element.attributes['content']),
    };
    return [for (final url in images) MediaItem(MediaKind.photo, url)];
  }

  static List<MediaItem> reddit(String json) {
    final data = _decode(json);
    // Only the first listing is the post. The other one contains comments.
    if (data case [
      {'data': {'children': [{'data': final Map post}, ...]}},
      ...,
    ]) {
      if (post['crosspost_parent_list'] case [final Map original, ...]) {
        return _redditPost(original);
      }
      return _redditPost(post);
    }
    return const [];
  }

  /// Reddit sometimes gives the player only a playlist. Its DASH manifest
  /// can also advertise standalone video files. Restrict these to the same
  /// post and ignore audio tracks, segments and links to other hosts.
  static Uri? redditVideoFile(String manifest, String id) {
    final base = Uri.https('v.redd.it', '/$id/');
    final file = RegExp(r'^/([a-zA-Z0-9]+)/DASH_([0-9]+)\.mp4$');
    Uri? best;
    var height = 0;
    for (final node in html.parse(manifest).querySelectorAll('baseurl')) {
      final ref = Uri.tryParse(node.text.trim());
      if (ref == null) continue;
      final url = base.resolveUri(ref);
      if (!url.isScheme('https') || url.authority != base.authority) continue;
      final match = file.firstMatch(url.path);
      if (match == null || match[1] != id) continue;
      final size = int.tryParse(match[2]!) ?? 0;
      if (size > height) {
        best = url;
        height = size;
      }
    }
    return best;
  }

  /// Android quotes the JavaScript result a second time. Only accept media
  /// hosted by Reddit, even when the page supplies other links.
  static List<MediaItem> redditPage(Object result) {
    if (result is! String) return const [];
    var sources = _decode(result);
    if (sources is String) sources = _decode(sources);
    if (sources is! List) return const [];
    final items = <Uri, MediaItem>{};
    for (final source in sources) {
      final url = _redditUrl(source);
      if (url == null || !url.isScheme('https') || url.hasPort) continue;
      if (url.host == 'v.redd.it') {
        final id = RegExp(r'^/([a-zA-Z0-9]+)(?:/|$)').firstMatch(url.path)?[1];
        if (id == null) continue;
        final stream = Uri.https(url.host, '/$id/HLSPlaylist.m3u8');
        final file = url.path.toLowerCase().endsWith('.mp4')
            ? url
            : items[stream]?.fileUrl;
        items[stream] = MediaItem(MediaKind.video, stream, fileUrl: file);
      } else if (const {'i.redd.it', 'preview.redd.it'}.contains(url.host)) {
        // A gallery slide can contain both a resized preview (with a title
        // and -v0- prefix) and the original. Replacing a map value preserves
        // the position of the first occurrence, even if originals come last.
        final key = _redditPhotoKey(url);
        if (!items.containsKey(key) || url.host == 'i.redd.it') {
          items[key] = MediaItem(MediaKind.photo, url);
        }
      }
    }
    return items.values.toList();
  }

  static Uri _redditPhotoKey(Uri url) {
    final id = RegExp(r'^/(?:[^/]+-v\d+-)?([a-zA-Z0-9]+)\.[a-zA-Z0-9]+$')
        .firstMatch(url.path)?[1];
    return id == null ? url : Uri.https('i.redd.it', '/$id');
  }

  static List<MediaItem> _redditPost(Map post) {
    if (post['gallery_data'] case {'items': final List items}) {
      final metadata = post['media_metadata'];
      if (metadata is! Map) return const [];
      // The metadata map can be in a different order than the gallery.
      final gallery = <MediaItem>[];
      for (final item in items.whereType<Map>()) {
        if (metadata[item['media_id']] case {'s': final Map source}) {
          final video = _redditUrl(source['mp4']);
          final photo = _redditUrl(source['gif'] ?? source['u']);
          if (video != null) {
            gallery.add(MediaItem(MediaKind.video, video));
          } else if (photo != null) {
            gallery.add(MediaItem(MediaKind.photo, photo));
          }
        }
      }
      return gallery;
    }
    for (final media in [post['secure_media'], post['media']]) {
      if (media case {'reddit_video': final Map video}) {
        // HLS includes the audio track that the standalone MP4 often lacks.
        final file = _redditUrl(video['fallback_url']);
        final url = _redditUrl(video['hls_url']) ?? file;
        if (url != null) {
          return [MediaItem(MediaKind.video, url, fileUrl: file)];
        }
      }
    }
    if (post['is_self'] == true) return const [];
    final url = _redditUrl(post['url_overridden_by_dest'] ?? post['url']);
    final link = url == null ? null : mediaLink(url.toString());
    return switch (link?.source) {
      MediaSource.photo => [MediaItem(MediaKind.photo, link!.url)],
      MediaSource.video => [MediaItem(MediaKind.video, link!.url)],
      MediaSource.youtube => [MediaItem(MediaKind.player, link!.url)],
      MediaSource.reel => [MediaItem(MediaKind.webVideo, link!.url)],
      _ => const [],
    };
  }

  static Uri? _redditUrl(Object? value) =>
      value is String ? webUri(value.replaceAll('&amp;', '&')) : null;
}
