// Copied from package:collection 1.19.1 (BSD-3-Clause), https://pub.dev/packages/collection.
// See LICENSE in this directory. Only package imports were rewritten.

// The part of package:collection that the copied yaml and source_span use:
// QueueList, the equalities, UnmodifiableMapMixin and groupBy.

export 'dart:collection' show UnmodifiableListView, UnmodifiableMapView;

export 'equality.dart';
export 'queue_list.dart';

/// Mixin class that implements a throwing version of all map operations that
/// change the Map.
abstract mixin class UnmodifiableMapMixin<K, V> implements Map<K, V> {
  static Never _throw() {
    throw UnsupportedError('Cannot modify an unmodifiable Map');
  }

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  @override
  void operator []=(K key, V value) => _throw();

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  @override
  V putIfAbsent(K key, V Function() ifAbsent) => _throw();

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  @override
  void addAll(Map<K, V> other) => _throw();

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  @override
  V remove(Object? key) => _throw();

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  @override
  void clear() => _throw();

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  set first(_) => _throw();

  /// Throws an [UnsupportedError];
  /// operations that change the map are disallowed.
  set last(_) => _throw();
}

/// Groups the elements in [values] by the value returned by [key].
Map<T, List<S>> groupBy<S, T>(Iterable<S> values, T Function(S) key) {
  var map = <T, List<S>>{};
  for (var element in values) {
    (map[key(element)] ??= []).add(element);
  }
  return map;
}
