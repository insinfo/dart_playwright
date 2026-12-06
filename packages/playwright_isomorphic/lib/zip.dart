/// Zip archives for the packages of this repository, so none of them depends
/// on package:archive: reading (stored and deflated entries, zip64) and
/// writing. On the VM the deflate codec is `dart:io`'s zlib; in the browser
/// (the trace viewer) entries are inflated in pure Dart and written stored.
///
/// The names follow package:archive's, which the code used before:
/// `ZipDecoder().decodeBytes(bytes)`, `Archive`, `ArchiveFile`,
/// `ZipEncoder().encodeBytes(archive)`.
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'src/zip/codec_web.dart' if (dart.library.io) 'src/zip/codec_io.dart';
import 'src/zip/crc32.dart';

export 'src/zip/crc32.dart' show crc32;

/// A zip that cannot be read.
class ZipException implements Exception {
  final String message;
  ZipException(this.message);
  @override
  String toString() => 'ZipException: $message';
}

/// One entry of an [Archive].
class ArchiveFile {
  /// The entry's path inside the archive, `/`-separated.
  final String name;

  /// False for a directory entry.
  final bool isFile;

  /// The Unix mode bits (file type and permissions), 0 when the zip carries
  /// none (a zip made on Windows).
  int mode;

  /// The target of a symbolic link entry, whose content is that same text.
  String? symbolicLink;

  /// Uncompressed size in bytes.
  final int size;

  Uint8List? _content;
  final Uint8List Function()? _read;

  ArchiveFile._(this.name, this.isFile, this.mode, this.size, this._read);

  /// A file entry holding [bytes].
  ArchiveFile.bytes(this.name, List<int> bytes)
      : isFile = true,
        mode = 0,
        size = bytes.length,
        _content = bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
        _read = null;

  /// A file entry holding [text] as UTF-8.
  factory ArchiveFile.string(String name, String text) =>
      ArchiveFile.bytes(name, utf8.encode(text));

  /// A directory entry.
  ArchiveFile.directory(String name)
      : name = name.endsWith('/') ? name : '$name/',
        isFile = false,
        mode = 0,
        size = 0,
        _content = Uint8List(0),
        _read = null;

  bool get isDirectory => !isFile;

  bool get isSymbolicLink => symbolicLink?.isNotEmpty ?? false;

  /// The uncompressed bytes, inflated on first use.
  Uint8List get content => _content ??= _read?.call() ?? Uint8List(0);

  /// Same as [content]; package:archive's name for it.
  Uint8List? readBytes() => content;
}

/// The entries of a zip, in the order they were added or stored.
class Archive extends IterableBase<ArchiveFile> {
  final List<ArchiveFile> files = [];

  void add(ArchiveFile file) => files.add(file);

  /// The entry named [name], or null. The last one wins when a name repeats.
  ArchiveFile? findFile(String name) {
    for (var i = files.length - 1; i >= 0; i--) {
      if (files[i].name == name) return files[i];
    }
    return null;
  }

  @override
  Iterator<ArchiveFile> get iterator => files.iterator;
}

/// Reads a zip held in memory.
class ZipDecoder {
  Archive decodeBytes(List<int> data) {
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    final view = ByteData.sublistView(bytes);
    int u16(int at) => view.getUint16(at, Endian.little);
    int u32(int at) => view.getUint32(at, Endian.little);
    int u64(int at) => u32(at) + u32(at + 4) * 0x100000000;

    // End of central directory: 22 bytes plus a comment of up to 64 KiB.
    var eocd = -1;
    final lowest = bytes.length - 22 - 0xFFFF;
    for (var at = bytes.length - 22; at >= 0 && at >= lowest; at--) {
      if (u32(at) == 0x06054b50) {
        eocd = at;
        break;
      }
    }
    if (eocd < 0) {
      throw ZipException('end of central directory not found');
    }
    var count = u16(eocd + 10);
    var directoryOffset = u32(eocd + 16);
    if ((count == 0xFFFF || directoryOffset == 0xFFFFFFFF) &&
        eocd >= 20 &&
        u32(eocd - 20) == 0x07064b50) {
      final zip64 = u64(eocd - 20 + 8);
      if (u32(zip64) != 0x06064b50) {
        throw ZipException('zip64 end of central directory not found');
      }
      count = u64(zip64 + 32);
      directoryOffset = u64(zip64 + 48);
    }

    final archive = Archive();
    var at = directoryOffset;
    for (var i = 0; i < count; i++) {
      if (at + 46 > bytes.length || u32(at) != 0x02014b50) {
        throw ZipException('bad central directory entry');
      }
      final versionMadeBy = u16(at + 4);
      final flags = u16(at + 8);
      final method = u16(at + 10);
      var compressedSize = u32(at + 20);
      var size = u32(at + 24);
      final nameLength = u16(at + 28);
      final extraLength = u16(at + 30);
      final commentLength = u16(at + 32);
      final external = u32(at + 38);
      var localOffset = u32(at + 42);
      final name = utf8.decode(
          Uint8List.sublistView(bytes, at + 46, at + 46 + nameLength),
          allowMalformed: true);

      // Zip64 extended information: the fields set to 0xFFFFFFFF, in order.
      var extra = at + 46 + nameLength;
      final extraEnd = extra + extraLength;
      while (extra + 4 <= extraEnd) {
        final id = u16(extra);
        final length = u16(extra + 2);
        if (id == 0x0001) {
          var field = extra + 4;
          if (size == 0xFFFFFFFF) {
            size = u64(field);
            field += 8;
          }
          if (compressedSize == 0xFFFFFFFF) {
            compressedSize = u64(field);
            field += 8;
          }
          if (localOffset == 0xFFFFFFFF) localOffset = u64(field);
        }
        extra += 4 + length;
      }
      at = extraEnd + commentLength;

      final unixMode = external >> 16;
      final fromUnix = versionMadeBy >> 8 == 3;
      final isDirectory = name.endsWith('/') ||
          name.endsWith('\\') ||
          (versionMadeBy >> 8 == 0 && external & 0x10 != 0) ||
          (fromUnix && unixMode & 0xF000 == 0x4000);

      if (isDirectory) {
        archive.add(ArchiveFile._(name, false, unixMode, 0, null));
        continue;
      }
      if (flags & 1 != 0) {
        throw ZipException('$name is encrypted');
      }
      if (method != 0 && method != 8) {
        throw ZipException('$name uses compression method $method');
      }
      final finalSize = size;
      final finalCompressed = compressedSize;
      final local = localOffset;
      Uint8List read() {
        if (u32(local) != 0x04034b50) {
          throw ZipException('bad local header for $name');
        }
        final start = local + 30 + u16(local + 26) + u16(local + 28);
        final raw =
            Uint8List.sublistView(bytes, start, start + finalCompressed);
        return method == 0
            ? Uint8List.fromList(raw)
            : inflateRawPlatform(raw, sizeHint: finalSize);
      }

      final file = ArchiveFile._(name, true, unixMode, size, read);
      if (fromUnix && unixMode & 0xF000 == 0xA000) {
        file.symbolicLink = utf8.decode(file.content, allowMalformed: true);
      }
      archive.add(file);
    }
    return archive;
  }
}

/// Writes a zip into memory.
class ZipEncoder {
  Uint8List encodeBytes(Archive archive) {
    final out = BytesBuilder(copy: false);
    final writer = ZipWriter(out.add);
    for (final file in archive) {
      if (file.isFile) {
        writer.addFile(file.name, file.content, mode: file.mode);
      } else {
        writer.addDirectory(file.name);
      }
    }
    writer.close();
    return out.takeBytes();
  }
}

/// Writes a zip entry by entry to [_sink], so a large archive never has to
/// sit in memory whole: each entry is written as soon as it is added.
class ZipWriter {
  final void Function(Uint8List bytes) _sink;
  final BytesBuilder _central = BytesBuilder();
  int _offset = 0;
  int _count = 0;
  bool _closed = false;

  ZipWriter(this._sink);

  void _write(Uint8List bytes) {
    _sink(bytes);
    _offset += bytes.length;
  }

  /// Adds a file. Deflated when the platform can and it comes out smaller.
  void addFile(String name, List<int> data, {int mode = 0, DateTime? time}) {
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    final deflated = deflateRawPlatform(bytes);
    final compress = deflated != null && deflated.length < bytes.length;
    _addEntry(name, compress ? deflated : bytes,
        method: compress ? 8 : 0,
        crc: crc32(bytes),
        size: bytes.length,
        mode: mode == 0 ? 0x81A4 /* -rw-r--r-- */ : mode,
        time: time);
  }

  /// Adds a directory entry.
  void addDirectory(String name) {
    _addEntry(name.endsWith('/') ? name : '$name/', Uint8List(0),
        method: 0, crc: 0, size: 0, mode: 0x41ED /* drwxr-xr-x */);
  }

  void _addEntry(String name, Uint8List payload,
      {required int method,
      required int crc,
      required int size,
      required int mode,
      DateTime? time}) {
    if (_closed) throw StateError('ZipWriter is closed');
    if (_offset > 0xFFFFFFFF || size > 0xFFFFFFFF) {
      throw ZipException('zip64 output is not supported');
    }
    final nameBytes = utf8.encode(name);
    final (dosTime, dosDate) = _dosDateTime(time ?? DateTime.now());
    const versionNeeded = 20;
    const flags = 0x0800; // UTF-8 names.

    final local = ByteData(30);
    local
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, versionNeeded, Endian.little)
      ..setUint16(6, flags, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint16(10, dosTime, Endian.little)
      ..setUint16(12, dosDate, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, payload.length, Endian.little)
      ..setUint32(22, size, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    final headerOffset = _offset;
    _write(local.buffer.asUint8List());
    _write(Uint8List.fromList(nameBytes));
    _write(payload);

    final central = ByteData(46);
    central
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, (3 << 8) | versionNeeded, Endian.little) // Made by Unix.
      ..setUint16(6, versionNeeded, Endian.little)
      ..setUint16(8, flags, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint16(12, dosTime, Endian.little)
      ..setUint16(14, dosDate, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, payload.length, Endian.little)
      ..setUint32(24, size, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(
          38, (mode << 16) | (mode & 0x4000 != 0 ? 0x10 : 0), Endian.little)
      ..setUint32(42, headerOffset, Endian.little);
    _central
      ..add(central.buffer.asUint8List())
      ..add(nameBytes);
    _count++;
  }

  /// Writes the central directory. Nothing can be added afterwards.
  void close() {
    if (_closed) return;
    if (_count > 0xFFFF) throw ZipException('zip64 output is not supported');
    final directoryOffset = _offset;
    final directory = _central.takeBytes();
    _write(directory);
    final end = ByteData(22);
    end
      ..setUint32(0, 0x06054b50, Endian.little)
      ..setUint16(8, _count, Endian.little)
      ..setUint16(10, _count, Endian.little)
      ..setUint32(12, directory.length, Endian.little)
      ..setUint32(16, directoryOffset, Endian.little);
    _write(end.buffer.asUint8List());
    _closed = true;
  }
}

(int, int) _dosDateTime(DateTime time) {
  final year = time.year < 1980 ? 1980 : time.year;
  final dosTime = (time.hour << 11) | (time.minute << 5) | (time.second ~/ 2);
  final dosDate = ((year - 1980) << 9) | (time.month << 5) | time.day;
  return (dosTime, dosDate);
}
