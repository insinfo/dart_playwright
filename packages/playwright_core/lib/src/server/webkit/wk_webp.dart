// WebKit on macOS has no WebP encoder, so upstream (wkPage.ts#takeScreenshot)
// captures a PNG and re-encodes it. This file does the same with no
// dependency: a small PNG reader (8-bit RGB/RGBA, what `Page.snapshotRect`
// produces) and a lossless VP8L writer.
//
// The VP8L stream is the simplest valid one (RFC 9649): no transforms, no
// color cache, one prefix code group whose literal codes are all eight bits
// long. It is not compressed beyond the RIFF container, but every decoder
// reads it and the pixels are exact, as upstream's lossless encoding.
import 'dart:io';
import 'dart:typed_data';

/// Re-encodes a PNG as a lossless WebP.
Uint8List pngToLosslessWebp(List<int> png) {
  final image = _decodePng(Uint8List.fromList(png));
  return _encodeVp8l(image.width, image.height, image.rgba);
}

class _Rgba {
  final int width;
  final int height;
  final Uint8List rgba;
  _Rgba(this.width, this.height, this.rgba);
}

_Rgba _decodePng(Uint8List bytes) {
  const signature = [137, 80, 78, 71, 13, 10, 26, 10];
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) throw const FormatException('Not a PNG');
  }
  final data = ByteData.sublistView(bytes);
  var offset = 8;
  int? width, height, colorType;
  final idat = BytesBuilder(copy: false);
  while (offset + 8 <= bytes.length) {
    final length = data.getUint32(offset);
    final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
    final body = Uint8List.sublistView(bytes, offset + 8, offset + 8 + length);
    if (type == 'IHDR') {
      width = data.getUint32(offset + 8);
      height = data.getUint32(offset + 12);
      final bitDepth = body[8];
      colorType = body[9];
      final interlace = body[12];
      if (bitDepth != 8 ||
          (colorType != 2 && colorType != 6) ||
          interlace != 0) {
        throw const FormatException('Unsupported PNG layout');
      }
    } else if (type == 'IDAT') {
      idat.add(body);
    } else if (type == 'IEND') {
      break;
    }
    offset += 12 + length;
  }
  if (width == null || height == null || colorType == null) {
    throw const FormatException('PNG without IHDR');
  }
  final channels = colorType == 6 ? 4 : 3;
  final raw = Uint8List.fromList(ZLibCodec().decode(idat.takeBytes()));
  final stride = width * channels;
  final pixels = Uint8List(stride * height);
  var src = 0;
  for (var y = 0; y < height; y++) {
    final filter = raw[src++];
    final row = y * stride;
    for (var x = 0; x < stride; x++) {
      final a = x >= channels ? pixels[row + x - channels] : 0;
      final b = y > 0 ? pixels[row - stride + x] : 0;
      final c =
          x >= channels && y > 0 ? pixels[row - stride + x - channels] : 0;
      final value = raw[src++];
      final int predicted;
      switch (filter) {
        case 0:
          predicted = 0;
        case 1:
          predicted = a;
        case 2:
          predicted = b;
        case 3:
          predicted = (a + b) >> 1;
        case 4:
          final p = a + b - c;
          final pa = (p - a).abs(), pb = (p - b).abs(), pc = (p - c).abs();
          predicted = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
        default:
          throw const FormatException('Bad PNG filter');
      }
      pixels[row + x] = (value + predicted) & 0xff;
    }
  }
  if (channels == 4) return _Rgba(width, height, pixels);
  final rgba = Uint8List(width * height * 4);
  for (var i = 0, j = 0; i < pixels.length; i += 3, j += 4) {
    rgba[j] = pixels[i];
    rgba[j + 1] = pixels[i + 1];
    rgba[j + 2] = pixels[i + 2];
    rgba[j + 3] = 255;
  }
  return _Rgba(width, height, rgba);
}

/// Packs bits least-significant first, as VP8L reads them.
class _BitWriter {
  final _out = BytesBuilder(copy: false);
  int _acc = 0;
  int _count = 0;

  void write(int value, int bits) {
    for (var i = 0; i < bits; i++) {
      _acc |= ((value >> i) & 1) << _count;
      if (++_count == 8) {
        _out.addByte(_acc);
        _acc = 0;
        _count = 0;
      }
    }
  }

  /// A prefix code: VP8L reads its bits from the root of the tree down, one
  /// at a time, so the canonical code goes out most-significant bit first.
  void writeCode(int code, int length) {
    for (var i = length - 1; i >= 0; i--) {
      write((code >> i) & 1, 1);
    }
  }

  Uint8List finish() {
    if (_count > 0) _out.addByte(_acc);
    return _out.takeBytes();
  }
}

/// A normal prefix code over [alphabetSize] symbols where the first 256 are
/// eight bits long and the rest unused: a complete code whose canonical
/// codes are the symbols themselves.
void _writeLiteralCode(_BitWriter w, int alphabetSize) {
  w.write(0, 1); // is_simple: no
  // The code length code uses two lengths, 0 and 8, one bit each. In the
  // order the spec stores them (17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, ...)
  // length 8 is the twelfth entry.
  const order = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8];
  w.write(order.length - 4, 4);
  for (final symbol in order) {
    w.write(symbol == 0 || symbol == 8 ? 1 : 0, 3);
  }
  w.write(0, 1); // no max_symbol: every length follows
  // Canonical codes: length-0 symbol (0) is code 0, length-8 symbol is 1.
  for (var symbol = 0; symbol < alphabetSize; symbol++) {
    w.writeCode(symbol < 256 ? 1 : 0, 1);
  }
}

Uint8List _encodeVp8l(int width, int height, Uint8List rgba) {
  var hasAlpha = false;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] != 255) {
      hasAlpha = true;
      break;
    }
  }
  final w = _BitWriter();
  w.write(0x2f, 8); // signature
  w.write(width - 1, 14);
  w.write(height - 1, 14);
  w.write(hasAlpha ? 1 : 0, 1);
  w.write(0, 3); // version
  w.write(0, 1); // no transform
  w.write(0, 1); // no color cache
  w.write(0, 1); // no meta prefix codes
  _writeLiteralCode(w, 256 + 24); // green + length prefixes
  _writeLiteralCode(w, 256); // red
  _writeLiteralCode(w, 256); // blue
  _writeLiteralCode(w, 256); // alpha
  // Distance: a simple code with the single symbol 0, never read.
  w.write(1, 1); // is_simple
  w.write(0, 1); // one symbol
  w.write(0, 1); // the symbol takes one bit
  w.write(0, 1); // symbol 0
  for (var i = 0; i < rgba.length; i += 4) {
    w.writeCode(rgba[i + 1], 8); // green
    w.writeCode(rgba[i], 8); // red
    w.writeCode(rgba[i + 2], 8); // blue
    w.writeCode(rgba[i + 3], 8); // alpha
  }
  final vp8l = w.finish();
  final padded = vp8l.length.isOdd ? vp8l.length + 1 : vp8l.length;
  final out = ByteData(20 + padded);
  void fourCC(int at, String tag) {
    for (var i = 0; i < 4; i++) {
      out.setUint8(at + i, tag.codeUnitAt(i));
    }
  }

  fourCC(0, 'RIFF');
  out.setUint32(4, 12 + padded, Endian.little);
  fourCC(8, 'WEBP');
  fourCC(12, 'VP8L');
  out.setUint32(16, vp8l.length, Endian.little);
  final bytes = out.buffer.asUint8List();
  bytes.setRange(20, 20 + vp8l.length, vp8l);
  return bytes;
}
