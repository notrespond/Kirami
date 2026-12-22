import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

typedef _GetDiskFreeSpaceExNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Uint64>,
      Pointer<Uint64>,
      Pointer<Uint64>,
    );
typedef _GetDiskFreeSpaceExDart =
    int Function(
      Pointer<Void>,
      Pointer<Uint64>,
      Pointer<Uint64>,
      Pointer<Uint64>,
    );
typedef _GetProcessHeapNative = Pointer<Void> Function();
typedef _GetProcessHeapDart = Pointer<Void> Function();
typedef _HeapAllocNative = Pointer<Void> Function(Pointer<Void>, Uint32, Uint64);
typedef _HeapAllocDart = Pointer<Void> Function(Pointer<Void>, int, int);
typedef _HeapFreeNative = Int32 Function(Pointer<Void>, Uint32, Pointer<Void>);
typedef _HeapFreeDart = int Function(Pointer<Void>, int, Pointer<Void>);
typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

class _DiskKernel32 {
  _DiskKernel32._(DynamicLibrary lib)
    : getDiskFreeSpaceEx = lib.lookupFunction<
        _GetDiskFreeSpaceExNative,
        _GetDiskFreeSpaceExDart
      >('GetDiskFreeSpaceExW'),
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

  static _DiskKernel32? _cached;
  static bool _attempted = false;

  static _DiskKernel32? get instance {
    if (_attempted) return _cached;
    _attempted = true;
    if (!Platform.isWindows) return null;
    try {
      _cached = _DiskKernel32._(DynamicLibrary.open('kernel32.dll'));
    } catch (error) {
      debugPrint('[asr] disk space probe unavailable: $error');
      _cached = null;
    }
    return _cached;
  }

  final int Function(
    Pointer<Void>,
    Pointer<Uint64>,
    Pointer<Uint64>,
    Pointer<Uint64>,
  )
  getDiskFreeSpaceEx;
  final Pointer<Void> Function() getProcessHeap;
  final Pointer<Void> Function(Pointer<Void>, int, int) heapAlloc;
  final int Function(Pointer<Void>, int, Pointer<Void>) heapFree;
  final int Function() getLastError;
}

/// Returns available bytes for [path] on Windows, or `null` when the probe
/// cannot run (non-Windows or API failure). Callers treat `null` as unknown
/// and leave the final write error to surface during staging.
int? availableDiskBytesSync(String path) {
  if (!Platform.isWindows) return null;
  final api = _DiskKernel32.instance;
  if (api == null) return null;
  const heapZeroMemory = 0x00000008;
  final heap = api.getProcessHeap();
  if (heap.address == 0) {
    debugPrint('[asr] disk space probe: GetProcessHeap failed');
    return null;
  }
  final units = path.codeUnits;
  final byteLength = (units.length + 1) * 2;
  Pointer<Void>? pathBuffer;
  Pointer<Void>? freeBuffer;
  try {
    pathBuffer = api.heapAlloc(heap, heapZeroMemory, byteLength);
    if (pathBuffer.address == 0) {
      debugPrint('[asr] disk space probe: HeapAlloc(path) failed');
      return null;
    }
    final pathUnits = pathBuffer.cast<Uint16>();
    for (var i = 0; i < units.length; i++) {
      (pathUnits + i).value = units[i];
    }
    (pathUnits + units.length).value = 0;
    freeBuffer = api.heapAlloc(heap, heapZeroMemory, 8);
    if (freeBuffer.address == 0) {
      debugPrint('[asr] disk space probe: HeapAlloc(out) failed');
      return null;
    }
    final ok = api.getDiskFreeSpaceEx(
      pathBuffer,
      freeBuffer.cast<Uint64>(),
      nullptr,
      nullptr,
    );
    if (ok == 0) {
      debugPrint(
        '[asr] disk space probe failed for $path (${api.getLastError()})',
      );
      return null;
    }
    return freeBuffer.cast<Uint64>().value;
  } catch (error) {
    debugPrint('[asr] disk space probe error: $error');
    return null;
  } finally {
    if (freeBuffer != null && freeBuffer.address != 0) {
      api.heapFree(heap, 0, freeBuffer);
    }
    if (pathBuffer != null && pathBuffer.address != 0) {
      api.heapFree(heap, 0, pathBuffer);
    }
  }
}
