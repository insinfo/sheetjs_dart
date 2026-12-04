/// Leitura e gravação em disco (`XLSX.readFile` / `XLSX.writeFile`), só para
/// plataformas com `dart:io` (VM, Flutter móvel/desktop). Na web, use
/// [XLSX.read] e [XLSX.write] com bytes.
library;

import 'dart:io';
import 'dart:typed_data';

import 'sheetjs_dart.dart';

export 'sheetjs_dart.dart';

/// `XLSX.readFile`.
WorkBook readFile(String path, [ReadOptions opts = const ReadOptions()]) =>
    XLSX.read(File(path).readAsBytesSync(), opts);

/// `XLSX.writeFile`. Sem [opts], o formato vem da extensão do arquivo.
void writeFile(WorkBook wb, String path, [WriteOptions? opts]) {
  opts ??= WriteOptions(bookType: bookTypeFromPath(path));
  File(path).writeAsBytesSync(XLSX.write(wb, opts));
}

/// Formato pela extensão (`.xlsx`, `.ods`, `.fods`, `.csv`, `.txt`, `.html`).
BookType bookTypeFromPath(String path) {
  final dot = path.lastIndexOf('.');
  return dot < 0 ? BookType.xlsx : BookType.parse(path.substring(dot + 1));
}

/// Abre um ODS para edição.
OdsDocument openOds(String path) => OdsDocument.open(File(path).readAsBytesSync());

/// Grava um ODS editado.
void saveOds(OdsDocument doc, String path, {bool dropThumbnail = false}) =>
    File(path).writeAsBytesSync(doc.save(dropThumbnail: dropThumbnail));

/// Lê os bytes de um arquivo.
Uint8List readBytes(String path) => File(path).readAsBytesSync();
