// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream source: packages/trace-viewer/src/ui/networkResourceDetails.tsx

/// The panel a selected request opens beside the network grid: headers,
/// payload and response, and the "Copy request" menu.
///
/// Differences from upstream: bodies are shown in a plain `<pre>` rather than
/// CodeMirror, which this port does not ship; a WebSocket's messages are
/// listed without the per-message detail pane; and a font response is not
/// previewed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:playwright_trace_viewer/playwright_trace_viewer.dart';
import 'package:web/web.dart' as web;

import '../third_party/devtools.dart';
import 'components.dart';
import 'dom.dart';
import 'format.dart';
import 'network_details_model.dart';
import 'request_codegen.dart';

typedef _Body = ({String text, String? mimeType});

/// Where the viewer serves a blob of the trace.
String _fileUrl(String file) => 'file/${Uri.encodeComponent(file)}';

Future<web.Response> _fetch(String url) => web.window.fetch(url.toJS).toDart;

Future<String> _fetchText(String url) async =>
    (await (await _fetch(url)).text().toDart).toDart;

/// `useSetting`, for the booleans this panel remembers between requests.
bool _readSetting(String name, bool fallback) {
  try {
    final raw = web.window.localStorage.getItem(name);
    if (raw == null) return fallback;
    return raw == 'true';
  } on Object {
    return fallback;
  }
}

void _writeSetting(String name, bool value) {
  try {
    web.window.localStorage.setItem(name, '$value');
  } on Object {
    // A viewer with storage turned off still works; it just forgets.
  }
}

/// `NetworkResourceDetails` and `WebSocketResourceDetails`.
class NetworkResourceDetails {
  final web.HTMLElement element;
  final ResourceEntry resource;
  final String sdkLanguage;
  final double startTimeOffset;

  /// The request body, read once and shared by the payload tab and the copy
  /// buttons: upstream's `requestBody` memo.
  late final Future<_Body?> _requestBody = _loadRequestBody();

  NetworkResourceDetails({
    required this.resource,
    required this.sdkLanguage,
    required this.startTimeOffset,
    required void Function() onClose,
  }) : element = div(className: 'vbox') {
    final isWebSocket = resource.resourceType == 'websocket';
    final pane = TabbedPane(
      selectedTab: isWebSocket ? 'messages' : 'headers',
      tabs: [
        PaneTab(id: 'headers', title: 'Headers', body: _tabBody(_headersTab())),
        if (isWebSocket)
          PaneTab(
              id: 'messages', title: 'Messages', body: _tabBody(_messagesTab()))
        else ...[
          PaneTab(
              id: 'payload', title: 'Payload', body: _tabBody(_payloadTab())),
          PaneTab(
              id: 'response',
              title: 'Response',
              body: _tabBody(_responseTab())),
        ],
      ],
    );
    pane.leftToolbar
        .append(toolbarButton(icon: 'close', title: 'Close', onClick: onClose));
    if (!isWebSocket) pane.rightToolbar.append(_copyDropdown());
    element.append(pane.element);
  }

  /// The pane gives each body its own `tab-content tab-<id>` class, so the
  /// panel's classes live one level in, where upstream's `render()` puts
  /// them.
  static web.HTMLElement _tabBody(web.HTMLElement content) =>
      div(className: 'vbox', children: [content]);

  Future<_Body?> _loadRequestBody() async {
    final postData = resource.request.postData;
    if (postData == null) return null;
    String? contentType;
    for (final header in resource.request.headers) {
      if (header.name.toLowerCase() == 'content-type') {
        contentType = header.value;
        break;
      }
    }
    final file = postData.file;
    if (file != null) {
      return (text: await _fetchText(_fileUrl(file)), mimeType: contentType);
    }
    return (text: postData.text, mimeType: contentType);
  }

  /// `CopyDropdown`: a toggle that opens on hover, over three text buttons.
  web.HTMLElement _copyDropdown() {
    final toggle = el('button',
        className: 'copy-request-dropdown-toggle toolbar-button',
        attrs: {
          'title': '',
          'aria-label': ''
        },
        children: [
          codicon('copy', style: {'margin-right': '5px'}),
          textNode('Copy request'),
          codicon('chevron-down', style: {'margin-left': '5px'}),
        ]);
    Future<CurlRequest> request() async => curlRequestFromHar(resource.request,
        postData: (await _requestBody)?.text);
    final platform = curlPlatformFor(web.window.navigator.platform);
    return div(className: 'copy-request-dropdown', children: [
      toggle,
      div(className: 'copy-request-dropdown-menu', children: [
        copyToClipboardTextButton(
          description: 'Copy as cURL',
          copiedDescription: 'Copied',
          value: () async =>
              generateCurlCommand(await request(), platform: platform),
        ),
        copyToClipboardTextButton(
          description: 'Copy as Fetch',
          copiedDescription: 'Copied',
          value: () async => generateFetchCall(await request()),
        ),
        copyToClipboardTextButton(
          description: 'Copy as Playwright',
          copiedDescription: 'Copied',
          value: () async => getApiRequestCodegen(sdkLanguage)
              .generatePlaywrightRequestCall(
                  resource.request, (await _requestBody)?.text),
        ),
      ]),
    ]);
  }

  /// `ExpandableSection`, open by default and remembered per title.
  web.HTMLElement _section(
    String title, {
    bool showCount = false,
    List<(String, web.Node?)>? data,
    List<web.Node> children = const [],
    List<web.Node?> titleChildren = const [],
    String? className,
  }) {
    final setting =
        'trace-viewer-network-details-${title.replaceAll(' ', '-')}';
    final expandable = Expandable(
      expanded: _readSetting(setting, true),
      className: className,
      title: span(className: 'network-request-details-header', children: [
        textNode(title),
        if (showCount)
          span(
              className: 'network-request-details-header-count',
              text: ' × ${data?.length ?? 0}'),
      ]),
      titleChildren: titleChildren,
    );
    expandable.onToggled = (expanded) => _writeSetting(setting, expanded);
    if (data != null) {
      final body = el('tbody', children: [
        for (final (name, value) in data)
          if (value != null)
            el('tr', children: [
              el('td', text: name),
              el('td', children: [value]),
            ]),
      ]);
      expandable.content.append(
          el('table', className: 'network-request-details-table', children: [
        body,
      ]));
    }
    for (final child in children) {
      expandable.content.append(child);
    }
    return expandable.element;
  }

  web.HTMLElement _headersTab() {
    final response = resource.response;
    final status = response.status;
    final general = <(String, web.Node?)>[
      ('URL', textNode(resource.request.url)),
      ('Method', textNode(resource.request.method)),
      (
        'Status Code',
        status == -1
            ? textNode('canceled')
            : status > 0
                ? span(
                    className: statusClass(status),
                    text: ' $status ${response.statusText}')
                : null
      ),
      ('Start', textNode(msToString(startTimeOffset))),
      ('Duration', textNode(msToString(resource.resource.time))),
    ];
    return div(className: 'vbox network-request-details-tab', children: [
      _section('General', data: general),
      _section('Request Headers', showCount: true, data: [
        for (final h in resource.request.headers) (h.name, textNode(h.value)),
      ]),
      _section('Response Headers', showCount: true, data: [
        for (final h in response.headers) (h.name, textNode(h.value)),
      ]),
    ]);
  }

  /// `FormatToggleButton`.
  web.HTMLButtonElement _formatToggle(
      {required bool toggled,
      required bool error,
      required void Function() onToggle}) {
    final button = toolbarButton(
        icon: 'json',
        title: 'Pretty print',
        toggled: toggled,
        onClick: onToggle);
    if (error) {
      button.append(span(className: 'toolbar-button-error-badge', attrs: {
        'title': 'Formatting failed',
        'aria-label': 'Formatting failed',
      }));
    }
    return button;
  }

  /// A read-only code view; upstream's is CodeMirror with line numbers.
  web.HTMLElement _code(String text) =>
      div(className: 'cm-wrapper', children: [el('pre', text: text)]);

  web.HTMLElement _payloadTab() {
    final tab = div(className: 'vbox network-request-details-tab');
    const setting = 'trace-viewer-network-details-show-formatted-payload';

    void render(_Body? body) {
      removeChildren(tab);
      final query = resource.request.queryString;
      final hasBody = body != null || resource.request.postData != null;
      if (query.isEmpty && !hasBody) {
        tab.append(el('em',
            className: 'network-request-no-payload',
            text: 'No payload for this request.'));
      }
      if (query.isNotEmpty) {
        tab.append(_section('Query String Parameters',
            showCount: true,
            data: [for (final q in query) (q.name, textNode(q.value))]));
      }
      if (body != null) {
        final showFormatted = _readSetting(setting, true);
        final formatted =
            formattedBody(body.text, body.mimeType, showFormatted);
        tab.append(_section('Request Body',
            className: 'network-request-request-body',
            titleChildren: [
              div(style: {'margin': 'auto'}),
              _formatToggle(
                  toggled: showFormatted,
                  error: formatted.error,
                  onToggle: () {
                    _writeSetting(setting, !showFormatted);
                    render(body);
                  }),
            ],
            children: [
              _code(formatted.text)
            ]));
      }
    }

    render(null);
    unawaited(_requestBody.then(render, onError: (Object _) {}));
    return tab;
  }

  web.HTMLElement _responseTab() {
    final tab = div(className: 'vbox network-request-details-tab');
    final content = resource.response.content;
    final file = content.file;
    if (file == null) {
      tab.append(div(text: 'Response body is not available for this request.'));
      return tab;
    }
    final mimeType = content.mimeType;
    if (mimeType.contains('image')) {
      // Upstream reads the blob into a data URL; the viewer serves the same
      // bytes at this address, so the image can point at it directly.
      tab.append(div(children: [
        el('img', attrs: {'draggable': 'false', 'src': _fileUrl(file)}),
      ]));
      return tab;
    }
    if (mimeType.contains('font')) return tab;

    const setting = 'trace-viewer-network-details-show-formatted-response';
    void render(String text) {
      removeChildren(tab);
      final showFormatted = _readSetting(setting, true);
      final formatted = formattedBody(text, mimeType, showFormatted);
      tab.append(div(className: 'vbox network-response-body', children: [
        _code(formatted.text),
        div(
            className:
                'toolbar no-shadow no-min-height network-response-toolbar',
            children: [
              div(style: {'margin': 'auto'}),
              _formatToggle(
                  toggled: showFormatted,
                  error: formatted.error,
                  onToggle: () {
                    _writeSetting(setting, !showFormatted);
                    render(text);
                  }),
            ]),
      ]));
    }

    unawaited(_fetchText(_fileUrl(file)).then(render, onError: (Object _) {}));
    return tab;
  }

  /// `WebSocketMessagesTab`, without the detail pane of a selected message.
  web.HTMLElement _messagesTab() {
    final tab = div(className: 'vbox');
    tab.append(placeholderPanel('Loading...'));

    Future<List<HarWebSocketMessage>> load() async {
      final recorded = resource.resource.webSocketMessages;
      if (recorded != null) return recorded;
      final file = resource.response.content.file;
      if (file == null) return const [];
      try {
        final response = await _fetch(_fileUrl(file));
        if (!response.ok) return const [];
        final text = (await response.text().toDart).toDart;
        return [
          for (final line in text.split('\n'))
            if (line.isNotEmpty)
              HarWebSocketMessage.fromJson(
                  jsonDecode(line) as Map<String, dynamic>),
        ];
      } on Object {
        return const [];
      }
    }

    unawaited(load().then((messages) {
      removeChildren(tab);
      if (messages.isEmpty) {
        tab.append(placeholderPanel('No messages captured'));
        return;
      }
      double? baseTime;
      for (final message in messages) {
        if (message.time > 0) {
          baseTime = message.time;
          break;
        }
      }
      final list = ListView<HarWebSocketMessage>(
        name: 'network-websocket-messages',
        ariaLabel: 'WebSocket messages',
        render: (message, _) => [_messageRow(message, baseTime)],
      );
      list.update(messages);
      tab.append(list.element);
    }));
    return tab;
  }

  web.HTMLElement _messageRow(HarWebSocketMessage message, double? baseTime) {
    final send = message.type == 'send';
    final length = _messageByteLength(message);
    final preview = _messagePreview(message);
    return div(className: 'network-websocket-message-row', children: [
      span(
          className: 'network-websocket-message-direction-${message.type} '
              'codicon ${send ? 'codicon-arrow-up' : 'codicon-arrow-down'}',
          attrs: {'title': send ? 'Sent' : 'Received'}),
      span(
          className: 'network-websocket-message-preview',
          text: preview,
          attrs: {'title': preview}),
      span(
          className: 'network-websocket-message-opcode',
          text: _opcodeName(message.opcode),
          attrs: {'title': 'Opcode ${message.opcode}'}),
      span(
          className: 'network-websocket-message-length',
          text: bytesToString(length),
          attrs: {'title': '$length bytes'}),
      span(
          className: 'network-websocket-message-time',
          text: message.time > 0 && baseTime != null
              ? msToString(message.time - baseTime)
              : '-'),
    ]);
  }
}

String _opcodeName(int opcode) => switch (opcode) {
      0 => 'Continuation',
      1 => 'Text',
      2 => 'Binary',
      8 => 'Close',
      9 => 'Ping',
      10 => 'Pong',
      _ => 'Opcode $opcode',
    };

int _base64ByteLength(String data) {
  if (data.isEmpty) return 0;
  final padding = data.length >= 2 && data[data.length - 2] == '='
      ? 2
      : (data[data.length - 1] == '=' ? 1 : 0);
  final length = (data.length * 3 / 4).floor() - padding;
  return length < 0 ? 0 : length;
}

int _messageByteLength(HarWebSocketMessage message) => message.opcode == 1
    ? utf8.encode(message.data).length
    : _base64ByteLength(message.data);

String _messagePreview(HarWebSocketMessage message) {
  if (message.opcode == 1) {
    final trimmed = message.data.replaceAll(RegExp(r'\s+'), ' ');
    return trimmed.length > 200 ? '${trimmed.substring(0, 200)}…' : trimmed;
  }
  if (message.opcode == 8) return '(close)';
  if (message.opcode == 9) return '(ping)';
  if (message.opcode == 10) return '(pong)';
  return '(binary, ${bytesToString(_base64ByteLength(message.data))})';
}
