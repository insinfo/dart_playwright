import '../core_js_handle.dart';

/// Represents a JavaScript object in the page.
class CrJSHandle implements CoreJSHandle {
  final dynamic context;
  final String objectId;
  @override
  final String? preview;

  CrJSHandle(this.context, this.objectId, {this.preview});

  /// Evaluate a function with this handle as an argument.
  Future<dynamic> evaluate(String expression) async {
    return context.evaluateWithArguments(expression, [
      {'objectId': objectId}
    ]);
  }

  /// Get properties of the object.
  Future<Map<String, dynamic>> getProperties() async {
    final result = await context.session.send('Runtime.getProperties', {
      'objectId': objectId,
      'ownProperties': true,
    });

    final props = <String, dynamic>{};
    for (final prop in result['result'] as List) {
      if (prop['enumerable'] == true) {
        props[prop['name'] as String] = prop['value']?['value'];
      }
    }
    return props;
  }

  @override
  Future<CoreJSHandle?> getPropertyHandle(String name) async {
    final result = await context.session.send('Runtime.getProperties', {
      'objectId': objectId,
      'ownProperties': true,
    });
    for (final prop in result['result'] as List) {
      if (prop['name'] != name) continue;
      final value = prop['value'];
      if (value is! Map || value['objectId'] == null) return null;
      return context.createHandle(value.cast<String, dynamic>())
          as CoreJSHandle;
    }
    return null;
  }

  /// Dispose the handle to release memory in the browser.
  Future<void> dispose() async {
    await context.session.send('Runtime.releaseObject', {
      'objectId': objectId,
    });
  }
}
