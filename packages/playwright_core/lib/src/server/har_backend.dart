// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/playwright-core/src/server/harBackend.ts.

import 'dart:convert';
import 'dart:io';

import 'package:playwright_isomorphic/zip.dart';
import 'package:playwright_isomorphic/path.dart' as p;

/// One header as a HAR stores it.
typedef HarHeader = ({String name, String value});

/// What [HarBackend.lookup] decided for a request.
///
/// `action` is `fulfill` (answer with [status], [headers] and [body]),
/// `redirect` (restart the navigation at [redirectURL]), `noentry` (the HAR
/// has nothing for it) or `error` (it has, but the entry is unusable;
/// [message] says why).
class HarLookupResult {
  final String action;
  final String? message;
  final String? redirectURL;
  final int? status;
  final List<HarHeader>? headers;
  final List<int>? body;

  const HarLookupResult(this.action,
      {this.message, this.redirectURL, this.status, this.headers, this.body});
}

/// Answers requests from a recorded HAR, which is what `routeFromHAR`
/// replays.
///
/// A `.zip` HAR holds `*.har` plus the bodies the entries point at with
/// `_file`; a plain `.har` keeps them inline or beside it.
class HarBackend {
  final Map<String, dynamic> _har;
  final String? _baseDir;
  final Archive? _zip;

  HarBackend._(this._har, this._baseDir, this._zip);

  /// Opens [file], a `.har` or a `.zip` holding one.
  static Future<HarBackend> open(String file) async {
    if (file.toLowerCase().endsWith('.zip')) {
      final archive = ZipDecoder().decodeBytes(await File(file).readAsBytes());
      ArchiveFile? harEntry;
      for (final entry in archive) {
        if (entry.isFile && entry.name.endsWith('.har')) {
          harEntry = entry;
          break;
        }
      }
      if (harEntry == null) {
        throw StateError('Specified archive does not have a .har file');
      }
      final har = jsonDecode(utf8.decode(harEntry.content as List<int>))
          as Map<String, dynamic>;
      return HarBackend._(har, null, archive);
    }
    final har =
        jsonDecode(await File(file).readAsString()) as Map<String, dynamic>;
    return HarBackend._(har, p.dirname(p.absolute(file)), null);
  }

  List<Map<String, dynamic>> get _entries =>
      ((_har['log'] as Map?)?['entries'] as List? ?? const [])
          .cast<Map<String, dynamic>>();

  static const _redirectStatus = {301, 302, 303, 307, 308};

  /// Port of `HarBackend.lookup`.
  Future<HarLookupResult> lookup({
    required String url,
    required String method,
    required List<HarHeader> headers,
    List<int>? postData,
    required bool isNavigationRequest,
  }) async {
    Map<String, dynamic>? entry;
    try {
      entry = await _findResponse(url, method, headers, postData);
    } catch (error) {
      return HarLookupResult('error', message: 'HAR error: $error');
    }
    if (entry == null) return const HarLookupResult('noentry');

    // A navigation that was redirected restarts at the final URL, so the
    // document's URL changes the way it did when the HAR was recorded.
    final request = entry['request'] as Map;
    if (request['url'] != url && isNavigationRequest) {
      return HarLookupResult('redirect', redirectURL: request['url'] as String);
    }

    final response = entry['response'] as Map;
    try {
      final body = await _loadContent(response['content'] as Map? ?? const {});
      return HarLookupResult(
        'fulfill',
        status: (response['status'] as num?)?.toInt() ?? 200,
        headers: _headers(response['headers']),
        body: body,
      );
    } catch (error) {
      return HarLookupResult('error', message: '$error');
    }
  }

  static List<HarHeader> _headers(dynamic raw) => [
        for (final header in (raw as List? ?? const []))
          (
            name: '${(header as Map)['name']}',
            value: '${header['value']}',
          ),
      ];

  Future<List<int>> _loadContent(Map content) async {
    final file = content['_file'] as String?;
    if (file != null) {
      final zip = _zip;
      if (zip != null) {
        final entry = zip.findFile(file);
        if (entry == null) throw StateError('HAR entry _file not found: $file');
        return entry.content as List<int>;
      }
      final base = _baseDir!;
      final resolved = p.normalize(p.join(base, file));
      if (!p.isWithin(base, resolved)) {
        throw StateError('HAR entry _file escapes base directory: $file');
      }
      return File(resolved).readAsBytes();
    }
    final text = content['text'] as String? ?? '';
    return content['encoding'] == 'base64'
        ? base64Decode(text)
        : utf8.encode(text);
  }

  Future<Map<String, dynamic>?> _findResponse(String url, String method,
      List<HarHeader> headers, List<int>? postData) async {
    final visited = <Map<String, dynamic>>{};
    while (true) {
      final candidates = <Map<String, dynamic>>[];
      for (final candidate in _entries) {
        final request = candidate['request'] as Map;
        if (request['url'] != url || request['method'] != method) continue;
        final recorded = request['postData'] as Map?;
        if (method == 'POST' && postData != null && recorded != null) {
          final buffer = await _loadContent(recorded);
          if (!_bytesEqual(buffer, postData)) {
            // Multipart bodies differ only by their random boundary.
            final boundary = _multipartBoundary(headers);
            if (boundary == null) continue;
            final recordedBoundary =
                _multipartBoundary(_headers(request['headers']));
            if (recordedBoundary == null) continue;
            final live = utf8
                .decode(postData, allowMalformed: true)
                .replaceAll(boundary, '');
            final stored = utf8
                .decode(buffer, allowMalformed: true)
                .replaceAll(recordedBoundary, '');
            if (live != stored) continue;
          }
        }
        candidates.add(candidate);
      }
      if (candidates.isEmpty) return null;

      var entry = candidates.first;
      // The one with the most headers in common wins.
      if (candidates.length > 1) {
        final live = {
          for (final h in headers) '${h.name.toLowerCase()}:${h.value}'
        };
        var best = -1;
        for (final candidate in candidates) {
          var matches = 0;
          for (final h in _headers((candidate['request'] as Map)['headers'])) {
            if (live.contains('${h.name.toLowerCase()}:${h.value}')) matches++;
          }
          if (matches > best) {
            best = matches;
            entry = candidate;
          }
        }
      }

      if (!visited.add(entry)) {
        throw StateError('Found redirect cycle for $url');
      }

      final response = entry['response'] as Map;
      final status = (response['status'] as num?)?.toInt() ?? 0;
      String? location;
      for (final h in _headers(response['headers'])) {
        if (h.name.toLowerCase() == 'location') location = h.value;
      }
      if (_redirectStatus.contains(status) && location != null) {
        url = Uri.parse(url).resolve(location).toString();
        if ((status == 301 || status == 302) && method == 'POST' ||
            status == 303 && method != 'GET' && method != 'HEAD') {
          // HTTP-redirect fetch step 13.
          method = 'GET';
        }
        continue;
      }
      return entry;
    }
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String? _multipartBoundary(List<HarHeader> headers) {
    for (final h in headers) {
      if (h.name.toLowerCase() != 'content-type') continue;
      if (!h.value.contains('multipart/form-data')) return null;
      return RegExp(r'boundary=(\S+)').firstMatch(h.value)?.group(1);
    }
    return null;
  }
}
