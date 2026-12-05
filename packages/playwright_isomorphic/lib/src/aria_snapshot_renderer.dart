// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/isomorphic/ariaSnapshotRenderer.ts and the
// `yamlEscapeKeyIfNeeded`/`yamlEscapeValueIfNeeded` helpers of
// packages/isomorphic/yaml.ts.

import 'dart:convert';

/// Renders an aria snapshot in upstream's `AriaSnapshotJSON` shape (a list of
/// nodes, each a JSON map with `role`, optional `name`, `ref`, `children` and
/// so on, or a plain string for text) as the snapshot YAML.
///
/// The server side of upstream's `frame.ariaSnapshot()` renders here, after
/// the snapshots of the child frames were stitched into their `iframe` nodes.
/// Upstream's `convertStringsToRegex` option, which only its `codegen` mode
/// uses, is not ported.
String renderAriaSnapshotAsYaml(List<Object?> snapshot) {
  final lines = <String>[];

  void visitText(String text, int depth) {
    final escaped = yamlEscapeValueIfNeeded(text);
    if (escaped.isNotEmpty) lines.add('${_indent(depth)}- text: $escaped');
  }

  String createKey(Map node) {
    var key = '${node['role']}';
    final name = node['name'];
    // Yaml has a limit of 1024 characters per key, and we leave some space
    // for role and attributes.
    if (name is String && name.isNotEmpty && name.length <= 900) {
      final stringifiedName =
          name.startsWith('/') && name.endsWith('/') ? name : jsonEncode(name);
      key += ' $stringifiedName';
    }
    if (node['checked'] == 'mixed') key += ' [checked=mixed]';
    if (node['checked'] == true) key += ' [checked]';
    if (_truthy(node['disabled'])) key += ' [disabled]';
    if (_truthy(node['expanded'])) key += ' [expanded]';
    if (_truthy(node['active'])) key += ' [active]';
    final invalid = node['invalid'];
    if (invalid == 'grammar' || invalid == 'spelling') {
      key += ' [invalid=$invalid]';
    }
    if (invalid == true) key += ' [invalid]';
    if (_truthy(node['level'])) key += ' [level=${node['level']}]';
    if (node['pressed'] == 'mixed') key += ' [pressed=mixed]';
    if (node['pressed'] == true) key += ' [pressed]';
    if (node['selected'] == true) key += ' [selected]';
    if (_truthy(node['ariaHidden'])) key += ' [aria-hidden]';
    final ref = node['ref'];
    if (_truthy(ref)) {
      key += ' [ref=$ref]';
      if (node['cursor'] == 'pointer') key += ' [cursor=pointer]';
    }
    final box = node['box'];
    if (box is Map) {
      key += ' [box=${box['x']},${box['y']},${box['width']},${box['height']}]';
    }
    return key;
  }

  void visit(Map node, int depth) {
    if (node['role'] == 'text') {
      visitText('${node['text'] ?? ''}', depth);
      return;
    }

    final escapedKey =
        '${_indent(depth)}- ${yamlEscapeKeyIfNeeded(createKey(node))}';
    final props = <(String, String)>[
      if (node.containsKey('url')) ('url', '${node['url']}'),
      if (node.containsKey('placeholder'))
        ('placeholder', '${node['placeholder']}'),
    ];
    final text = node['text'] as String?;
    final children = node['children'] as List?;

    if (text == null &&
        props.isEmpty &&
        (children == null || children.isEmpty)) {
      // Leaf node without children.
      lines.add(escapedKey);
    } else if (text != null && props.isEmpty) {
      // Leaf node with just some text inside.
      lines.add('$escapedKey: ${yamlEscapeValueIfNeeded(text)}');
    } else {
      // Node with (optional) props and some children.
      lines.add('$escapedKey:');
      for (final (name, value) in props) {
        lines.add(
            '${_indent(depth + 1)}- /$name: ${yamlEscapeValueIfNeeded(value)}');
      }
      if (text != null) {
        visitText(text, depth + 1);
      } else {
        for (final child in children ?? const []) {
          if (child is String) {
            visitText(child, depth + 1);
          } else {
            visit(child as Map, depth + 1);
          }
        }
      }
    }
  }

  for (final node in snapshot) {
    if (node is String) {
      visitText(node, 0);
    } else {
      visit(node as Map, 0);
    }
  }
  return lines.join('\n');
}

String _indent(int depth) => '  ' * depth;

/// JavaScript truthiness for the JSON values a snapshot node carries.
bool _truthy(Object? value) =>
    value != null && value != false && value != 0 && value != '';

/// yaml.ts#yamlEscapeKeyIfNeeded.
String yamlEscapeKeyIfNeeded(String str) {
  if (!_yamlStringNeedsQuotes(str)) return str;
  return "'${str.replaceAll("'", "''")}'";
}

/// yaml.ts#yamlEscapeValueIfNeeded.
String yamlEscapeValueIfNeeded(String str) {
  if (!_yamlStringNeedsQuotes(str)) return str;
  final escaped =
      str.replaceAllMapped(RegExp(r'[\\"\x00-\x1f\x7f-\x9f]'), (match) {
    final c = match[0]!;
    switch (c) {
      case r'\':
        return r'\\';
      case '"':
        return r'\"';
      case '\b':
        return r'\b';
      case '\f':
        return r'\f';
      case '\n':
        return r'\n';
      case '\r':
        return r'\r';
      case '\t':
        return r'\t';
      default:
        return '\\x${c.codeUnitAt(0).toRadixString(16).padLeft(2, '0')}';
    }
  });
  return '"$escaped"';
}

bool _yamlStringNeedsQuotes(String str) {
  if (str.isEmpty) return true;
  // Strings with leading or trailing whitespace need quotes.
  if (RegExp(r'^\s|\s$').hasMatch(str)) return true;
  // Strings containing control characters need quotes.
  if (RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]').hasMatch(str)) {
    return true;
  }
  // Strings starting with '-' need quotes.
  if (str.startsWith('-')) return true;
  // Strings containing ':' or '\n' followed by a space or at the end need
  // quotes.
  if (RegExp(r'[\n:](\s|$)').hasMatch(str)) return true;
  // Strings containing '#' preceded by a space need quotes (comment
  // indicator).
  if (RegExp(r'\s#').hasMatch(str)) return true;
  // Strings that contain line breaks need quotes.
  if (RegExp(r'[\n\r]').hasMatch(str)) return true;
  // Strings starting with indicator characters or quotes need quotes.
  if (RegExp(r'''^[&*\],?!>|@"'#%]''').hasMatch(str)) return true;
  // Strings containing special characters that could cause ambiguity.
  if (RegExp(r'[{}`]').hasMatch(str)) return true;
  // YAML array starts with [.
  if (str.startsWith('[')) return true;
  // Non-string types recognized by YAML.
  if (_isJsNumber(str) ||
      const ['y', 'n', 'yes', 'no', 'true', 'false', 'on', 'off', 'null']
          .contains(str.toLowerCase())) {
    return true;
  }
  return false;
}

/// `!isNaN(Number(str))` for a string without surrounding whitespace (those
/// were quoted already): a decimal literal, `Infinity`, or a `0x`/`0b`/`0o`
/// integer.
bool _isJsNumber(String str) =>
    RegExp(r'^[+-]?(Infinity|(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?)$')
        .hasMatch(str) ||
    RegExp(r'^0([xX][0-9a-fA-F]+|[bB][01]+|[oO][0-7]+)$').hasMatch(str);
