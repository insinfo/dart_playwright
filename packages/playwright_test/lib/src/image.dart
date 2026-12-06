/// The part of package:image (4.13.1, MIT) this package uses, copied under
/// `lib/src/third_party/image/` so it depends on neither package:image nor
/// package:archive: PNG, JPEG and WebP decoding for the image comparator,
/// PNG encoding for its diff images. Same API as `package:image/image.dart`
/// for these names; the four functions are the ones of its `formats.dart`.
library;

import 'dart:typed_data';

import 'third_party/image/src/formats/jpeg_decoder.dart';
import 'third_party/image/src/formats/png_decoder.dart';
import 'third_party/image/src/formats/png_encoder.dart';
import 'third_party/image/src/formats/webp_decoder.dart';
import 'third_party/image/src/image/image.dart';

export 'third_party/image/src/color/channel_order.dart';
export 'third_party/image/src/color/color_uint8.dart';
export 'third_party/image/src/color/format.dart';
export 'third_party/image/src/draw/fill.dart';
export 'third_party/image/src/image/image.dart';
export 'third_party/image/src/image/pixel.dart';

Image? decodePng(Uint8List bytes, {int? frame}) =>
    PngDecoder().decode(bytes, frame: frame);

Image? decodeJpg(Uint8List bytes, {int? maxPixels, int scale = 1}) =>
    JpegDecoder(maxPixels: maxPixels, scale: scale).decode(bytes);

Image? decodeWebP(Uint8List bytes, {int? frame}) =>
    WebPDecoder().decode(bytes, frame: frame);

Uint8List encodePng(Image image,
        {bool singleFrame = false,
        int level = 6,
        PngFilter filter = PngFilter.paeth}) =>
    PngEncoder(filter: filter, level: level)
        .encode(image, singleFrame: singleFrame);
