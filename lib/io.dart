/// Reading and writing on disk (`XLSX.readFile` / `XLSX.writeFile`), only for
/// platforms with `dart:io` (VM, Flutter mobile/desktop). On the web, use
/// [XLSX.read] and [XLSX.write] with bytes.
library;

import 'dart:io';
import 'dart:typed_data';

import 'sheetjs_dart.dart';

export 'sheetjs_dart.dart';

/// `XLSX.readFile`.
WorkBook readFile(String path, [ReadOptions opts = const ReadOptions()]) =>
    XLSX.read(File(path).readAsBytesSync(), opts);

/// `XLSX.writeFile`. Without [opts], the format comes from the file extension.
void writeFile(WorkBook wb, String path, [WriteOptions? opts]) {
  opts ??= WriteOptions(bookType: bookTypeFromPath(path));
  File(path).writeAsBytesSync(XLSX.write(wb, opts));
}

/// Format from the extension (`.xlsx`, `.ods`, `.fods`, `.csv`, `.txt`, `.html`).
BookType bookTypeFromPath(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 ? BookType.xlsx : BookType.parse(path.substring(dot + 1));
}

/// Opens an ODS file for editing.
OdsDocument openOds(String path) => OdsDocument.open(File(path).readAsBytesSync());

/// Writes an edited ODS file.
void saveOds(OdsDocument doc, String path, {bool dropThumbnail = false}) =>
    File(path).writeAsBytesSync(doc.save(dropThumbnail: dropThumbnail));

/// Reads the bytes of a file.
Uint8List readBytes(String path) => File(path).readAsBytesSync();
