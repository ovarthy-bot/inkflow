import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

/// Bir URL'den çekilen Notion tarzı önizleme verisi — bkz.
/// [LinkPreviewService.fetch] ve BookmarkData (canvas_widget.dart).
class LinkPreviewData {
  final String title;
  final String description;
  final String imageUrl;
  final String faviconUrl;

  const LinkPreviewData({
    this.title = '',
    this.description = '',
    this.imageUrl = '',
    this.faviconUrl = '',
  });
}

/// "/" blok menüsünden eklenen Yer işareti (Bookmark) kartı için, hedef
/// sayfanın HTML'inden Open Graph / temel meta etiketlerini çekip Notion'daki
/// gibi başlık + açıklama + kapak görseli + favicon önizlemesi üretir.
/// Ağ isteği başarısız olursa veya meta etiketleri bulunamazsa null döner;
/// çağıran taraf bu durumda düz URL görünümüne geri döner.
class LinkPreviewService {
  LinkPreviewService._();

  static const Duration _timeout = Duration(seconds: 8);
  static const Map<String, String> _headers = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  static Future<LinkPreviewData?> fetch(String rawUrl) async {
    final uri = _normalize(rawUrl);
    if (uri == null) return null;

    try {
      final response = await http
          .get(uri, headers: _headers)
          .timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }

      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final document = html_parser.parse(body);

      String meta(String key) {
        final el = document.querySelector(
          'meta[property="$key"], meta[name="$key"]',
        );
        return el?.attributes['content']?.trim() ?? '';
      }

      String resolve(String maybeRelative) {
        if (maybeRelative.trim().isEmpty) return '';
        final parsed = Uri.tryParse(maybeRelative.trim());
        if (parsed == null) return '';
        return uri.resolveUri(parsed).toString();
      }

      final title = meta('og:title').isNotEmpty
          ? meta('og:title')
          : (document.querySelector('title')?.text.trim() ?? '');
      final description = meta('og:description').isNotEmpty
          ? meta('og:description')
          : meta('description');
      final image = meta('og:image').isNotEmpty
          ? meta('og:image')
          : meta('twitter:image');

      final faviconHref = document
              .querySelector(
                'link[rel="icon"], link[rel="shortcut icon"], '
                'link[rel="apple-touch-icon"]',
              )
              ?.attributes['href'] ??
          '';
      final favicon = faviconHref.isNotEmpty
          ? resolve(faviconHref)
          : uri.replace(path: '/favicon.ico', query: '').toString();

      if (title.isEmpty && description.isEmpty && image.isEmpty) {
        return LinkPreviewData(faviconUrl: favicon);
      }

      return LinkPreviewData(
        title: title,
        description: description,
        imageUrl: resolve(image),
        faviconUrl: favicon,
      );
    } catch (_) {
      return null;
    }
  }

  static Uri? _normalize(String url) {
    var trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    if (!trimmed.contains('://')) trimmed = 'https://$trimmed';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return null;
    return uri;
  }
}
