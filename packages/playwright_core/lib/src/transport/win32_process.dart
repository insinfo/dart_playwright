// package:win32 flip-flops between namespaced (FILE_FLAGS_AND_ATTRIBUTES.*)
// and top-level constants across versions, deprecating whichever is not
// current. The values are identical; silence the churn.
// ignore_for_file: deprecated_member_use
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import 'browser_process_registry.dart';

class Win32Process {
  final int processId;
  final int processHandle;
  final int threadHandle;

  final int jugglerWriteHandle; // FD3 Write in parent
  final int jugglerReadHandle; // FD4 Read in parent

  Win32Process._(
    this.processId,
    this.processHandle,
    this.threadHandle,
    this.jugglerWriteHandle,
    this.jugglerReadHandle,
  );

  bool _killed = false;
  bool _released = false;
  bool _commandPipeClosed = false;

  /// Whether [kill] already ran. Handles must not be closed twice.
  bool get isKilled => _killed;

  /// Whether the process is still running.
  bool get isAlive => !_released && _stillActive();

  /// Whether the process object is still unsignaled, i.e. not fully gone.
  ///
  /// Not `GetExitCodeProcess`: `TerminateProcess` sets the exit code the
  /// moment it is called, while the process can stay alive for seconds more
  /// — a thread stuck in a driver call (a crashed GPU process, say) holds the
  /// teardown — and keeps every handle it has open, its profile lock among
  /// them. The object is signaled only after the handle table is gone.
  bool _stillActive() =>
      WaitForSingleObject(processHandle, 0) == WAIT_EVENT.WAIT_TIMEOUT;

  /// Closes our end of the command pipe (the child's fd 3), so the browser
  /// reads end-of-file after whatever was already written to it — which is
  /// how it learns that we are gone, as upstream's pipe does.
  void closeCommandPipe() {
    if (_commandPipeClosed) return;
    _commandPipeClosed = true;
    CloseHandle(jugglerWriteHandle);
  }

  /// Lets the browser finish exiting on its own, then reaps whatever is left.
  ///
  /// The wait is what makes a persistent profile usable: a browser told to
  /// shut down closes its inspector pipe long before it has finished writing
  /// cookies, localStorage and history back to disk. Killing it the moment
  /// the pipe drops loses exactly the state the profile exists to keep.
  /// After [grace] the tree goes down regardless — a browser that will not
  /// exit is the case that was leaking processes in the first place.
  ///
  /// Returning means the process is gone, killed or not, as upstream's
  /// `kill()` awaits the actual exit. `TerminateProcess` only starts the
  /// termination; until it completes the old browser still holds its
  /// profile (Firefox's `parent.lock`, Chromium's `lockfile`), and a relaunch
  /// on the same `userDataDir` in that window is refused by the browser.
  Future<void> terminate({Duration grace = const Duration(seconds: 5)}) async {
    if (!_killed) {
      await _waitWhileActive(grace);
      _forceKill();
    }
    await _waitWhileActive(_exitAfterKillTimeout);
    _release();
  }

  static const _exitAfterKillTimeout = Duration(seconds: 10);

  Future<void> _waitWhileActive(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (!_released && _stillActive() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  /// Kills the process tree and releases every handle right away, for the
  /// paths that cannot wait (a failed launch, an interrupted run).
  void kill() {
    _forceKill();
    _release();
  }

  void _forceKill() {
    // Closing a handle twice is undefined behaviour, and `kill` is reached
    // from both the transport's explicit close and its end-of-pipe handler.
    if (_killed) return;
    _killed = true;
    BrowserProcessRegistry.unregister(processId);
    // A browser that already exited on its own has nothing left to kill, and
    // its pid may by now belong to an unrelated process that taskkill /T
    // would take down with its whole tree.
    if (_stillActive()) {
      // TerminateProcess reaches only the browser process itself; its
      // renderer and GPU children stay alive and orphaned. taskkill /T walks
      // the tree — while the root is still there to walk it from, so it goes
      // first, and TerminateProcess is the fallback for the root.
      killProcessTree(processId);
      // Kill before closing the read handle: the browser's death breaks the
      // inspector pipe, which is what releases the reader isolate blocked in
      // ReadFile. Closing that handle while a thread is still blocked on it
      // never unblocks it, and a stuck isolate keeps the Dart VM from
      // exiting.
      TerminateProcess(processHandle, 0);
    }
    closeCommandPipe();
  }

  void _release() {
    if (_released) return;
    _released = true;
    CloseHandle(processHandle);
    CloseHandle(threadHandle);
    CloseHandle(jugglerReadHandle);
  }

  static int _pipeSerial = 0;

  static void _createOverlappedPipe(
      Arena arena,
      Pointer<HANDLE> hRead,
      Pointer<HANDLE> hWrite,
      Pointer<SECURITY_ATTRIBUTES> sa,
      bool parentReads) {
    final name =
        '\\\\.\\pipe\\playwright_dart_${Isolate.current.hashCode}_${_pipeSerial++}';
    final pName = name.toNativeUtf16(allocator: arena);

    final serverHandle = CreateNamedPipe(
        pName,
        parentReads
            ? FILE_FLAGS_AND_ATTRIBUTES.PIPE_ACCESS_INBOUND
            : FILE_FLAGS_AND_ATTRIBUTES.PIPE_ACCESS_OUTBOUND,
        NAMED_PIPE_MODE.PIPE_TYPE_BYTE | NAMED_PIPE_MODE.PIPE_WAIT,
        1,
        65536,
        65536,
        0,
        nullptr);

    if (serverHandle == INVALID_HANDLE_VALUE) {
      throw Exception('CreateNamedPipe failed: ${GetLastError()}');
    }

    final clientHandle = CreateFile(
        pName,
        parentReads
            ? GENERIC_ACCESS_RIGHTS.GENERIC_WRITE
            : GENERIC_ACCESS_RIGHTS.GENERIC_READ,
        0,
        sa,
        FILE_CREATION_DISPOSITION.OPEN_EXISTING,
        FILE_FLAGS_AND_ATTRIBUTES.FILE_ATTRIBUTE_NORMAL,
        0);

    if (clientHandle == INVALID_HANDLE_VALUE) {
      CloseHandle(serverHandle);
      throw Exception('CreateFile failed: ${GetLastError()}');
    }

    if (parentReads) {
      hRead.value = serverHandle;
      hWrite.value = clientHandle;
    } else {
      hRead.value = clientHandle;
      hWrite.value = serverHandle;
    }
  }

  static Win32Process start(String executablePath, List<String> arguments,
      {Map<String, String>? environment}) {
    if (!Platform.isWindows) {
      throw UnsupportedError('Win32Process is only supported on Windows');
    }

    final arena = Arena();

    // Create Pipes
    final fd3Read = arena<HANDLE>();
    final fd3Write = arena<HANDLE>();
    final fd4Read = arena<HANDLE>();
    final fd4Write = arena<HANDLE>();

    final securityAttributes = arena<SECURITY_ATTRIBUTES>();
    securityAttributes.ref.nLength = sizeOf<SECURITY_ATTRIBUTES>();
    securityAttributes.ref.bInheritHandle = TRUE;
    securityAttributes.ref.lpSecurityDescriptor = nullptr;

    _createOverlappedPipe(arena, fd3Read, fd3Write, securityAttributes,
        false); // parent writes, child reads
    _createOverlappedPipe(arena, fd4Read, fd4Write, securityAttributes,
        true); // parent reads, child writes

    final hStdInRead = arena<HANDLE>();
    final hStdInWrite = arena<HANDLE>();
    final hStdOutRead = arena<HANDLE>();
    final hStdOutWrite = arena<HANDLE>();
    final hStdErrRead = arena<HANDLE>();
    final hStdErrWrite = arena<HANDLE>();

    _createOverlappedPipe(
        arena, hStdInRead, hStdInWrite, securityAttributes, false);
    _createOverlappedPipe(
        arena, hStdOutRead, hStdOutWrite, securityAttributes, true);
    _createOverlappedPipe(
        arena, hStdErrRead, hStdErrWrite, securityAttributes, true);

    final handles = <int>[
      hStdInRead.value,
      hStdOutWrite.value,
      hStdErrWrite.value,
      fd3Read.value,
      fd4Write.value,
    ];

    final count = handles.length;
    final size = 4 + count * 1 + count * 8;
    final lpReserved2 = arena<Uint8>(size);
    final byteData = ByteData.view(lpReserved2.asTypedList(size).buffer);

    byteData.setInt32(0, count, Endian.host);
    for (int i = 0; i < count; i++) {
      byteData.setUint8(4 + i, 0x09); // 0x09 = FOPEN (0x01) | FPIPE (0x08)
    }

    for (int i = 0; i < count; i++) {
      byteData.setInt64(4 + count + i * 8, handles[i], Endian.host);
    }

    final startupInfo = arena<STARTUPINFO>();
    startupInfo.ref.cb = sizeOf<STARTUPINFO>();
    startupInfo.ref.cbReserved2 = size;
    startupInfo.ref.lpReserved2 = lpReserved2;
    startupInfo.ref.dwFlags = STARTUPINFOW_FLAGS.STARTF_USESTDHANDLES |
        STARTUPINFOW_FLAGS.STARTF_USESHOWWINDOW;
    startupInfo.ref.wShowWindow = SHOW_WINDOW_CMD.SW_HIDE;
    startupInfo.ref.hStdInput = handles[0];
    startupInfo.ref.hStdOutput = handles[1];
    startupInfo.ref.hStdError = handles[2];

    // Command line construction
    final StringBuffer cmdBuffer = StringBuffer();
    cmdBuffer.write('"$executablePath"');
    for (var arg in arguments) {
      cmdBuffer.write(' ');
      if (arg.contains(' ') || arg.contains('"')) {
        cmdBuffer.write('"${arg.replaceAll('"', '\\"')}"');
      } else {
        cmdBuffer.write(arg);
      }
    }

    final pCommandLine = cmdBuffer.toString().toNativeUtf16(allocator: arena);

    Pointer<Void> lpEnvironment = nullptr;
    if (environment != null) {
      final envBuffer = StringBuffer();
      for (final entry in environment.entries) {
        envBuffer.write('${entry.key}=${entry.value}\x00');
      }
      envBuffer.write('\x00');
      lpEnvironment =
          envBuffer.toString().toNativeUtf16(allocator: arena).cast();
    }

    final processInformation = arena<PROCESS_INFORMATION>();

    final result = CreateProcess(
      nullptr,
      pCommandLine,
      nullptr,
      nullptr,
      TRUE,
      PROCESS_CREATION_FLAGS.CREATE_UNICODE_ENVIRONMENT,
      lpEnvironment,
      nullptr,
      startupInfo,
      processInformation,
    );

    if (result == 0) {
      final error = GetLastError();
      arena.releaseAll();
      throw Exception('CreateProcess failed with error $error');
    }

    CloseHandle(hStdInRead.value);
    CloseHandle(hStdOutWrite.value);
    CloseHandle(hStdErrWrite.value);
    CloseHandle(fd3Read.value);
    CloseHandle(fd4Write.value);

    // We don't use the standard I/O pipes for anything in Dart
    CloseHandle(hStdInWrite.value);
    CloseHandle(hStdOutRead.value);
    CloseHandle(hStdErrRead.value);

    final win32Process = Win32Process._(
      processInformation.ref.dwProcessId,
      processInformation.ref.hProcess,
      processInformation.ref.hThread,
      fd3Write.value,
      fd4Read.value,
    );

    arena.releaseAll();
    return win32Process;
  }
}
