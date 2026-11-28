import 'package:playwright_core/src/server/selectors.dart' as core;

import 'test_id.dart' as test_id;

/// Selector engines and the `getByTestId` attribute, reached as
/// `playwright.selectors`. Process-wide, as upstream's are.
abstract class Selectors {
  /// Registers a custom selector engine under [name], usable afterwards as
  /// `name=body` in any selector, chained with `>>` like the built-in ones.
  ///
  /// [script] is a JavaScript expression that evaluates to the engine: an
  /// object with `query(root, selector)` returning the first match (or null)
  /// and/or `queryAll(root, selector)` returning every match.
  ///
  /// ```dart
  /// await playwright.selectors.register('tag', '''({
  ///   query(root, selector) { return root.querySelector(selector); },
  ///   queryAll(root, selector) { return Array.from(root.querySelectorAll(selector)); }
  /// })''');
  /// await page.locator('tag=button').click();
  /// ```
  ///
  /// The engine runs in the page's main world (this port has no utility
  /// world), so [contentScript] is accepted for parity and has no effect,
  /// and a page whose CSP forbids `eval` cannot run it.
  Future<void> register(String name, String script, {bool contentScript});

  /// Changes the attribute `getByTestId` looks at (`data-testid` by
  /// default), for every locator built afterwards.
  void setTestIdAttribute(String attributeName);
}

class SelectorsImpl implements Selectors {
  const SelectorsImpl();

  @override
  Future<void> register(String name, String script,
      {bool contentScript = false}) async {
    core.Selectors.registerEngine(name, script);
  }

  @override
  void setTestIdAttribute(String attributeName) =>
      test_id.setTestIdAttribute(attributeName);
}
