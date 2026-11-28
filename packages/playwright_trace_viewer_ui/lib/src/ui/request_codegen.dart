// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/trace-viewer/src/ui/codegen.ts

/// "Copy as Playwright": a recorded request as an API request call in the
/// trace's own language.
///
/// The four upstream generators -- JavaScript, Python, C# and Java -- are
/// transcribed as they are, quirks included (JavaScript lowercases a method it
/// has no shortcut for; Python's call has no trailing semicolon). A fifth one
/// writes this port's Dart API, `page.request.get(...)` and friends, which
/// upstream has no counterpart for.
///
/// Pure Dart with no DOM, so the shapes can be tested on the VM.
library;

import 'dart:convert';

import 'package:playwright_trace_viewer/playwright_trace_viewer.dart';

/// `APIRequestCodegen`.
abstract interface class ApiRequestCodegen {
  /// The call that repeats [request], with [body] as its data.
  String generatePlaywrightRequestCall(HarRequest request, String? body);
}

/// `getAPIRequestCodeGen`: the generator for [language], the trace's
/// `sdkLanguage`. Throws for a language with none, as upstream does; the copy
/// button reports that as a failed copy.
ApiRequestCodegen getApiRequestCodegen(String language) => switch (language) {
      'javascript' => _JsCodegen(),
      'python' => _PythonCodegen(),
      'csharp' => _CSharpCodegen(),
      'java' => _JavaCodegen(),
      'dart' => _DartCodegen(),
      _ => throw ArgumentError('Unsupported language: $language'),
    };

const _shortcutMethods = ['delete', 'get', 'head', 'post', 'put', 'patch'];

/// What `new URL(request.url)` gives upstream: `origin + pathname`, and the
/// query as `Object.fromEntries(searchParams)` -- a repeated name keeps its
/// last value, at the position of its first.
({String base, List<MapEntry<String, String>> query}) _splitUrl(String url) {
  final uri = Uri.parse(url);
  final path = uri.path.isEmpty ? '/' : uri.path;
  final base = uri.hasAuthority
      ? '${uri.scheme}://${uri.authority}$path'
      : '${uri.scheme}:$path';
  final query = <MapEntry<String, String>>[];
  if (uri.hasQuery && uri.query.isNotEmpty) {
    for (final pair in uri.query.split('&')) {
      if (pair.isEmpty) continue;
      final separator = pair.indexOf('=');
      final name = separator == -1 ? pair : pair.substring(0, separator);
      final value = separator == -1 ? '' : pair.substring(separator + 1);
      query.add(MapEntry(
          Uri.decodeQueryComponent(name), Uri.decodeQueryComponent(value)));
    }
  }
  return (base: base, query: query);
}

/// `Object.fromEntries`: the last value of a repeated key wins, and the key
/// stays where it first appeared.
Map<String, String> _fromEntries(Iterable<MapEntry<String, String>> entries) {
  final map = <String, String>{};
  for (final entry in entries) {
    map[entry.key] = entry.value;
  }
  return map;
}

Map<String, String> _headers(HarRequest request) =>
    _fromEntries(request.headers.map((h) => MapEntry(h.name, h.value)));

String _json(String value) => jsonEncode(value);

class _JsCodegen implements ApiRequestCodegen {
  @override
  String generatePlaywrightRequestCall(HarRequest request, String? body) {
    var method = request.method.toLowerCase();
    final url = _splitUrl(request.url);
    final options = <String, Object>{};
    if (!_shortcutMethods.contains(method)) {
      options['method'] = method;
      method = 'fetch';
    }
    if (url.query.isNotEmpty) options['params'] = _fromEntries(url.query);
    if (body != null && body.isNotEmpty) options['data'] = body;
    if (request.headers.isNotEmpty) options['headers'] = _headers(request);

    final params = ["'${url.base}'"];
    if (options.isNotEmpty) params.add(_prettyPrint(options));
    return 'await page.request.$method(${params.join(', ')});';
  }

  String _prettyPrint(Object? obj, [int indent = 2, int level = 0]) {
    if (obj == null) return 'null';
    if (obj is String) return _stringLiteral(obj);
    if (obj is! Map) return '$obj';
    if (obj.isEmpty) return '{}';
    final spaces = ' ' * (level * indent);
    final nextSpaces = ' ' * ((level + 1) * indent);
    final entries = obj.entries.map((entry) {
      final key = entry.key as String;
      final value = _prettyPrint(entry.value, indent, level + 1);
      final formattedKey = RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$]*$').hasMatch(key)
          ? key
          : _stringLiteral(key);
      return '$nextSpaces$formattedKey: $value';
    }).join(',\n');
    return '{\n$entries\n$spaces}';
  }

  /// Upstream's, as it is: a value with a line break goes into a template
  /// literal, and a backtick or `${` inside it is not escaped.
  String _stringLiteral(String v) {
    v = v.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
    if (v.contains('\n') || v.contains('\r') || v.contains('\t')) {
      return '`$v`';
    }
    return "'$v'";
  }
}

class _PythonCodegen implements ApiRequestCodegen {
  @override
  String generatePlaywrightRequestCall(HarRequest request, String? body) {
    final url = _splitUrl(request.url);
    final params = ['"${url.base}"'];

    var method = request.method.toLowerCase();
    if (!_shortcutMethods.contains(method)) {
      params.add('method="$method"');
      method = 'fetch';
    }

    if (url.query.isNotEmpty) {
      params.add('params=${_prettyPrint(_fromEntries(url.query))}');
    }
    if (body != null && body.isNotEmpty)
      params.add('data=${_prettyPrint(body)}');
    if (request.headers.isNotEmpty) {
      params.add('headers=${_prettyPrint(_headers(request))}');
    }

    final paramsString = params.length == 1
        ? params[0]
        : '\n${params.map((p) => _indent(p, 2)).join(',\n')}\n';
    return 'await page.request.$method($paramsString)';
  }

  String _indent(String v, int level) =>
      v.split('\n').map((s) => '${' ' * level}$s').join('\n');

  String _prettyPrint(Object? obj, [int indent = 2, int level = 0]) {
    if (obj == null) return 'None';
    if (obj is String) return _json(obj);
    if (obj is bool) return obj ? 'True' : 'False';
    if (obj is! Map) return '$obj';
    if (obj.isEmpty) return '{}';
    final spaces = ' ' * (level * indent);
    final nextSpaces = ' ' * ((level + 1) * indent);
    final entries = obj.entries
        .map((entry) => '$nextSpaces${_json(entry.key as String)}: '
            '${_prettyPrint(entry.value, indent, level + 1)}')
        .join(',\n');
    return '{\n$entries\n$spaces}';
  }
}

class _CSharpCodegen implements ApiRequestCodegen {
  @override
  String generatePlaywrightRequestCall(HarRequest request, String? body) {
    final url = _splitUrl(request.url);
    final options = <String, Object>{};

    var method = request.method.toLowerCase();
    if (!_shortcutMethods.contains(method)) {
      options['Method'] = method;
      method = 'fetch';
    }

    if (url.query.isNotEmpty) options['Params'] = _fromEntries(url.query);
    if (body != null && body.isNotEmpty) options['Data'] = body;
    if (request.headers.isNotEmpty) options['Headers'] = _headers(request);

    final params = ['"${url.base}"'];
    if (options.isNotEmpty) params.add(_prettyPrint(options));
    return 'await request.${_toFunctionName(method)}(${params.join(', ')});';
  }

  String _toFunctionName(String method) =>
      '${method[0].toUpperCase()}${method.substring(1)}Async';

  String _prettyPrint(Object? obj, [int indent = 2, int level = 0]) {
    if (obj == null) return 'null';
    if (obj is String) return _json(obj);
    if (obj is bool) return obj ? 'true' : 'false';
    if (obj is! Map) return '$obj';
    if (obj.isEmpty) return 'new {}';
    final spaces = ' ' * (level * indent);
    final nextSpaces = ' ' * ((level + 1) * indent);
    final entries = obj.entries.map((entry) {
      final key = entry.key as String;
      final value = _prettyPrint(entry.value, indent, level + 1);
      final formattedKey = level == 0 ? key : '[${_json(key)}]';
      return '$nextSpaces$formattedKey = $value';
    }).join(',\n');
    return 'new() {\n$entries\n$spaces}';
  }
}

class _JavaCodegen implements ApiRequestCodegen {
  @override
  String generatePlaywrightRequestCall(HarRequest request, String? body) {
    final split = _splitUrl(request.url);
    final params = ['"${split.base}"'];
    final options = <String>[];

    var method = request.method.toLowerCase();
    if (!_shortcutMethods.contains(method)) {
      options.add('setMethod("$method")');
      method = 'fetch';
    }

    // Every pair, repeats included: upstream iterates `searchParams` here
    // rather than building an object from it.
    for (final entry in split.query) {
      options.add('setQueryParam(${_json(entry.key)}, ${_json(entry.value)})');
    }
    if (body != null && body.isNotEmpty) options.add('setData(${_json(body)})');
    for (final header in request.headers) {
      options.add('setHeader(${_json(header.name)}, ${_json(header.value)})');
    }

    if (options.isNotEmpty) {
      params.add('RequestOptions.create()\n  .${options.join('\n  .')}\n');
    }
    return 'request.$method(${params.join(', ')});';
  }
}

/// This port's `APIRequestContext`: the shortcuts take the same named
/// arguments `fetch` does, and `fetch` takes the method as one of them.
///
/// The method is passed as recorded rather than lowercased, because an HTTP
/// method is case sensitive and this API does not normalize it.
class _DartCodegen implements ApiRequestCodegen {
  @override
  String generatePlaywrightRequestCall(HarRequest request, String? body) {
    final url = _splitUrl(request.url);
    var method = request.method.toLowerCase();
    final args = [_quote(url.base)];
    if (!_shortcutMethods.contains(method)) {
      args.add('method: ${_quote(request.method)}');
      method = 'fetch';
    }
    if (url.query.isNotEmpty) {
      args.add('params: ${_map(_fromEntries(url.query))}');
    }
    if (body != null && body.isNotEmpty) args.add('data: ${_quote(body)}');
    if (request.headers.isNotEmpty) {
      args.add('headers: ${_map(_headers(request))}');
    }
    if (args.length == 1) return 'await page.request.$method(${args[0]});';
    return 'await page.request.$method(\n'
        '${args.map((a) => '  ${a.replaceAll('\n', '\n  ')}').join(',\n')},\n'
        ');';
  }

  String _map(Map<String, String> map) {
    final entries = map.entries
        .map((e) => '  ${_quote(e.key)}: ${_quote(e.value)},')
        .join('\n');
    return '{\n$entries\n}';
  }

  /// A single quoted Dart literal: on top of JSON's escapes, `$` would
  /// interpolate and `'` would end the string.
  String _quote(String text) {
    final json = jsonEncode(text);
    final body = json
        .substring(1, json.length - 1)
        .replaceAll(r'\"', '"')
        .replaceAll(r'$', r'\$')
        .replaceAll("'", r"\'");
    return "'$body'";
  }
}
