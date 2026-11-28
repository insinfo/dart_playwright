import 'package:playwright_core/src/server/core_js_handle.dart';

/// Represents an in-page JavaScript object.
abstract class JSHandle {
  /// Evaluates the expression using this handle as an argument.
  Future<dynamic> evaluate(String expression);

  /// Gets the properties of this object.
  Future<Map<String, dynamic>> getProperties();

  /// Releases the remote object in the browser.
  Future<void> dispose();
}

class JSHandleImpl implements JSHandle {
  final CoreJSHandle _coreHandle;

  /// What [toString] prints after `JSHandle@`, computed in the background
  /// the way upstream does; until it arrives the handle reads as `object`.
  String? _preview;

  JSHandleImpl(this._coreHandle) {
    _coreHandle.evaluate(_kPreviewJs).then((value) {
      if (value is String) _preview = value;
    }, onError: (Object _) {});
  }

  @override
  String toString() => 'JSHandle@${_preview ?? 'object'}';

  /// Ports upstream's handle preview: `injectedScript.previewNode` for DOM
  /// nodes, the value for primitives and the type for other objects.
  static const String _kPreviewJs = r'''(o) => {
    const oneLine = s => s.replace(/\n/g, '↵').replace(/\t/g, '⇆');
    const trim = (s, cap) => s.length > cap ? s.substring(0, cap - 1) + '…' : s;
    if (typeof Node !== 'undefined' && o instanceof Node) {
      if (o.nodeType === Node.TEXT_NODE)
        return oneLine('#text=' + (o.nodeValue || ''));
      if (o.nodeType !== Node.ELEMENT_NODE)
        return oneLine('<' + o.nodeName.toLowerCase() + ' />');
      const booleanAttributes = new Set(['checked', 'selected', 'disabled', 'readonly', 'multiple']);
      const autoClosing = new Set(['AREA', 'BASE', 'BR', 'COL', 'COMMAND', 'EMBED', 'HR', 'IMG', 'INPUT', 'KEYGEN', 'LINK', 'MENUITEM', 'META', 'PARAM', 'SOURCE', 'TRACK', 'WBR']);
      const attrs = [];
      for (let i = 0; i < o.attributes.length; i++) {
        const { name, value } = o.attributes[i];
        if (name === 'style')
          continue;
        if (!value && booleanAttributes.has(name))
          attrs.push(' ' + name);
        else
          attrs.push(' ' + name + '="' + value + '"');
      }
      attrs.sort((a, b) => a.length - b.length);
      const attrText = trim(attrs.join(''), 500);
      const tag = o.nodeName.toLowerCase();
      if (autoClosing.has(o.nodeName))
        return oneLine('<' + tag + attrText + '/>');
      const children = o.childNodes;
      let onlyText = false;
      if (children.length <= 5) {
        onlyText = true;
        for (let i = 0; i < children.length; i++)
          onlyText = onlyText && children[i].nodeType === Node.TEXT_NODE;
      }
      const text = onlyText ? (o.textContent || '') : (children.length ? '…' : '');
      return oneLine('<' + tag + attrText + '>' + trim(text, 50) + '</' + tag + '>');
    }
    if (o === null) return 'null';
    if (typeof o === 'object' || typeof o === 'function')
      return Array.isArray(o) ? 'array' : typeof o;
    return String(o);
  }''';

  @override
  Future<dynamic> evaluate(String expression) =>
      _coreHandle.evaluate(expression);

  @override
  Future<Map<String, dynamic>> getProperties() => _coreHandle.getProperties();

  @override
  Future<void> dispose() => _coreHandle.dispose();
}
