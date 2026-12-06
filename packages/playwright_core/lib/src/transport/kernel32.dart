// The kernel32 calls, structs and constants the Windows pipe transport
// needs, bound directly with dart:ffi instead of through package:win32 and
// package:ffi. Only loaded on Windows: win32_process.dart and
// pipe_transport.dart are the only importers, and they only run there; every
// lookup below is lazy, so importing this library elsewhere costs nothing.
//
// Names, types and values are the Windows SDK's (WinBase.h, fileapi.h,
// namedpipeapi.h, processthreadsapi.h); the structs use the natural C
// alignment dart:ffi gives them, which is the LLP64 layout of x64 and arm64.
// ignore_for_file: non_constant_identifier_names, constant_identifier_names, camel_case_types
import 'dart:ffi';

typedef HANDLE = IntPtr;
typedef DWORD = Uint32;
typedef BOOL = Int32;

const int TRUE = 1;
const int INVALID_HANDLE_VALUE = -1;
const int WAIT_TIMEOUT = 0x00000102;

const int PIPE_ACCESS_INBOUND = 0x00000001;
const int PIPE_ACCESS_OUTBOUND = 0x00000002;
const int PIPE_TYPE_BYTE = 0x00000000;
const int PIPE_WAIT = 0x00000000;

const int GENERIC_READ = 0x80000000;
const int GENERIC_WRITE = 0x40000000;
const int OPEN_EXISTING = 3;
const int FILE_ATTRIBUTE_NORMAL = 0x00000080;

const int STARTF_USESHOWWINDOW = 0x00000001;
const int STARTF_USESTDHANDLES = 0x00000100;
const int SW_HIDE = 0;
const int CREATE_UNICODE_ENVIRONMENT = 0x00000400;

const int _HEAP_ZERO_MEMORY = 0x00000008;

final class SECURITY_ATTRIBUTES extends Struct {
  @DWORD()
  external int nLength;
  external Pointer<Void> lpSecurityDescriptor;
  @BOOL()
  external int bInheritHandle;
}

final class STARTUPINFO extends Struct {
  @DWORD()
  external int cb;
  external Pointer<Uint16> lpReserved;
  external Pointer<Uint16> lpDesktop;
  external Pointer<Uint16> lpTitle;
  @DWORD()
  external int dwX;
  @DWORD()
  external int dwY;
  @DWORD()
  external int dwXSize;
  @DWORD()
  external int dwYSize;
  @DWORD()
  external int dwXCountChars;
  @DWORD()
  external int dwYCountChars;
  @DWORD()
  external int dwFillAttribute;
  @DWORD()
  external int dwFlags;
  @Uint16()
  external int wShowWindow;
  @Uint16()
  external int cbReserved2;
  external Pointer<Uint8> lpReserved2;
  @HANDLE()
  external int hStdInput;
  @HANDLE()
  external int hStdOutput;
  @HANDLE()
  external int hStdError;
}

final class PROCESS_INFORMATION extends Struct {
  @HANDLE()
  external int hProcess;
  @HANDLE()
  external int hThread;
  @DWORD()
  external int dwProcessId;
  @DWORD()
  external int dwThreadId;
}

final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

final int Function(int) CloseHandle = _kernel32
    .lookupFunction<BOOL Function(HANDLE), int Function(int)>('CloseHandle');

final int Function() GetLastError =
    _kernel32.lookupFunction<DWORD Function(), int Function()>('GetLastError');

final int Function(int, int) WaitForSingleObject = _kernel32.lookupFunction<
    DWORD Function(HANDLE, DWORD),
    int Function(int, int)>('WaitForSingleObject');

final int Function(int, int) TerminateProcess = _kernel32.lookupFunction<
    BOOL Function(HANDLE, Uint32), int Function(int, int)>('TerminateProcess');

final int Function(Pointer<Uint16>, int, int, int, int, int, int,
        Pointer<SECURITY_ATTRIBUTES>) CreateNamedPipe =
    _kernel32.lookupFunction<
        HANDLE Function(Pointer<Uint16>, DWORD, DWORD, DWORD, DWORD, DWORD,
            DWORD, Pointer<SECURITY_ATTRIBUTES>),
        int Function(Pointer<Uint16>, int, int, int, int, int, int,
            Pointer<SECURITY_ATTRIBUTES>)>('CreateNamedPipeW');

final int Function(
        Pointer<Uint16>, int, int, Pointer<SECURITY_ATTRIBUTES>, int, int, int)
    CreateFile = _kernel32.lookupFunction<
        HANDLE Function(Pointer<Uint16>, DWORD, DWORD,
            Pointer<SECURITY_ATTRIBUTES>, DWORD, DWORD, HANDLE),
        int Function(Pointer<Uint16>, int, int, Pointer<SECURITY_ATTRIBUTES>,
            int, int, int)>('CreateFileW');

final int Function(
        Pointer<Uint16>,
        Pointer<Uint16>,
        Pointer<SECURITY_ATTRIBUTES>,
        Pointer<SECURITY_ATTRIBUTES>,
        int,
        int,
        Pointer<Void>,
        Pointer<Uint16>,
        Pointer<STARTUPINFO>,
        Pointer<PROCESS_INFORMATION>) CreateProcess =
    _kernel32.lookupFunction<
        BOOL Function(
            Pointer<Uint16>,
            Pointer<Uint16>,
            Pointer<SECURITY_ATTRIBUTES>,
            Pointer<SECURITY_ATTRIBUTES>,
            BOOL,
            DWORD,
            Pointer<Void>,
            Pointer<Uint16>,
            Pointer<STARTUPINFO>,
            Pointer<PROCESS_INFORMATION>),
        int Function(
            Pointer<Uint16>,
            Pointer<Uint16>,
            Pointer<SECURITY_ATTRIBUTES>,
            Pointer<SECURITY_ATTRIBUTES>,
            int,
            int,
            Pointer<Void>,
            Pointer<Uint16>,
            Pointer<STARTUPINFO>,
            Pointer<PROCESS_INFORMATION>)>('CreateProcessW');

final int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)
    WriteFile = _kernel32.lookupFunction<
        BOOL Function(
            HANDLE, Pointer<Uint8>, DWORD, Pointer<Uint32>, Pointer<Void>),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>,
            Pointer<Void>)>('WriteFile');

final int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)
    ReadFile = _kernel32.lookupFunction<
        BOOL Function(
            HANDLE, Pointer<Uint8>, DWORD, Pointer<Uint32>, Pointer<Void>),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>,
            Pointer<Void>)>('ReadFile');

final int Function() _getProcessHeap = _kernel32
    .lookupFunction<HANDLE Function(), int Function()>('GetProcessHeap');
final Pointer<Void> Function(int, int, int) _heapAlloc =
    _kernel32.lookupFunction<Pointer<Void> Function(HANDLE, DWORD, Size),
        Pointer<Void> Function(int, int, int)>('HeapAlloc');
final int Function(int, int, Pointer<Void>) _heapFree =
    _kernel32.lookupFunction<BOOL Function(HANDLE, DWORD, Pointer<Void>),
        int Function(int, int, Pointer<Void>)>('HeapFree');

/// Zero-filled memory from the process heap, package:ffi's `calloc` on
/// Windows. `calloc<T>(n)` works through dart:ffi's `AllocatorAlloc`.
final class _ProcessHeapAllocator implements Allocator {
  const _ProcessHeapAllocator();

  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) {
    final pointer = _heapAlloc(
        _getProcessHeap(), _HEAP_ZERO_MEMORY, byteCount == 0 ? 1 : byteCount);
    if (pointer == nullptr) {
      throw StateError('HeapAlloc($byteCount) failed');
    }
    return pointer.cast();
  }

  @override
  void free(Pointer<NativeType> pointer) {
    _heapFree(_getProcessHeap(), 0, pointer.cast());
  }
}

const Allocator calloc = _ProcessHeapAllocator();

/// Everything allocated through it is freed at once by [releaseAll], as
/// package:ffi's `Arena`.
final class Arena implements Allocator {
  final List<Pointer<NativeType>> _allocations = [];

  @override
  Pointer<T> allocate<T extends NativeType>(int byteCount, {int? alignment}) {
    final pointer = calloc.allocate<T>(byteCount, alignment: alignment);
    _allocations.add(pointer);
    return pointer;
  }

  /// A no-op: [releaseAll] frees everything.
  @override
  void free(Pointer<NativeType> pointer) {}

  void releaseAll() {
    for (final pointer in _allocations) {
      calloc.free(pointer);
    }
    _allocations.clear();
  }
}

extension NativeUtf16 on String {
  /// This string as a NUL-terminated UTF-16 buffer (a `LPWSTR`). Embedded
  /// NULs are kept, which is what an environment block needs.
  Pointer<Uint16> toNativeUtf16({required Allocator allocator}) {
    final units = codeUnits;
    final pointer = allocator<Uint16>(units.length + 1);
    pointer.asTypedList(units.length + 1)
      ..setAll(0, units)
      ..[units.length] = 0;
    return pointer;
  }
}
