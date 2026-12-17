import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

Uri? httpsAddress(String input) {
  final uri = Uri.tryParse(input.trim());
  return uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

class Headline {
  const Headline(this.title, this.link);
  final String title;
  final Uri? link;

  Map<String, Object?> toJson() => {'title': title, 'url': link?.toString()};
}

/// The headlines that contain one of [words] as whole words and were not
/// reported before, each with the word it matched. Their titles join [seen].
List<(Headline, String)> keywordMatches(
  List<Headline> headlines,
  List<String> words,
  Set<String> seen,
) {
  final patterns = [
    for (final word in words)
      if (word.trim().isNotEmpty)
        (
          word.trim(),
          RegExp(
            '(?<![A-Za-z0-9_])'
            '${word.trim().replaceAll('’', "'").split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+')}'
            '(?![A-Za-z0-9_])',
            caseSensitive: false,
          ),
        ),
  ];
  final matches = <(Headline, String)>[];
  for (final headline in headlines) {
    if (seen.contains(headline.title)) continue;
    final text = headline.title.replaceAll('’', "'");
    for (final (word, pattern) in patterns) {
      if (pattern.hasMatch(text)) {
        seen.add(headline.title);
        matches.add((headline, word));
        break;
      }
    }
  }
  return matches;
}

class NewsFeed {
  const NewsFeed(this.url, this.headlines, this.updated);
  final Uri url;
  final List<Headline> headlines;
  final DateTime? updated;

  factory NewsFeed.fromRow(Map<String, Object?> row) {
    final items = jsonDecode(row['headlines'] as String) as List<dynamic>;
    final updated = row['updated'] as int?;
    return NewsFeed(
      Uri.parse(row['url'] as String),
      items
          .map(
            (item) => Headline(
              item['title'] as String,
              httpsAddress(item['url'] as String? ?? ''),
            ),
          )
          .toList(growable: false),
      updated == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(updated, isUtc: true),
    );
  }

  static Iterable<XmlElement> _children(XmlElement node, String name) =>
      node.childElements.where((child) => child.name.local == name);

  static List<Headline> parse(String xml, Uri source) {
    final root = XmlDocument.parse(xml).rootElement;
    final Iterable<XmlElement> items;
    switch (root.name.local) {
      case 'rss':
        final channel = _children(root, 'channel').firstOrNull;
        if (channel == null) {
          throw const FormatException('The RSS feed has no channel.');
        }
        items = _children(channel, 'item');
      case 'RDF':
        items = _children(root, 'item');
      case 'feed':
        items = _children(root, 'entry');
      default:
        throw const FormatException(
          'The address did not return an RSS or Atom feed.',
        );
    }

    final result = <Headline>[];
    final seen = <String>{};
    for (final item in items) {
      final title = _children(
        item,
        'title',
      ).firstOrNull?.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (title == null || title.isEmpty || !seen.add(title)) continue;
      final link = _children(item, 'link').where((element) {
        final rel = element.getAttribute('rel');
        return rel == null || rel == 'alternate';
      }).firstOrNull;
      final linkText = (link?.getAttribute('href') ?? link?.innerText)?.trim();
      final relative = linkText == null ? null : Uri.tryParse(linkText);
      result.add(
        Headline(
          title,
          relative == null || linkText!.isEmpty
              ? null
              : httpsAddress(source.resolveUri(relative).toString()),
        ),
      );
      if (result.length == 20) break;
    }
    return List.unmodifiable(result);
  }

  static HttpClient? _http;
  static HttpClient get _client => _http ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 15);

  static Future<List<Headline>> fetch(Uri source) =>
      _fetch(_client, source).timeout(const Duration(seconds: 15));

  static Future<List<Headline>> _fetch(HttpClient client, Uri source) async {
    var url = source;
    for (var redirects = 0; redirects <= 4; redirects++) {
      final request = await client.getUrl(url);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/rss+xml, application/atom+xml, application/xml, text/xml',
      );
      final response = await request.close();
      if (const [301, 302, 303, 307, 308].contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        final redirect = location == null ? null : Uri.tryParse(location);
        final secure = redirect == null
            ? null
            : httpsAddress(url.resolveUri(redirect).toString());
        if (secure == null) {
          throw const FormatException(
            'The feed returned an invalid HTTPS redirect.',
          );
        }
        final subscription = response.listen(null);
        await subscription.cancel();
        url = secure;
        continue;
      }
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException('The feed returned HTTP ${response.statusCode}.');
      }

      const maxBytes = 1024 * 1024;
      final bytes = BytesBuilder(copy: false);
      await for (final block in response) {
        if (bytes.length + block.length > maxBytes) {
          throw const FormatException('The feed exceeds 1 MB.');
        }
        bytes.add(block);
      }
      return parse(utf8.decode(bytes.takeBytes(), allowMalformed: true), url);
    }
    throw const FormatException('The feed redirected too many times.');
  }
}
