import 'locator.dart';

/// A view into an `iframe`, resolved lazily like a [Locator].
///
/// `page.frameLocator('#feed').getByRole('button')` describes "the button
/// inside the frame owned by `#feed`"; nothing is resolved until the locator
/// is used, so the frame may appear later.
abstract class FrameLocator with LocatorFactory {
  /// The locator for the `iframe` element itself.
  Locator get owner;

  /// A locator for [selectorOrLocator] inside the frame; like
  /// [Locator.locator], it also takes another [Locator].
  @override
  Locator locator(Object selectorOrLocator,
      {Pattern? hasText, Pattern? hasNotText, Locator? has, Locator? hasNot}) {
    if (selectorOrLocator is String) {
      return super.locator(selectorOrLocator,
          hasText: hasText, hasNotText: hasNotText, has: has, hasNot: hasNot);
    }
    if (selectorOrLocator is! Locator) {
      throw ArgumentError.value(selectorOrLocator, 'selectorOrLocator',
          'must be a selector string or a Locator');
    }
    if (selectorOrLocator.frame != owner.frame) {
      throw ArgumentError('Locators must belong to the same frame.');
    }
    return byParts([
      {
        'engine': 'chain',
        'parts': nestedPartsFor([...owner.selector.parts, Selectors.frame()],
            selectorOrLocator.selector.parts)
      }
    ]).filter(
        hasText: hasText, hasNotText: hasNotText, has: has, hasNot: hasNot);
  }

  /// The frame owned by the first matching `iframe`.
  FrameLocator get first;

  /// The frame owned by the last matching `iframe`.
  FrameLocator get last;

  /// The frame owned by the [index]-th matching `iframe`.
  FrameLocator nth(int index);
}

class FrameLocatorImpl extends FrameLocator {
  final LocatorImpl _owner;

  FrameLocatorImpl(this._owner);

  @override
  Locator get owner => _owner;

  @override
  Locator byParts(List<Map<String, dynamic>> parts) {
    return LocatorImpl(
      _owner.frameImpl,
      _owner.selector.append([Selectors.frame(), ...parts]),
    );
  }

  @override
  FrameLocator get first => FrameLocatorImpl(_owner.first as LocatorImpl);

  @override
  FrameLocator get last => FrameLocatorImpl(_owner.last as LocatorImpl);

  @override
  FrameLocator nth(int index) =>
      FrameLocatorImpl(_owner.nth(index) as LocatorImpl);

  @override
  String toString() => "FrameLocator('${_owner.selector.description}')";
}
