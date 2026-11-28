import 'dart:convert';

import 'page.dart';

/// The `localStorage` or `sessionStorage` of a page's main frame.
///
/// Upstream's `WebStorage` (`page.localStorage`, `page.sessionStorage`): each
/// call evaluates the matching `Storage` method in the main frame, so it
/// reads and writes the storage of the origin the page is on right now.
abstract class WebStorage {
  /// Every entry, in the storage's own key order.
  Future<List<({String name, String value})>> items();

  /// The value stored under [name], or null.
  Future<String?> getItem(String name);

  /// Store [value] under [name].
  Future<void> setItem(String name, String value);

  /// Remove the entry [name].
  Future<void> removeItem(String name);

  /// Remove every entry.
  Future<void> clear();
}

class WebStorageImpl implements WebStorage {
  final Page _page;

  /// `local` or `session`.
  final String _kind;

  WebStorageImpl(this._page, this._kind);

  String get _storage => '${_kind}Storage';

  @override
  Future<List<({String name, String value})>> items() async {
    // page.ts `webStorageItems`.
    final result = await _page.mainFrame().evaluate('''
      () => {
        const result = [];
        for (let i = 0; i < $_storage.length; i++) {
          const name = $_storage.key(i);
          if (name !== null)
            result.push({ name, value: $_storage.getItem(name) ?? '' });
        }
        return result;
      }
    ''');
    return [
      for (final entry in (result as List? ?? const []).cast<Map>())
        (name: '${entry['name']}', value: '${entry['value']}'),
    ];
  }

  @override
  Future<String?> getItem(String name) async {
    final value = await _page
        .mainFrame()
        .evaluate('() => $_storage.getItem(${jsonEncode(name)})');
    return value as String?;
  }

  @override
  Future<void> setItem(String name, String value) async {
    await _page.mainFrame().evaluate(
        '() => { $_storage.setItem(${jsonEncode(name)}, ${jsonEncode(value)}); }');
  }

  @override
  Future<void> removeItem(String name) async {
    await _page
        .mainFrame()
        .evaluate('() => { $_storage.removeItem(${jsonEncode(name)}); }');
  }

  @override
  Future<void> clear() async {
    await _page.mainFrame().evaluate('() => { $_storage.clear(); }');
  }
}
