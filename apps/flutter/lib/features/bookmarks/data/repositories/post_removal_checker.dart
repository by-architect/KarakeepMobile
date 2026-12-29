import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import '../../domain/social_post.dart';

/// Public requests use neither the Karakeep client nor browser cookies.
/// Failure to load a page, an empty player or a generic "unavailable" page
/// can all mean a private post. Require a positive removal signal.
class PostRemovalChecker {
  PostRemovalChecker({HttpClientAdapter? adapter}) {
    if (adapter != null) _public.httpClientAdapter = adapter;
  }

  final _public = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: false,
      responseType: ResponseType.stream,
      validateStatus: (_) => true,
    ),
  );

  void close() => _public.close(force: true);

  Future<bool> isRemoved(SocialPost post) async {
    try {
      final response = await _public.getUri<ResponseBody>(post.url);
      final body = response.data!;
      final status = response.statusCode;
      if (post.share) {
        // A broken share link says nothing about the underlying post.
        final String? location;
        if (status == 200) {
          final page = await _read(body);
          if (page == null) return false;
          location = html
              .parse(page)
              .querySelector('link[rel="canonical"]')
              ?.attributes['href'];
        } else {
          await body.stream.listen(null).cancel();
          if (!const {301, 302, 303, 307, 308}.contains(status)) return false;
          location = response.headers.value('location');
        }
        if (location == null) return false;
        final next = socialPost(post.url.resolve(location).toString());
        if (next == null || next.share || next.site != post.site) return false;
        return await isRemoved(next);
      }
      if (status != 200 && status != 404) {
        await body.stream.listen(null).cancel();
        // HTTP Gone on a post itself. An API endpoint can disappear too.
        return status == 410 && post.site != SocialSite.reddit;
      }
      final page = await _read(body);
      if (page == null) return false;
      return switch (post.site) {
        SocialSite.reddit => _reddit(post.url, page),
        SocialSite.facebook || SocialSite.instagram => _meta(page),
        SocialSite.youtube => _youtube(post.url, page),
      };
    } on Exception {
      // Timeouts, rate limits, malformed pages and blocked requests are
      // inconclusive. In particular, a 404 alone can hide a private post.
      return false;
    }
  }

  Future<String?> _read(ResponseBody body) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body.stream) {
      if (bytes.length + chunk.length > 2 * 1024 * 1024) return null;
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  bool _reddit(Uri url, String page) {
    // Ignore comments, crossposts, deleted accounts and lookalike text in
    // the title. Only the original submission's own status counts.
    if (jsonDecode(page) case [
      {'data': {'children': [{'kind': 't3', 'data': final Map post}, ...]}},
      ...,
    ]) {
      if ('${post['id']}.json' != url.pathSegments.last) return false;
      return const {
            'deleted',
            'moderator',
            'reddit',
            'admin_takedown',
            'copyright_takedown',
          }.contains(post['removed_by_category']) ||
          (post['author'] == '[deleted]' &&
              const {'[deleted]', '[removed]'}.contains(post['selftext']));
    }
    return false;
  }

  bool _meta(String page) {
    if (!RegExp('deleted|removed', caseSensitive: false).hasMatch(page)) {
      return false;
    }
    final doc = html.parse(page);
    if (doc.querySelector('form[action*="login"], meta[property="og:url"]') !=
        null) {
      return false;
    }
    final heading = doc.querySelector(
      'h1, [role="main"] h2, [role="main"] [role="heading"]',
    );
    final text = heading?.text.trim() ?? '';
    return RegExp(
      r'^(?:this|the) (?:post|reel|video|photo|content) (?:has been|was) '
      r'(?:deleted|removed)(?: by (?:the author|its author|Facebook|Instagram))?\.?$',
      caseSensitive: false,
    ).hasMatch(text);
  }

  bool _youtube(Uri url, String page) {
    // Only the main player's status counts. Recommendations and comments
    // can contain errors for other videos.
    final raw = page.trimLeft().startsWith('{')
        ? page
        : RegExp(
            r'<script\b[^>]*>\s*(?:var\s+)?ytInitialPlayerResponse\s*=\s*(\{.*?\})\s*;',
            dotAll: true,
          ).firstMatch(page)?[1];
    if (raw == null) return false;
    final data = jsonDecode(raw);
    if (data case {'videoDetails': {'videoId': final String id}}
        when id != url.queryParameters['v']) {
      return false;
    }
    return switch (data) {
      {
        'playabilityStatus': {'status': 'ERROR', 'reason': final String reason},
      } =>
        reason.startsWith('This video has been removed'),
      _ => false,
    };
  }
}
