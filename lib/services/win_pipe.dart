import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

// Dart's File turns \.\pipe\… into a network path, so named pipes are opened through Windows itself.

final _kernel = DynamicLibrary.open('kernel32.dll');

final _createFile = _kernel.lookupFunction<
    IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
final _writeFile = _kernel.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
    int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('WriteFile');
final _readFile = _kernel.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
    int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('ReadFile');
final _peek = _kernel.lookupFunction<
    Int32 Function(IntPtr, Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>),
    int Function(int, Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>)>('PeekNamedPipe');
final _closeHandle = _kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

const _genericRead = 0x80000000;
const _genericWrite = 0x40000000;
const _openExisting = 3;
const _invalid = -1;

/// A client end of a Windows named pipe.
class WinPipe {
  WinPipe._(this._handle);
  int _handle;
  final Pointer<Uint32> _countPtr = calloc<Uint32>();

  /// Opens `\.\pipe\[name]`; null when no such pipe is being served.
  static WinPipe? open(String name) {
    final path = (r'\\.\pipe\' + name).toNativeUtf16();
    try {
      final handle = _createFile(path, _genericRead | _genericWrite, 0, nullptr, _openExisting, 0, 0);
      return handle == _invalid || handle == 0 ? null : WinPipe._(handle);
    } finally {
      calloc.free(path);
    }
  }

  bool get isOpen => _handle != 0;

  void write(Uint8List bytes) {
    if (_handle == 0) throw StateError('closed');
    final buffer = calloc<Uint8>(bytes.length);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      if (_writeFile(_handle, buffer, bytes.length, _countPtr, nullptr) == 0) throw StateError('write failed');
    } finally {
      calloc.free(buffer);
    }
  }

  /// Bytes waiting to be read, without blocking; -1 once the other end has gone.
  int available() {
    if (_handle == 0) return -1;
    return _peek(_handle, nullptr, 0, nullptr, _countPtr, nullptr) == 0 ? -1 : _countPtr.value;
  }

  /// Reads exactly [length] bytes; call only once [available] says they are there.
  Uint8List read(int length) {
    if (_handle == 0) throw StateError('closed');
    if (length <= 0 || length > 1024 * 1024) throw RangeError.value(length, 'length');
    final buffer = calloc<Uint8>(length);
    try {
      var at = 0;
      while (at < length) {
        if (_readFile(_handle, buffer + at, length - at, _countPtr, nullptr) == 0 || _countPtr.value == 0) throw StateError('read failed');
        at += _countPtr.value;
      }
      return Uint8List.fromList(buffer.asTypedList(length));
    } finally {
      calloc.free(buffer);
    }
  }

  void close() {
    if (_handle != 0) {
      _closeHandle(_handle);
      _handle = 0;
      calloc.free(_countPtr);
    }
  }
}
