// ignore_for_file: deprecated_member_use
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Asks where to save [bytes] and writes them there. Resolves to the path (or, where the system
/// gives no path, the file's name), or null when the listener cancelled.
Future<String?> saveBytes({
  required String title,
  required String fileName,
  required Uint8List bytes,
  required List<String> extensions,
  String? initialDirectory,
}) async {
  final uri = await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    dialogTitle: title,
    initialDirectory: initialDirectory,
    darwinOptions: DarwinOptions(saveExtensions: extensions, enforceSaveExtension: false),
    windowsOptions: WindowsOptions(saveExtensions: extensions, enforceSaveExtension: false),
    linuxOptions: LinuxOptions(saveExtensions: extensions),
  );
  if (uri == null) return null;
  if (uri.scheme == 'file' || uri.scheme.isEmpty) return uri.toFilePath();
  return uri.pathSegments.isEmpty ? uri.toString() : Uri.decodeComponent(uri.pathSegments.last);
}

/// Paths of the files the listener picks; empty when cancelled.
Future<List<String>> pickFilePaths({String? title, FileType type = FileType.any, List<String>? extensions}) async {
  final picked = await FilePicker.pickFiles(dialogTitle: title, type: type, allowedExtensions: extensions);
  return [for (final file in picked) if (file.path != null) file.path!];
}

/// One file; null when cancelled.
Future<String?> pickFilePath({String? title, FileType type = FileType.any, List<String>? extensions}) async {
  final picked = await FilePicker.pickFile(dialogTitle: title, type: type, allowedExtensions: extensions);
  return picked?.path;
}

/// A folder, as a path the app can read; null when cancelled.
Future<String?> pickFolder(String title, [String? initial]) =>
    FilePicker.getDirectoryPath(dialogTitle: title, initialDirectory: initial == null || initial.isEmpty ? null : initial);
