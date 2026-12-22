import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

abstract interface class AsrJobHandle {
  void close();
}

/// Minimal Windows Job Object binding used to guarantee the ASR sidecar is
/// killed by the OS if Kirami exits or crashes, even before graceful cleanup.
///
/// `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` is set on a Job Object; the sidecar is
/// assigned immediately after `Process.start`. Any failure is diagnostic only
/// and callers fall back to `--parent-pid` + stdin EOF watching.
abstract final class WindowsJobObject {
  static const int _jobObjectExtendedLimitInformation = 9;
  static const int _jobObjectLimitKillOnJobClose = 0x00002000;
  static const int _processSetQuota = 0x0100;
  static const int _processTerminate = 0x0001;
  static const int _processQueryLimitedInformation = 0x1000;
  static const int _heapZeroMemory = 0x00000008;

  static WindowsJobHandle? attach(int pid) {
    if (!Platform.isWindows) return null;
    final api = _Kernel32.instance;
    if (api == null) return null;
    Pointer<Void>? job;
    Pointer<Void>? process;
    Pointer<Void>? limitBuffer;
    final heap = api.getProcessHeap();
    if (heap.address == 0) {
      debugPrint('[asr] Job Object fallback: GetProcessHeap failed');
      return null;
    }
    try {
      // sizeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION) == 144 on x64,
      // with LimitFlags at byte offset 16.
      const extendedLimitSize = 144;
      const limitFlagsOffset = 16;
      job = api.createJobObject(nullptr, nullptr);
      if (job.address == 0) {
        debugPrint(
          '[asr] Job Object fallback: CreateJobObjectW failed (${api.getLastError()})',
        );
        return null;
      }
      limitBuffer = api.heapAlloc(heap, _heapZeroMemory, extendedLimitSize);
      if (limitBuffer.address == 0) {
        debugPrint('[asr] Job Object fallback: HeapAlloc failed');
        api.closeHandle(job);
        return null;
      }
      final flagsPtr = limitBuffer.cast<Uint8>() + limitFlagsOffset;
      flagsPtr.value = _jobObjectLimitKillOnJobClose & 0xFF;
      (flagsPtr + 1).value = (_jobObjectLimitKillOnJobClose >> 8) & 0xFF;
      final setOk = api.setInformationJobObject(
        job,
        _jobObjectExtendedLimitInformation,
        limitBuffer,
        extendedLimitSize,
      );
      if (setOk == 0) {
        debugPrint(
          '[asr] Job Object fallback: SetInformationJobObject failed (${api.getLastError()})',
        );
        api.heapFree(heap, 0, limitBuffer);
        api.closeHandle(job);
        return null;
      }
      api.heapFree(heap, 0, limitBuffer);
      limitBuffer = null;

      process = api.openProcess(
        _processSetQuota | _processTerminate | _processQueryLimitedInformation,
        0,
        pid,
      );
      if (process.address == 0) {
        debugPrint(
          '[asr] Job Object fallback: OpenProcess($pid) failed (${api.getLastError()})',
        );
        api.closeHandle(job);
        return null;
      }
      final assignOk = api.assignProcessToJobObject(job, process);
      api.closeHandle(process);
      process = null;
      if (assignOk == 0) {
        debugPrint(
          '[asr] Job Object fallback: AssignProcessToJobObject($pid) failed (${api.getLastError()})',
        );
        api.closeHandle(job);
        return null;
      }
      return WindowsJobHandle._(api, job);
    } catch (error) {
      debugPrint('[asr] Job Object fallback: $error');
      if (limitBuffer != null && limitBuffer.address != 0) {
        api.heapFree(heap, 0, limitBuffer);
      }
      if (process != null && process.address != 0) api.closeHandle(process);
      if (job != null && job.address != 0) api.closeHandle(job);
      return null;
    }
  }
}

class WindowsJobHandle implements AsrJobHandle {
  WindowsJobHandle._(this._api, this._handle);

  final _Kernel32 _api;
  Pointer<Void> _handle;
  bool _closed = false;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    if (_handle.address != 0) {
      _api.closeHandle(_handle);
      _handle = nullptr;
    }
  }
}

typedef _CreateJobObjectNative =
    Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _CreateJobObjectDart =
    Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _SetInformationJobObjectNative =
    Int32 Function(Pointer<Void>, Int32, Pointer<Void>, Uint32);
typedef _SetInformationJobObjectDart =
    int Function(Pointer<Void>, int, Pointer<Void>, int);
typedef _OpenProcessNative = Pointer<Void> Function(Uint32, Int32, Uint32);
typedef _OpenProcessDart = Pointer<Void> Function(int, int, int);
typedef _AssignProcessToJobNative =
    Int32 Function(Pointer<Void>, Pointer<Void>);
typedef _AssignProcessToJobDart = int Function(Pointer<Void>, Pointer<Void>);
typedef _CloseHandleNative = Int32 Function(Pointer<Void>);
typedef _CloseHandleDart = int Function(Pointer<Void>);
typedef _GetProcessHeapNative = Pointer<Void> Function();
typedef _GetProcessHeapDart = Pointer<Void> Function();
typedef _HeapAllocNative = Pointer<Void> Function(Pointer<Void>, Uint32, Uint64);
typedef _HeapAllocDart = Pointer<Void> Function(Pointer<Void>, int, int);
typedef _HeapFreeNative = Int32 Function(Pointer<Void>, Uint32, Pointer<Void>);
typedef _HeapFreeDart = int Function(Pointer<Void>, int, Pointer<Void>);
typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

class _Kernel32 {
  _Kernel32._(DynamicLibrary lib)
    : createJobObject = lib
          .lookupFunction<_CreateJobObjectNative, _CreateJobObjectDart>(
            'CreateJobObjectW',
          ),
      setInformationJobObject = lib.lookupFunction<
        _SetInformationJobObjectNative,
        _SetInformationJobObjectDart
      >('SetInformationJobObject'),
      openProcess = lib.lookupFunction<_OpenProcessNative, _OpenProcessDart>(
        'OpenProcess',
      ),
      assignProcessToJobObject = lib.lookupFunction<
        _AssignProcessToJobNative,
        _AssignProcessToJobDart
      >('AssignProcessToJobObject'),
      closeHandle = lib.lookupFunction<_CloseHandleNative, _CloseHandleDart>(
        'CloseHandle',
      ),
      getProcessHeap = lib
          .lookupFunction<_GetProcessHeapNative, _GetProcessHeapDart>(
            'GetProcessHeap',
          ),
      heapAlloc = lib.lookupFunction<_HeapAllocNative, _HeapAllocDart>(
        'HeapAlloc',
      ),
      heapFree = lib.lookupFunction<_HeapFreeNative, _HeapFreeDart>('HeapFree'),
      getLastError = lib
          .lookupFunction<_GetLastErrorNative, _GetLastErrorDart>(
            'GetLastError',
          );

  static _Kernel32? _cached;
  static bool _attempted = false;

  static _Kernel32? get instance {
    if (_attempted) return _cached;
    _attempted = true;
    if (!Platform.isWindows) return null;
    try {
      _cached = _Kernel32._(DynamicLibrary.open('kernel32.dll'));
    } catch (error) {
      debugPrint('[asr] Job Object fallback: kernel32 unavailable: $error');
      _cached = null;
    }
    return _cached;
  }

  final Pointer<Void> Function(Pointer<Void>, Pointer<Void>) createJobObject;
  final int Function(Pointer<Void>, int, Pointer<Void>, int)
  setInformationJobObject;
  final Pointer<Void> Function(int, int, int) openProcess;
  final int Function(Pointer<Void>, Pointer<Void>) assignProcessToJobObject;
  final int Function(Pointer<Void>) closeHandle;
  final Pointer<Void> Function() getProcessHeap;
  final Pointer<Void> Function(Pointer<Void>, int, int) heapAlloc;
  final int Function(Pointer<Void>, int, Pointer<Void>) heapFree;
  final int Function() getLastError;
}
