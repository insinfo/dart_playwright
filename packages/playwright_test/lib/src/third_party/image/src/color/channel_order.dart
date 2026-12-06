// Copied from package:image 4.13.1 (MIT), https://pub.dev/packages/image.
// See LICENSE in this directory. Only imports were rewritten (package:archive
// is replaced by util/_archive_shim.dart).

/// Ordering of the channels in a pixel, used with Image.fromBytes and
/// Image.getBytes to support alternative channel ordering.
enum ChannelOrder {
  rgba,
  bgra,
  abgr,
  argb,
  rgb,
  bgr,
  grayAlpha,
  red,
}

/// The number of channels for each ChannelOrder.
const channelOrderLength = <ChannelOrder, int>{
  ChannelOrder.rgba: 4,
  ChannelOrder.bgra: 4,
  ChannelOrder.abgr: 4,
  ChannelOrder.argb: 4,
  ChannelOrder.rgb: 3,
  ChannelOrder.bgr: 3,
  ChannelOrder.grayAlpha: 2,
  ChannelOrder.red: 1
};
