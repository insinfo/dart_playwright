// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/trace-viewer/src/ui/networkResourceDetails.tsx
// (the helpers below the components), packages/isomorphic/mimeType.ts and
// the request half of packages/trace-viewer/src/third_party/devtools.ts.

/// The parts of the request details panel that need no DOM: what the copy
/// buttons hand the generators, and how a body is pretty printed.
///
/// Kept apart from `network_resource_details.dart` so the VM tests can reach
/// them; that file imports `package:web`, which only compiles for the web.
library;

import 'dart:convert';

import 'package:playwright_trace_viewer/playwright_trace_viewer.dart';

import '../third_party/devtools.dart';

/// The request as the cURL and fetch generators read it.
///
/// [postData] is the body text, already fetched when the trace stored it as a
/// file -- upstream's `fetchRequestPostData` -- and null when the request had
/// no body at all, which is not the same as an empty one to `fetch`.
CurlRequest curlRequestFromHar(HarRequest request, {String? postData}) => (
      url: request.url,
      method: request.method,
      headers: [
        for (final header in request.headers)
          (name: header.name, value: header.value),
      ],
      hasCookies: request.cookies.isNotEmpty,
      postData: postData,
    );

/// The platform upstream reads from `navigator.platform` inside the cURL
/// generator: the command is for the shell of the person reading the trace.
CurlPlatform curlPlatformFor(String navigatorPlatform) =>
    navigatorPlatform.contains('Win') ? CurlPlatform.win : CurlPlatform.unix;

/// `isJsonMimeType`.
bool isJsonMimeType(String mimeType) => RegExp(
        r'^(application\/json|application\/.*?\+json|text\/(x-)?json)(;\s*charset=.*)?$')
    .hasMatch(mimeType);

/// `isXmlMimeType`.
bool isXmlMimeType(String mimeType) => RegExp(
        r'^(application\/xml|application\/.*?\+xml|text\/xml)(;\s*charset=.*)?$')
    .hasMatch(mimeType);

/// `statusClass`: the dot beside the status code.
String statusClass(int statusCode) {
  if (statusCode < 300 || statusCode == 304) return 'green-circle';
  if (statusCode < 400) return 'yellow-circle';
  return 'red-circle';
}

final RegExp _inlineTagPattern = RegExp(r'<[^>]+>[^<]*<\/');

/// `formatXml`.
String formatXml(String xml, [String indent = '  ']) {
  var depth = 0;
  final lines = <String>[];
  final tokens = xml.replaceAll(RegExp(r'>\s*<'), '>\n<').split('\n');
  for (final token in tokens) {
    final trimmed = token.trim();
    if (trimmed.isEmpty) continue;
    if (trimmed.startsWith('</')) {
      depth = depth - 1 < 0 ? 0 : depth - 1;
      lines.add('${indent * depth}$trimmed');
    } else if (trimmed.endsWith('/>') ||
        trimmed.startsWith('<?') ||
        _inlineTagPattern.hasMatch(trimmed)) {
      lines.add('${indent * depth}$trimmed');
    } else if (trimmed.startsWith('<')) {
      lines.add('${indent * depth}$trimmed');
      depth++;
    } else {
      lines.add('${indent * depth}$trimmed');
    }
  }
  return lines.join('\n');
}

/// `formatJson`: `JSON.stringify(JSON.parse(json), null, 2)`.
///
/// Upstream reaches for `JSON.rawJSON` so that an integer past 2^53 is not
/// rounded on the way through a double. dart2js parses into doubles too, so
/// this goes one step further: the text is validated with [jsonDecode] and
/// then re-indented token by token, which leaves every number -- and every
/// string -- exactly as the server sent it.
String formatJson(String json) {
  jsonDecode(json); // Throws on malformed input, which is the error badge.
  final out = StringBuffer();
  var depth = 0;
  var i = 0;
  void newline() => out
    ..write('\n')
    ..write('  ' * depth);
  while (i < json.length) {
    final c = json[i];
    if (c == '"') {
      final start = i++;
      while (i < json.length && json[i] != '"') {
        if (json[i] == r'\') i++;
        i++;
      }
      out.write(json.substring(start, ++i));
      continue;
    }
    if (c == ' ' || c == '\n' || c == '\r' || c == '\t') {
      i++;
      continue;
    }
    if (c == '{' || c == '[') {
      // An empty container stays on one line, as JSON.stringify writes it.
      var j = i + 1;
      while (j < json.length && ' \n\r\t'.contains(json[j])) {
        j++;
      }
      final close = c == '{' ? '}' : ']';
      if (j < json.length && json[j] == close) {
        out.write('$c$close');
        i = j + 1;
        continue;
      }
      out.write(c);
      depth++;
      newline();
      i++;
      continue;
    }
    if (c == '}' || c == ']') {
      depth--;
      newline();
      out.write(c);
      i++;
      continue;
    }
    if (c == ',') {
      out.write(',');
      newline();
      i++;
      continue;
    }
    if (c == ':') {
      out.write(': ');
      i++;
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

/// `formatBody`: pretty prints [body] when [contentType] says how.
///
/// Throws when the body does not parse as what it claims to be; the caller
/// shows the raw text with an error badge then, as upstream does.
String formatBody(String body, String? contentType) {
  if (body.trim().isEmpty || contentType == null || contentType.isEmpty) {
    return body;
  }
  if (isJsonMimeType(contentType)) return formatJson(body);
  if (isXmlMimeType(contentType)) return formatXml(body);
  if (contentType.contains('application/x-www-form-urlencoded')) {
    return Uri.decodeComponent(body);
  }
  return body;
}

/// `useFormattedBody`: the text to show, and whether formatting failed.
({String text, bool error}) formattedBody(
    String? text, String? mimeType, bool showFormatted) {
  if (text == null) return (text: '', error: false);
  if (!showFormatted) return (text: text, error: false);
  try {
    return (text: formatBody(text, mimeType), error: false);
  } on Object {
    return (text: text, error: true);
  }
}
