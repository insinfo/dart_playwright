// Derived from Playwright (https://github.com/microsoft/playwright),
// Copyright (c) Microsoft Corporation, licensed under the Apache License,
// Version 2.0. Ported to Dart and modified; the modifications are summarized
// in the NOTICE file of this package.
//
// Upstream imports `deviceDescriptorsSource.json` straight into
// packages/isomorphic/codegen/language.ts. Here the table lives in
// `package:playwright` (`devices`) and the codegen package only holds an
// empty map, so this file is the bridge between the two.

import 'package:playwright_isomorphic/playwright_isomorphic.dart'
    show deviceDescriptors;

import '../devices.dart';

/// [descriptor] in the JSON shape upstream's descriptor table has, which is
/// the shape the generators compare context options against.
///
/// A whole scale factor is written as an integer, as the JSON table has it,
/// so the Java and C# generators print `3` and not `3.0`.
Map<String, Object?> deviceDescriptorToJson(DeviceDescriptor descriptor) {
  final scale = descriptor.deviceScaleFactor;
  return {
    'userAgent': descriptor.userAgent,
    if (descriptor.screen case final screen?)
      'screen': {'width': screen.width, 'height': screen.height},
    'viewport': {
      'width': descriptor.viewport.width,
      'height': descriptor.viewport.height,
    },
    'deviceScaleFactor': scale == scale.roundToDouble() ? scale.toInt() : scale,
    'isMobile': descriptor.isMobile,
    'hasTouch': descriptor.hasTouch,
    'defaultBrowserType': descriptor.defaultBrowserType,
  };
}

/// Fills the code generators' `deviceDescriptors` from [devices], so that a
/// recording made with `--device` comes out as `devices['iPhone 13']` instead
/// of the device's options spelled out one by one.
///
/// Idempotent, and an entry an embedder already installed is kept.
void installDeviceDescriptors() {
  for (final entry in devices.entries) {
    deviceDescriptors.putIfAbsent(
        entry.key, () => deviceDescriptorToJson(entry.value));
  }
}
