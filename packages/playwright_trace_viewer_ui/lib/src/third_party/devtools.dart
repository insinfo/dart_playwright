// Copyright 2014 The Chromium Authors. All rights reserved.
// Modifications copyright (c) Microsoft Corporation.
// Ported to Dart; the port's modifications are summarized in this package's
// NOTICE file.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions are
// met:
//
//    * Redistributions of source code must retain the above copyright
// notice, this list of conditions and the following disclaimer.
//    * Redistributions in binary form must reproduce the above
// copyright notice, this list of conditions and the following disclaimer
// in the documentation and/or other materials provided with the
// distribution.
//    * Neither the name of Google Inc. nor the names of its
// contributors may be used to endorse or promote products derived from
// this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
// "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
// LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
// A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
// OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
// LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
// DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
// THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
// Copyright (C) 2007, 2008 Apple Inc.  All rights reserved.
// Copyright (C) 2008, 2009 Anthony Ricaud <rik@webkit.org>
// Copyright (C) 2011 Google Inc. All rights reserved.
// (Same three-clause terms as above; see the upstream file for the full
// text of the Apple notice.)
//
// Upstream source:
// packages/trace-viewer/src/third_party/devtools.ts, itself derived from
// https://github.com/ChromeDevTools/devtools-frontend/blob/5d4c1236/front_end/panels/network/NetworkLogView.ts#L2441

/// "Copy as cURL" and "Copy as Fetch" for a request in the network panel.
///
/// The escaping is the whole value here and the reason this is a faithful
/// transcription rather than a rewrite: a command line that looks right and
/// quotes wrong is worse than no button at all, because it gets pasted into a
/// shell. The Windows branch in particular threads a needle between `cmd.exe`
/// and the MS C runtime parser, and the order of its replacements is load
/// bearing -- the upstream comment explaining why is kept verbatim.
///
/// Split into pure functions that take the request, so the escaping can be
/// tested without a DOM. Upstream reads `navigator.platform` inside the
/// generator; here the platform is a parameter, which is also what lets a test
/// check both branches on one machine.
library;

/// One header of a HAR request.
typedef HarHeader = ({String name, String value});

/// The shape of the request the two generators read.
///
/// A record rather than the HAR entry itself, so the escaping can be exercised
/// without building a trace.
typedef CurlRequest = ({
  String url,
  String method,
  List<HarHeader> headers,
  bool hasCookies,
  String? postData,
});

/// Which shell the command is going to be pasted into.
enum CurlPlatform { unix, win }

/// Most of these are derived from the URL and cURL adds them itself.
///
/// `accept-encoding` is dropped to prevent decompression errors
/// (crbug.com/1015321).
final Set<String> _curlIgnoredHeaders = {
  'accept-encoding',
  'host',
  'method',
  'path',
  'scheme',
  'version',
  'authority',
  'protocol',
};

/// Always escape the `"` characters so that we can use caret escaping.
///
/// Because cmd.exe parser and MS Crt arguments parsers use some of the
/// same escape characters, they can interact with each other in
/// horrible ways, the order of operations is critical.
///
/// Replace `\` with `\\` first because it is an escape character for certain
/// conditions in both parsers.
///
/// Replace all `"` with `\"` to ensure the first parser does not remove it.
///
/// Then escape all characters we are not sure about with `^` to ensure it
/// gets to MS Crt parser safely.
///
/// The `%` character is special because MS Crt parser will try and look for
/// ENV variables and fill them in its place. We cannot escape them with `%`
/// and cannot escape them with `^` (because it's cmd.exe's escape not MS Crt
/// parser); So we can get cmd.exe parser to escape the character after it,
/// if it is followed by a valid beginning character of an ENV variable.
/// This ensures we do not try and double escape another `^` if it was placed
/// by the previous replace.
///
/// Lastly we replace new lines with `^` and TWO new lines because the first
/// new line is there to enact the escape command the second is the character
/// to escape (in this case new line).
///
/// All other whitespace characters are replaced with a single space, as there
/// is no way to enter their literal values in a command line, and they do break
/// the command allowing for injection.
String escapeStringWin(String str) {
  const encapsChars = '^"';
  final escaped = str
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAllMapped(
          RegExp(r"""[^a-zA-Z0-9\s_\-:=+~'\/.',?;()*`]"""), (m) => '^${m[0]}')
      .replaceAllMapped(RegExp(r'%(?=[a-zA-Z0-9_])'), (_) => '%^')
      .replaceAllMapped(RegExp(r'[^ -~\r\n]'), (_) => ' ')
      .replaceAll(RegExp(r'\r?\n|\r'), '^\n\n');
  return '$encapsChars$escaped$encapsChars';
}

/// ANSI-C quoting when the string holds a control character, a `!` or a quote.
///
/// See http://www.gnu.org/software/bash/manual/html_node/ANSI_002dC-Quoting.html
String escapeStringPosix(String str) {
  String escapeCharacter(String x) {
    var hexString = x.codeUnitAt(0).toRadixString(16);
    // Zero pad to four digits to comply with ANSI-C quoting.
    while (hexString.length < 4) {
      hexString = '0$hexString';
    }
    return '\\u$hexString';
  }

  if (RegExp(r"[\x00-\x1F\x7F-\x9F!]|'").hasMatch(str)) {
    final escaped = str
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\n', r'\n')
        .replaceAll('\r', r'\r')
        .replaceAllMapped(
            RegExp(r'[\x00-\x1F\x7F-\x9F!]'), (m) => escapeCharacter(m[0]!));
    return "\$'$escaped'";
  }
  // Use single quote syntax.
  return "'$str'";
}

/// `generateCurlCommand`: the request as a cURL invocation.
///
/// [platform] decides the escaping, and upstream picks it from the platform
/// DevTools itself runs on -- not the one the page ran on -- because the
/// command is going to be pasted into the shell in front of you.
String generateCurlCommand(
  CurlRequest request, {
  required CurlPlatform platform,
}) {
  final ignored = {..._curlIgnoredHeaders};
  final escapeString =
      platform == CurlPlatform.win ? escapeStringWin : escapeStringPosix;

  var command = <String>[];
  command.add(escapeString(request.url)
      .replaceAllMapped(RegExp(r'[\[{}\]]'), (m) => '\\${m[0]}'));

  var inferredMethod = 'GET';
  final data = <String>[];
  final formData = request.postData;
  if (formData != null && formData.isNotEmpty) {
    // Note that formData is not necessarily urlencoded because it might for
    // example come from a fetch request made with an explicitly unencoded body.
    data.add('--data-raw ${escapeString(formData)}');
    ignored.add('content-length');
    inferredMethod = 'POST';
  }

  if (request.method != inferredMethod) {
    command.add('-X ${escapeString(request.method)}');
  }

  for (final header in request.headers) {
    // Translate SPDY v3 headers to HTTP headers.
    final name = header.name.replaceFirst(RegExp(r'^:'), '');
    if (ignored.contains(name.toLowerCase())) continue;
    final value = header.value;
    if (value.trim().isEmpty) {
      // A header passed with -H with no value or only whitespace as its value
      // tells curl to not set the header at all. To post an empty header, you
      // have to terminate it with a semicolon.
      command.add('-H ${escapeString('$name;')}');
    } else if (name.toLowerCase() == 'cookie') {
      command.add('-b ${escapeString(value)}');
    } else {
      command.add('-H ${escapeString('$name: $value')}');
    }
  }
  command = [...command, ...data];

  final separator = command.length >= 3
      ? (platform == CurlPlatform.win ? ' ^\n  ' : ' \\\n  ')
      : ' ';
  return 'curl ${command.join(separator)}';
}

/// Internal and unsafe headers `fetch` refuses to let a page set.
///
/// Kept in sync with `src/net/http/http_util.cc`, which is where upstream
/// takes the list from.
final Set<String> _fetchIgnoredHeaders = {
  'method', 'path', 'scheme', 'version', //
  'accept-charset',
  'accept-encoding',
  'access-control-request-headers',
  'access-control-request-method',
  'connection',
  'content-length',
  'cookie',
  'cookie2',
  'date',
  'dnt',
  'expect',
  'host',
  'keep-alive',
  'origin',
  'referer',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
  'via',
  'user-agent',
};

const _credentialHeaders = {'cookie', 'authorization'};

/// `generateFetchCall`: the request as a `fetch()` call.
String generateFetchCall(CurlRequest request) {
  final headers = <String, String>{};
  for (final header in request.headers) {
    final name = header.name;
    if (_fetchIgnoredHeaders.contains(name.toLowerCase()) ||
        name.contains(':')) {
      continue;
    }
    // `Headers.append` joins repeats with ", ", which is what a browser sends.
    final existing = headers[name];
    headers[name] =
        existing == null ? header.value : '$existing, ${header.value}';
  }

  final credentials = request.hasCookies ||
          request.headers
              .any((h) => _credentialHeaders.contains(h.name.toLowerCase()))
      ? 'include'
      : 'omit';

  String? referrer;
  for (final header in request.headers) {
    if (header.name.toLowerCase() == 'referer') {
      referrer = header.value;
      break;
    }
  }

  // Built by hand rather than through a JSON encoder: upstream emits
  // `JSON.stringify(options, null, 2)`, which drops undefined fields and keeps
  // insertion order, and matching that exactly is the point of the button.
  final options = <String, String>{};
  if (headers.isNotEmpty) options['headers'] = _jsonPretty(headers, 1);
  if (referrer != null) options['referrer'] = _jsonString(referrer);
  final body = request.postData;
  if (body != null) options['body'] = _jsonString(body);
  options['method'] = _jsonString(request.method);
  options['mode'] = _jsonString('cors');
  options['credentials'] = _jsonString(credentials);

  final rendered = options.entries
      .map((e) => '  ${_jsonString(e.key)}: ${e.value}')
      .join(',\n');
  return 'fetch(${_jsonString(request.url)}, {\n$rendered\n});';
}

String _jsonPretty(Map<String, String> map, int level) {
  if (map.isEmpty) return '{}';
  final pad = '  ' * (level + 1);
  final close = '  ' * level;
  final body = map.entries
      .map((e) => '$pad${_jsonString(e.key)}: ${_jsonString(e.value)}')
      .join(',\n');
  return '{\n$body\n$close}';
}

/// A JSON string literal, escaped the way `JSON.stringify` escapes one.
String _jsonString(String value) {
  final buffer = StringBuffer('"');
  for (final rune in value.runes) {
    switch (rune) {
      case 0x22:
        buffer.write(r'\"');
      case 0x5c:
        buffer.write(r'\\');
      case 0x08:
        buffer.write(r'\b');
      case 0x0c:
        buffer.write(r'\f');
      case 0x0a:
        buffer.write(r'\n');
      case 0x0d:
        buffer.write(r'\r');
      case 0x09:
        buffer.write(r'\t');
      default:
        if (rune < 0x20) {
          buffer.write('\\u${rune.toRadixString(16).padLeft(4, '0')}');
        } else {
          buffer.writeCharCode(rune);
        }
    }
  }
  buffer.write('"');
  return buffer.toString();
}
