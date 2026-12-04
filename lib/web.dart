/// Browser helpers: `XLSX.writeFile` as a download and reading a `Blob` or
/// `File` (from an `<input type="file">` or a drop), for dart2js and
/// dart2wasm.
///
/// Built on `dart:js_interop` only, so the package keeps zero dependencies.
/// The `blob` arguments accept a `Blob`/`File` from `package:web`, from
/// `dart:html` or any other JS `Blob`.
///
/// ```dart
/// import 'package:sheetjs_dart/web.dart';
///
/// final ws = XLSX.utils.aoaToSheet([['Name', 'Amount'], ['Alpha', 10]]);
/// writeFile(XLSX.utils.bookNew(ws, 'Report'), 'report.xlsx'); // downloads
///
/// final wb = await readBlob(input.files!.item(0)!); // dart:html: input.files!.first
/// ```
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'sheetjs_dart.dart';

export 'sheetjs_dart.dart';

/// `XLSX.writeFile` in the browser: writes [wb] and downloads it as
/// [filename]. Without [opts], the format comes from the extension of
/// [filename] ([bookTypeFromPath]).
void writeFile(WorkBook wb, String filename, [WriteOptions? opts]) {
  opts ??= WriteOptions(bookType: bookTypeFromPath(filename));
  downloadBytes(XLSX.write(wb, opts), filename, mimeType: opts.bookType.mimeType);
}

/// Downloads [bytes] as [filename] (any content, such as
/// `OdsDocument.save()`). Without [mimeType], it comes from the extension of
/// [filename].
///
/// The object URL is released after [revokeAfter]: some browsers still read
/// it after the click returns.
void downloadBytes(List<int> bytes, String filename,
    {String? mimeType, Duration revokeAfter = const Duration(seconds: 40)}) {
  if (mimeType == null) {
    try {
      mimeType = bookTypeFromPath(filename).mimeType;
    } on ArgumentError {
      mimeType = 'application/octet-stream';
    }
  }
  final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  final blob = _Blob(<JSAny>[data.toJS].toJS, _BlobOptions(type: mimeType));
  final url = _URL.createObjectURL(blob);
  final a = _document.createElement('a') as _Anchor
    ..href = url
    ..download = filename
    ..rel = 'noopener';
  final body = _document.body;
  body?.appendChild(a);
  try {
    a.click();
  } finally {
    body?.removeChild(a);
    Timer(revokeAfter, () => _URL.revokeObjectURL(url));
  }
}

/// The bytes of a `Blob` or `File`.
Future<Uint8List> readBlobBytes(Object blob) async {
  final buffer = await _asBlob(blob).arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

/// `XLSX.read` of a `Blob` or `File`, such as the file chosen in an
/// `<input type="file">`.
Future<WorkBook> readBlob(Object blob, [ReadOptions opts = const ReadOptions()]) async =>
    XLSX.read(await readBlobBytes(blob), opts);

/// Opens an ODS `Blob` or `File` for editing.
Future<OdsDocument> openOdsBlob(Object blob) async => OdsDocument.open(await readBlobBytes(blob));

_Blob _asBlob(Object blob) {
  if (blob is JSObject) return blob as _Blob;
  throw ArgumentError.value(blob, 'blob', 'not a JavaScript Blob or File');
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, _BlobOptions options);
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _BlobOptions._(JSObject _) implements JSObject {
  external factory _BlobOptions({String type});
}

@JS('URL')
extension type _URL._(JSObject _) implements JSObject {
  external static String createObjectURL(_Blob blob);
  external static void revokeObjectURL(String url);
}

@JS('document')
external _Document get _document;

extension type _Document._(JSObject _) implements JSObject {
  external JSObject createElement(String tag);
  external _Node? get body;
}

extension type _Node._(JSObject _) implements JSObject {
  external JSObject appendChild(JSObject node);
  external JSObject removeChild(JSObject node);
}

extension type _Anchor._(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external set rel(String value);
  external void click();
}
