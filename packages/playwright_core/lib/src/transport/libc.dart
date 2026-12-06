// The handful of libc calls the POSIX pipe transport needs (macOS and
// Linux), bound directly with dart:ffi instead of through package:stdlibc.
// Only loaded on POSIX: posix_process.dart and posix_pipe_transport.dart are
// the only importers, and they only run there.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

final DynamicLibrary _process = DynamicLibrary.process();

// `open` is variadic (`int open(const char *, int, ...)`); called with the
// two fixed arguments only, as here (no O_CREAT, so no mode), it is an
// ordinary call on every ABI, Apple arm64 included.
final int Function(Pointer<Uint8>, int) _open = _process.lookupFunction<
    Int32 Function(Pointer<Uint8>, Int32),
    int Function(Pointer<Uint8>, int)>('open');
final int Function(int) _close =
    _process.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final int Function(int, Pointer<Uint8>, int) _read = _process.lookupFunction<
    IntPtr Function(Int32, Pointer<Uint8>, Size),
    int Function(int, Pointer<Uint8>, int)>('read');
final int Function(int, Pointer<Uint8>, int) _write = _process.lookupFunction<
    IntPtr Function(Int32, Pointer<Uint8>, Size),
    int Function(int, Pointer<Uint8>, int)>('write');
// mode_t is 16 bits on macOS and 32 on Linux; a 32-bit argument carries
// either.
final int Function(Pointer<Uint8>, int) _mkfifo = _process.lookupFunction<
    Int32 Function(Pointer<Uint8>, Uint32),
    int Function(Pointer<Uint8>, int)>('mkfifo');
final Pointer<Void> Function(int) _malloc = _process.lookupFunction<
    Pointer<Void> Function(Size), Pointer<Void> Function(int)>('malloc');
final void Function(Pointer<Void>) _free = _process.lookupFunction<
    Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');
final Pointer<Int32> Function() _errnoLocation = _process
    .lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
        Platform.isMacOS ? '__error' : '__errno_location');

// fcntl.h. O_RDONLY and O_WRONLY are the same everywhere; O_NONBLOCK is
// 0x0004 on macOS and 04000 (0x800) on Linux, x86_64 and aarch64 alike.
const int O_RDONLY = 0; // ignore: constant_identifier_names
const int O_WRONLY = 1; // ignore: constant_identifier_names
// ignore: non_constant_identifier_names
final int O_NONBLOCK = Platform.isMacOS ? 0x0004 : 0x0800;

/// The calling thread's `errno`.
int get errno => _errnoLocation().value;

Pointer<Uint8> _allocate(int size) {
  final pointer = _malloc(size == 0 ? 1 : size).cast<Uint8>();
  if (pointer == nullptr) throw StateError('malloc($size) failed');
  return pointer;
}

/// [text] as a NUL-terminated UTF-8 string the caller must [_free].
Pointer<Uint8> _cString(String text) {
  final bytes = const SystemEncoding().encode(text);
  final pointer = _allocate(bytes.length + 1);
  pointer.asTypedList(bytes.length + 1)
    ..setAll(0, bytes)
    ..[bytes.length] = 0;
  return pointer;
}

int open(String path, {int flags = O_RDONLY}) {
  final cPath = _cString(path);
  try {
    return _open(cPath, flags);
  } finally {
    _free(cPath.cast());
  }
}

int close(int fd) => _close(fd);

int mkfifo(String path, int mode) {
  final cPath = _cString(path);
  try {
    return _mkfifo(cPath, mode);
  } finally {
    _free(cPath.cast());
  }
}

/// Up to [count] bytes from [fd]; empty at end of file or on error.
Uint8List read(int fd, int count) {
  final buffer = _allocate(count);
  try {
    final got = _read(fd, buffer, count);
    return got <= 0
        ? Uint8List(0)
        : Uint8List.fromList(buffer.asTypedList(got));
  } finally {
    _free(buffer.cast());
  }
}

/// Writes [bytes] to [fd]; returns how many went out, or -1.
int write(int fd, List<int> bytes) {
  final buffer = _allocate(bytes.length);
  try {
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    return _write(fd, buffer, bytes.length);
  } finally {
    _free(buffer.cast());
  }
}
