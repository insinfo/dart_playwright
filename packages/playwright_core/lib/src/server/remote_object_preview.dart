/// How a handle or a console argument reads as text: upstream's
/// `renderPreview` (one per engine, `*ExecutionContext.ts`) and the
/// `JSHandle` constructor that falls back on the object's type.
library;

/// The engine whose remote object is being rendered: each one describes its
/// objects its own way, and upstream keeps one `renderPreview` per engine.
enum RemoteObjectDialect { chromium, firefox, webkit }

/// The text upstream's `JSHandle` keeps as its preview, and that a console
/// message joins for its `text()`.
///
/// An object reads as the engine renders it, or as `JSHandle@<type>` when it
/// does not; a node as `JSHandle@node` (the element handle replaces that
/// with the node's markup); a value as JavaScript's `String(value)`.
String remoteObjectPreview(
    Map<dynamic, dynamic> remoteObject, RemoteObjectDialect dialect) {
  if (remoteObject['objectId'] != null) {
    if (remoteObject['subtype'] == 'node') return 'JSHandle@node';
    return renderPreview(remoteObject, dialect) ??
        'JSHandle@${_objectType(remoteObject, dialect)}';
  }
  final unserializable = remoteObject['unserializableValue'];
  if (unserializable != null) return '$unserializable';
  if (remoteObject['type'] == 'undefined') return 'undefined';
  return jsString(remoteObject['value']);
}

/// Joins console call arguments with a space, as upstream's
/// `ConsoleMessage.text()` does.
String describeConsoleArgs(dynamic args, RemoteObjectDialect dialect) {
  if (args is! List) return '';
  return args
      .map((arg) => arg is Map ? remoteObjectPreview(arg, dialect) : '$arg')
      .join(' ');
}

/// `subtype || type`, and WebKit's promise, which only its class names.
String _objectType(
    Map<dynamic, dynamic> remoteObject, RemoteObjectDialect dialect) {
  if (dialect == RemoteObjectDialect.webkit &&
      remoteObject['className'] == 'Promise') {
    return 'promise';
  }
  return '${remoteObject['subtype'] ?? remoteObject['type'] ?? ''}';
}

/// `renderPreview` of crExecutionContext.ts, ffExecutionContext.ts and
/// wkExecutionContext.ts.
String? renderPreview(
    Map<dynamic, dynamic> object, RemoteObjectDialect dialect) {
  if (object['type'] == 'undefined') return 'undefined';
  if (dialect == RemoteObjectDialect.firefox) {
    final unserializable = object['unserializableValue'];
    if (unserializable != null) return '$unserializable';
    if (object['type'] == 'symbol') return 'Symbol()';
    final subtype = object['subtype'];
    if (subtype == 'regexp') return 'RegExp';
    if (subtype == 'weakmap') return 'WeakMap';
    if (subtype == 'weakset') return 'WeakSet';
    if (subtype is String && subtype.isNotEmpty) {
      return subtype[0].toUpperCase() + subtype.substring(1);
    }
    if (object.containsKey('value')) return jsString(object['value']);
    return null;
  }
  if (object.containsKey('value')) return jsString(object['value']);
  if (dialect == RemoteObjectDialect.chromium) {
    final unserializable = object['unserializableValue'];
    if (unserializable != null) return '$unserializable';
  }
  final preview = object['preview'];
  final properties = preview is Map ? preview['properties'] : null;
  if (object['description'] == 'Object' && properties is List) {
    return '{${[
      for (final property in properties.whereType<Map>())
        '${property['name']}: ${property['value']}'
    ].join(', ')}}';
  }
  if (object['subtype'] == 'array' && properties is List) {
    return sparseArrayToString(properties.whereType<Map>().toList());
  }
  final description = object['description'];
  return description == null ? null : '$description';
}

/// javascript.ts#sparseArrayToString: `[empty, 1, empty x 8, 2]`.
String sparseArrayToString(List<Map<dynamic, dynamic>> entries) {
  final arrayEntries = <(int, Object?)>[];
  for (final entry in entries) {
    final index = int.tryParse('${entry['name']}');
    if (index == null || index < 0) continue;
    arrayEntries.add((index, entry['value']));
  }
  arrayEntries.sort((a, b) => a.$1.compareTo(b.$1));
  var lastIndex = -1;
  final tokens = <String>[];
  for (final (index, value) in arrayEntries) {
    final emptyItems = index - lastIndex - 1;
    if (emptyItems == 1) {
      tokens.add('empty');
    } else if (emptyItems > 1) {
      tokens.add('empty x $emptyItems');
    }
    tokens.add(value is String ? value : jsString(value));
    lastIndex = index;
  }
  return '[${tokens.join(', ')}]';
}

/// JavaScript's `String(value)` for the values a protocol message carries.
String jsString(Object? value) {
  if (value == null) return 'null';
  if (value is double) {
    if (value == value.truncateToDouble() && value.abs() < 1e21) {
      return value.toInt().toString();
    }
    return value.toString();
  }
  if (value is List)
    return value.map((e) => e == null ? '' : jsString(e)).join(',');
  if (value is Map) return '[object Object]';
  return '$value';
}
