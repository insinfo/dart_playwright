/// Describes a browser that can be downloaded from the Playwright CDN.
class BrowserDescriptor {
  final String name;
  final String revision;
  final bool installByDefault;
  final String? browserVersion;
  final String? title;
  final Map<String, String>? revisionOverrides;

  BrowserDescriptor({
    required this.name,
    required this.revision,
    required this.installByDefault,
    this.browserVersion,
    this.title,
    this.revisionOverrides,
  });

  factory BrowserDescriptor.fromJson(Map<String, dynamic> json) {
    return BrowserDescriptor(
      name: json['name'] as String,
      revision: json['revision'] as String,
      installByDefault: json['installByDefault'] as bool? ?? false,
      browserVersion: json['browserVersion'] as String?,
      title: json['title'] as String?,
      revisionOverrides: (json['revisionOverrides'] as Map<String, dynamic>?)
          ?.map((k, v) => MapEntry(k, v as String)),
    );
  }

  /// The revision to install on [hostPlatform], in upstream's notation
  /// (`HostPlatform.detectDetailed`: `mac14-arm64`, `ubuntu24.04-x64`...),
  /// which is what the keys of `revisionOverrides` use.
  String effectiveRevision(String hostPlatform) {
    return revisionOverrides?[hostPlatform] ?? revision;
  }
}
