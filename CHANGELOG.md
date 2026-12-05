## 0.1.1

- Smaller package: tests, fixtures and development tools are no longer
  published (they remain in the repository and run in CI). No code changes.

## 0.1.0

First release: a pure Dart port of SheetJS 0.20.3 (Community Edition).

- Read and write XLSX/XLSM, ODS, FODS, CSV, TXT and HTML; parsing compared
  cell by cell with the original SheetJS.
- `XLSX.utils` (`aoaToSheet`, `sheetToJson`, `sheetToCsv`, …) and number
  formatting (`SSF`), matching SheetJS in 377,713 test cases.
- In-place ODS editing (`OdsDocument`) that keeps styles and everything else.
- XLSX cell styles and sheet features beyond SheetJS CE: fonts, fills,
  borders, alignment, frozen panes, protection, data validation, conditional
  formatting, page setup, print titles, images, tables, auto-fit and
  inserting/deleting rows and columns.
- Browser helpers (`package:sheetjs_dart/web.dart`): download a workbook and
  read a `File`/`Blob`, built on `dart:js_interop` only.
- Zero dependencies; runs on the VM, AOT, Flutter and the web.
