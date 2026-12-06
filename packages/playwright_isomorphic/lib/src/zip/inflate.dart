import 'dart:typed_data';

/// Raw DEFLATE decoder (RFC 1951) in pure Dart, for the platforms without
/// `dart:io` zlib (the trace viewer compiled to the web). Same algorithm as
/// zlib's `contrib/puff`: canonical Huffman tables decoded a bit at a time,
/// which is plenty for the sizes a trace holds.
Uint8List inflateRaw(Uint8List input, {int sizeHint = 0}) =>
    _Inflater(input, sizeHint).run();

class FormatError implements Exception {
  final String message;
  FormatError(this.message);
  @override
  String toString() => 'Invalid deflate data: $message';
}

class _Huffman {
  /// Number of symbols of each code length (0..15).
  final Int32List counts = Int32List(16);

  /// Symbols ordered by code.
  final Int32List symbols;

  _Huffman(List<int> lengths, int n) : symbols = Int32List(n) {
    for (var symbol = 0; symbol < n; symbol++) {
      counts[lengths[symbol]]++;
    }
    final offsets = Int32List(16);
    for (var len = 1; len < 15; len++) {
      offsets[len + 1] = offsets[len] + counts[len];
    }
    for (var symbol = 0; symbol < n; symbol++) {
      if (lengths[symbol] != 0) symbols[offsets[lengths[symbol]]++] = symbol;
    }
  }
}

const _lengthBase = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, //
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
];
const _lengthExtra = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, //
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
];
const _distBase = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, //
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
  8193, 12289, 16385, 24577,
];
const _distExtra = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, //
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
];
const _codeLengthOrder = [
  16,
  17,
  18,
  0,
  8,
  7,
  9,
  6,
  10,
  5,
  11,
  4,
  12,
  3,
  13,
  2,
  14,
  1,
  15,
];

final _Huffman _fixedLengths = () {
  final lengths = List<int>.filled(288, 0);
  for (var i = 0; i < 144; i++) {
    lengths[i] = 8;
  }
  for (var i = 144; i < 256; i++) {
    lengths[i] = 9;
  }
  for (var i = 256; i < 280; i++) {
    lengths[i] = 7;
  }
  for (var i = 280; i < 288; i++) {
    lengths[i] = 8;
  }
  return _Huffman(lengths, 288);
}();

final _Huffman _fixedDistances = _Huffman(List<int>.filled(30, 5), 30);

class _Inflater {
  final Uint8List _in;
  int _pos = 0;
  int _bitBuf = 0;
  int _bitCount = 0;

  Uint8List _out;
  int _outLen = 0;

  _Inflater(this._in, int sizeHint)
      : _out = Uint8List(sizeHint > 0 ? sizeHint : 1024);

  Uint8List run() {
    var last = false;
    while (!last) {
      last = _bits(1) == 1;
      final type = _bits(2);
      switch (type) {
        case 0:
          _stored();
        case 1:
          _codes(_fixedLengths, _fixedDistances);
        case 2:
          _dynamic();
        default:
          throw FormatError('invalid block type');
      }
    }
    return Uint8List.sublistView(_out, 0, _outLen);
  }

  int _bits(int need) {
    var value = _bitBuf;
    while (_bitCount < need) {
      if (_pos >= _in.length) throw FormatError('unexpected end of data');
      value |= _in[_pos++] << _bitCount;
      _bitCount += 8;
    }
    _bitBuf = value >> need;
    _bitCount -= need;
    return value & ((1 << need) - 1);
  }

  void _ensure(int extra) {
    final needed = _outLen + extra;
    if (needed <= _out.length) return;
    var size = _out.length * 2;
    while (size < needed) {
      size *= 2;
    }
    _out = Uint8List(size)..setRange(0, _outLen, _out);
  }

  void _stored() {
    _bitBuf = 0;
    _bitCount = 0;
    if (_pos + 4 > _in.length) throw FormatError('unexpected end of data');
    final len = _in[_pos] | (_in[_pos + 1] << 8);
    final nlen = _in[_pos + 2] | (_in[_pos + 3] << 8);
    _pos += 4;
    if (len != (~nlen & 0xFFFF)) throw FormatError('stored length mismatch');
    if (_pos + len > _in.length) throw FormatError('unexpected end of data');
    _ensure(len);
    _out.setRange(_outLen, _outLen + len, _in, _pos);
    _outLen += len;
    _pos += len;
  }

  int _decode(_Huffman h) {
    var code = 0;
    var first = 0;
    var index = 0;
    for (var len = 1; len < 16; len++) {
      code |= _bits(1);
      final count = h.counts[len];
      if (code - count < first) return h.symbols[index + (code - first)];
      index += count;
      first += count;
      first <<= 1;
      code <<= 1;
    }
    throw FormatError('ran out of codes');
  }

  void _codes(_Huffman lengths, _Huffman distances) {
    while (true) {
      final symbol = _decode(lengths);
      if (symbol < 256) {
        _ensure(1);
        _out[_outLen++] = symbol;
      } else if (symbol == 256) {
        return;
      } else {
        final s = symbol - 257;
        if (s >= 29) throw FormatError('invalid length symbol');
        final len = _lengthBase[s] + _bits(_lengthExtra[s]);
        final d = _decode(distances);
        if (d >= 30) throw FormatError('invalid distance symbol');
        final dist = _distBase[d] + _bits(_distExtra[d]);
        if (dist > _outLen) throw FormatError('distance too far back');
        _ensure(len);
        var from = _outLen - dist;
        for (var i = 0; i < len; i++) {
          _out[_outLen++] = _out[from++];
        }
      }
    }
  }

  void _dynamic() {
    final nlen = _bits(5) + 257;
    final ndist = _bits(5) + 1;
    final ncode = _bits(4) + 4;
    if (nlen > 286 || ndist > 30) throw FormatError('bad counts');
    final lengths = List<int>.filled(320, 0);
    for (var i = 0; i < ncode; i++) {
      lengths[_codeLengthOrder[i]] = _bits(3);
    }
    final codeLengths = _Huffman(lengths, 19);
    var index = 0;
    while (index < nlen + ndist) {
      final symbol = _decode(codeLengths);
      if (symbol < 16) {
        lengths[index++] = symbol;
      } else {
        var len = 0;
        int repeat;
        if (symbol == 16) {
          if (index == 0) throw FormatError('repeat with no first length');
          len = lengths[index - 1];
          repeat = 3 + _bits(2);
        } else if (symbol == 17) {
          repeat = 3 + _bits(3);
        } else {
          repeat = 11 + _bits(7);
        }
        if (index + repeat > nlen + ndist) {
          throw FormatError('too many lengths');
        }
        while (repeat-- > 0) {
          lengths[index++] = len;
        }
      }
    }
    if (lengths[256] == 0) throw FormatError('no end-of-block code');
    final lengthCode = _Huffman(lengths.sublist(0, nlen), nlen);
    final distCode = _Huffman(lengths.sublist(nlen, nlen + ndist), ndist);
    _codes(lengthCode, distCode);
  }
}
