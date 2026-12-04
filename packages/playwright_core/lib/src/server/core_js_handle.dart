/// Represents a JavaScript object in the page, decoupled from specific engines.
abstract class CoreJSHandle {
  /// The engine's id for the object this handle points at.
  ///
  /// Needed by the protocol commands that take a node rather than an
  /// expression, such as setting the files of an `<input type=file>`.
  String get objectId;

  /// What the object reads as: upstream's `JSHandle` preview, from the
  /// engine's remote object (see `remoteObjectPreview`). Null when the
  /// handle was made without one.
  String? get preview;

  /// Evaluate a function with this handle as an argument.
  Future<dynamic> evaluate(String expression);

  /// Get properties of the object.
  Future<Map<String, dynamic>> getProperties();

  /// A handle to the own property [name] of this object, read without
  /// running any page code, so a promise stays a promise (upstream's
  /// `getProperty` reads it this way). Null when the property is missing or
  /// holds no object.
  Future<CoreJSHandle?> getPropertyHandle(String name);

  /// Dispose the handle to release memory in the browser.
  Future<void> dispose();
}
