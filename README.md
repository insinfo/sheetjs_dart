# sheetjs_dart

[![pub package](https://img.shields.io/pub/v/sheetjs_dart.svg)](https://pub.dev/packages/sheetjs_dart) [![CI](https://github.com/insinfo/sheetjs_dart/actions/workflows/ci.yml/badge.svg)](https://github.com/insinfo/sheetjs_dart/actions/workflows/ci.yml)

A pure Dart port of [SheetJS](https://git.sheetjs.com/sheetjs/sheetjs) 0.20.3 (Community Edition) for reading and writing spreadsheets. It also includes an ODS editor that modifies a file in place instead of rebuilding it.

- **Zero dependencies.** `pubspec.yaml` declares no packages. ZIP (inflate/deflate), CRC-32, the XML layer and number formatting (SSF) are implemented here.
- **Runs on every Dart platform** (VM, AOT, Flutter and the web). Only `lib/io.dart` uses `dart:io`; `lib/web.dart` (browser download and reading of a `File`) uses only `dart:js_interop`.
- **Compatible with SheetJS.** Parsing is compared cell by cell against the original SheetJS: type, value, formatted text, formula, number format, hyperlink, comments, merges, `!ref` and `sheet_to_csv` output.

## Formats

| Format | Read | Write | Notes |
|---|---|---|---|
| XLSX / XLSM | yes | yes | formulas (including shared and array formulas), number formats, merges, hyperlinks, comments, defined names, autofilter, 1904 date system; beyond SheetJS CE: cell styles, frozen panes and sheet view, tab color, protection, data validation, conditional formatting, page setup, print area and titles, images and tables (see below) |
| ODS | yes | yes | also in-place editing with `OdsDocument` |
| FODS (flat XML ODS) | yes | yes | |
| CSV / TXT | yes | yes | separator, number and date detection as in SheetJS; TXT is UTF-16LE |
| HTML (table) | yes | yes | `data-t`, `data-v`, `data-z`, `colspan` and `rowspan` |
| XLS, XLSB, Numbers… | no | no | binary formats (CFB/BIFF) throw an error |

## Installation

```sh
dart pub add sheetjs_dart
```

## Usage

```dart
import 'package:sheetjs_dart/io.dart'; // readFile/writeFile on disk; in the browser use package:sheetjs_dart/web.dart

void main() {
  final wb = readFile('workbook.ods');
  final ws = wb.sheets[wb.sheetNames.first]!;

  // like XLSX.utils.sheet_to_json
  final rows = XLSX.utils.sheetToJson(ws);              // List<Map>
  final matrix = XLSX.utils.sheetToJson(ws, header: 1); // List<List>
  print(XLSX.utils.sheetToCsv(ws));

  // cell by cell (dense model, like "!data")
  final c = ws['B2'];               // Cell? with t, v, w, f, z, l, c...
  print('${c?.t} ${c?.v} ${c?.w}');

  // create and write
  final sheet = XLSX.utils.aoaToSheet([
    ['Name', 'Value'],
    ['a', 1],
    ['b', 2.5],
  ]);
  final out = XLSX.utils.bookNew(sheet, 'Data');
  writeFile(out, 'out.xlsx');                     // format from the extension
  writeFile(out, 'out.ods');
}
```

Anywhere, `XLSX.read(bytes)` and `XLSX.write(wb, WriteOptions(...))` take and return `Uint8List`; `BookType.xlsx.mimeType` gives the `Content-Type` for an HTTP response.

### In the browser

`package:sheetjs_dart/web.dart` adds what `XLSX.writeFile` and a file input do in SheetJS. It works with dart2js, DDC and dart2wasm, and the `blob` arguments take a `File` or `Blob` from `package:web`, from `dart:html` or any JS `Blob`.

```dart
import 'package:sheetjs_dart/web.dart';

// download (format and MIME type from the extension)
writeFile(XLSX.utils.bookNew(ws, 'Report'), 'report.xlsx');
downloadBytes(odsDocument.save(), 'edited.ods');

// the file chosen in an <input type="file"> (dart:html: input.files!.first)
final wb = await readBlob(input.files!.item(0)!, const ReadOptions(cellDates: true));
final rows = XLSX.utils.sheetToRows(wb.sheets[wb.sheetNames.first]);
```

### Coming from excel, excel_community, dart_excel or LiteXlsx

The port reads the files these libraries write (checked by `test/generators_test.dart`), so a file exported by an old screen can still be imported by a new one. The usual calls translate as follows (rows and columns are 0-based in the port, 1-based in dart_excel):

| excel / excel_community | sheetjs_dart |
|---|---|
| `Excel.decodeBytes(bytes)` | `XLSX.read(bytes, const ReadOptions(cellDates: true))` |
| `excel.tables.values.first.rows` | `XLSX.utils.sheetToRows(wb.sheets[wb.sheetNames.first])`: `String`, `num`, `bool`, `DateTime` or `null`; `ws.cellAt(r, c)` gives the type (`t`), format (`z`) and formula (`f`) |
| `Excel.createExcel()` and `rename(getDefaultSheet()!, name)` | `XLSX.utils.bookNew(ws, name)`; more sheets with `bookAppendSheet(wb, ws2, name2)` |
| `TextCellValue`, `IntCellValue`, `DoubleCellValue`, `BoolCellValue`, `FormulaCellValue` | `Cell.string`, `Cell.number`, `Cell.boolean`, `Cell.formula`, or plain Dart values in `aoaToSheet` |
| `DateCellValue` with `NumFormat.custom(formatCode: 'dd/mm/yyyy')` | `Cell.date(dt, z: 'dd/mm/yyyy')` |
| `sheet.updateCell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r), v, cellStyle: s)` | `ws.setCellAt(r, c, Cell.fromValue(v)..style = s)` |
| `CellStyle(bold:, fontSize:, fontColorHex:, backgroundColorHex:, horizontalAlign:, verticalAlign:, leftBorder: …, numberFormat:)` | `CellStyle(font: CellFont(bold:, size:, color:), fill: CellFill.solid(color), alignment: CellAlignment(horizontal:, vertical:), border: CellBorder.all(BorderSide(BorderStyle.thin, color)), numFmt:)` |
| `ExcelColor.fromHexString('#E9ECEF')` | `SheetColor('#E9ECEF')` |
| `sheet.merge(start, end, customValue: v)` | `ws['A1'] = Cell.string(v); ws.merge('A1:D1')` |
| `setColumnWidth(c, chars)`, `setRowHeight(r, points)` | `ws.setColumnWidth(c, chars)`, `ws.setRowHeight(r, points)` |
| `excel.encode()` / `excel.save()` | `XLSX.write(wb)` |
| `sheet.appendRow(values)` | `XLSX.utils.sheetAddAoa(ws, [values], origin: -1)` |
| `excel.save(fileName: name)` (browser download) | `writeFile(wb, name)` (`web.dart`) |

| dart_excel | sheetjs_dart |
|---|---|
| `Workbook()`, `worksheets[0]`, `worksheets.addWithName(name)` | `XLSX.utils.bookNew(ws, name)`, `bookAppendSheet(wb, ws2, name2)` |
| `getRangeByIndex(r, c).setText(s)` / `setNumber(n)` / `setDateTime(d)` | `ws.setCellAt(r - 1, c - 1, Cell.string(s))` / `Cell.number(n)` / `Cell.date(d)` |
| `importList(values, r, c, false)` | `XLSX.utils.sheetAddAoa(ws, [values], origin: 'B3')` |
| `cellStyle.bold = true`, `numberFormat = '#,##0.00'` | `ws.setStyle('A1:D1', const CellStyle(font: CellFont(bold: true)))`, `CellStyle(numFmt: '#,##0.00')` |
| `getRangeByName('A1:D1').merge()` | `ws.merge('A1:D1')` |
| `getRangeByIndex(…).autoFitColumns()` | `ws.autoFitColumns()` |
| `saveAsStream()` | `XLSX.write(wb)` |

| limitless_ui `LiteXlsx` | sheetjs_dart |
|---|---|
| `LiteXlsx.create({'sheets': [{'name': name, 'data': rows}]})` | `XLSX.write(XLSX.utils.bookNew(XLSX.utils.aoaToSheet(rows), name))` |

A sheet name built from user data (a report title, say) can be made valid with `XLSX.utils.sanitizeSheetName(title)`: Excel rejects `\ / ? * [ ] :` and names longer than 31 characters.

### Editing an ODS file and keeping everything else intact

`XLSX.read` + `XLSX.write` rebuilds the file and keeps only what the SheetJS model represents. `OdsDocument` works differently: it edits `content.xml` and preserves everything else, including styles, columns, images, settings, macros and every ZIP entry that did not change (copied byte for byte, without recompressing).

```dart
import 'package:sheetjs_dart/io.dart';

void main() {
  final doc = openOds('workbook.ods');
  final s = doc.sheet('Data')!;

  print(s.getValue('A2'));                     // String, num, bool, DateTime, Duration
  s.setValue('A2', 'DONE');                    // keeps the cell style
  s.setValue('D2', DateTime.utc(2024, 3, 15)); // date, displayed with the style's format
  s.setFormula('M2', 'B2*2', cachedValue: 10); // A1-style formula
  s.setComment('A2', 'reviewed', author: 'Team');
  s.setHyperlink('B2', 'https://example.com');
  s.appendRow(['new', 'row', 3]);
  s.insertRows(10, 2);
  s.deleteRows(20, 1);
  s.merge('A30:C31');                          // covered cells keep their content

  final summary = doc.addSheet('Summary');
  summary.addRows([['Total', 123]]);
  doc.sheet('Contacts')!.name = 'Phones';

  saveOds(doc, 'workbook-edited.ods');
}
```

Repeated rows and columns (`table:number-rows-repeated`, common in LibreOffice files with over a million empty rows) are never expanded. An edit splits only the run it touches.

### Styles and sheet features (XLSX)

SheetJS Community Edition does not write cell styles and reads only the fill. This port reads and writes the full style, plus the sheet features that spreadsheet exports usually need. They are written to XLSX; reading them back needs `ReadOptions(cellStyles: true)` for the cell styles, while the sheet features are always read.

```dart
import 'package:sheetjs_dart/io.dart';

void main() {
  const header = CellStyle(
    font: CellFont(bold: true, color: SheetColor.white),
    fill: CellFill.solid(SheetColor.blue),
    border: CellBorder.all(BorderSide(BorderStyle.thin)),
    alignment: CellAlignment(horizontal: HorizontalAlign.center, wrapText: true),
  );
  final ws = XLSX.utils.aoaToSheet([
    ['Name', 'Amount', 'Date', 'Status'],
    ['Alpha', 10, DateTime.utc(2024, 1, 2), 'open'],
    ['Beta', 20.5, DateTime.utc(2024, 1, 3), 'closed'],
  ]);
  ws.setStyle('A1:D1', header);                         // creates empty cells where needed
  ws['B4'] = Cell.formula('SUM(B2:B3)', 30.5)
    ..style = const CellStyle(numFmt: '#,##0.00', font: CellFont(bold: true));
  ws.merge('A5:D5');
  ws.freeze(rows: 1);                                   // frozen header row
  ws.autoFitColumns();                                  // widths from the content
  ws.tabColor = SheetColor('#C00000');
  ws.dataValidations.add(DataValidation.list('D2:D100', items: ['open', 'closed']));
  ws.conditionalFormats.add(ConditionalFormat.range('B2:B3', [
    CfRule.cellIs(CompareOperator.greaterThan, '15',
        const CellStyle(font: CellFont(color: SheetColor.red))),
    CfRule.dataBar(SheetColor('638EC6')),
  ]));
  ws.tables.add(SheetTable.range('A1:D3', name: 'Orders'));
  ws.pageSetup = PageSetup(orientation: PageOrientation.landscape, paperSize: PageSetup.a4,
      fitToWidth: 1, fitToHeight: 0, footer: '&CPage &P of &N');
  ws.printTitleRows = (0, 0);
  // ws.images.add(SheetImage.at('F2', pngBytes, width: 120));
  // ws.protection = SheetProtection(password: 'secret', sort: true);
  writeFile(XLSX.utils.bookNew(ws, 'Report'), 'report.xlsx');

  final back = readFile('report.xlsx', const ReadOptions(cellStyles: true));
  print(back.sheets['Report']!['A1']!.style); // CellStyle(CellFont(... bold ...), ...)
}
```

| Feature | API |
|---|---|
| Font, fill, border, alignment, rotation, wrap, number format, locked/hidden | `CellStyle`, `CellFont`, `CellFill`, `CellBorder`, `CellAlignment`; `cell.style` (= `cell.s`), `ws.setStyle(range, style)` |
| Colors | `SheetColor('#RRGGBB')`, `SheetColor.theme(4, tint: -0.25)`, `SheetColor.indexed(10)` |
| Column widths, row heights, hidden, outline level | `ws.setColumnWidth`, `ws.setRowHeight`, `ws.column(c)`, `ws.row(r)`, `ws.autoFitColumns()`, `ws.defaultColWidth`, `ws.defaultRowHeight` |
| Merges | `ws.merge('A1:C1')`, `ws.unmerge('A1')`, `ws.merges` |
| Frozen panes, gridlines, headers, zoom, right-to-left | `ws.freeze(rows:, cols:)`, `ws.view` (`SheetView`) |
| Tab color | `ws.tabColor` |
| Sheet protection | `ws.protection` (`SheetProtection`; flags mean "allowed"; Excel's legacy password hash) |
| Data validation | `ws.dataValidations` (`DataValidation.list`, `.between`, `.custom`, or any type/operator) |
| Conditional formatting | `ws.conditionalFormats` (`CfRule.cellIs`, `.expression`, `.containsText`, `.duplicateValues`, `.top`, `.colorScale`, `.dataBar`) |
| Page setup, header/footer, print area, print titles | `ws.pageSetup` (`PageSetup`), `ws.printArea`, `ws.printTitleRows`, `ws.printTitleCols` |
| Images (PNG, JPEG, GIF, BMP) | `ws.images` (`SheetImage`) |
| Tables (ListObjects) | `ws.tables` (`SheetTable`) |
| Insert/delete rows and columns | `ws.insertRows`, `ws.deleteRows`, `ws.insertColumns`, `ws.deleteColumns`; they move cells, merges, ranges, images and tables and adjust the formula references of the sheet |

Styles are deduplicated when writing: thousands of cells sharing a style (or equal styles) produce a single `xf`, and cells read from a file share one `CellStyle` per `xf`. Empty cells that carry only a style are kept when reading with `sheetStubs: true`, as in SheetJS. Generated files were checked in Microsoft Excel (opened without repairs, and the features read back via COM) and in openpyxl.

Not supported: charts, pivot tables, sparklines, rich text runs inside a cell, and styles in the ODS/FODS writer (the ODS editor `OdsDocument` keeps the existing styles).

### Command line

```sh
dart run sheetjs_dart:sheetjs input.ods                     # first sheet as CSV on stdout
dart run sheetjs_dart:sheetjs input.ods --sheet Products    # a specific sheet
dart run sheetjs_dart:sheetjs input.ods output.xlsx         # convert (format from the extension)
dart run sheetjs_dart:sheetjs input.xlsx output.json        # sheet_to_json
```

## SheetJS API mapping

| SheetJS (JS) | sheetjs_dart |
|---|---|
| `XLSX.read(data, opts)` | `XLSX.read(bytesOrString, ReadOptions(...))` |
| `XLSX.readFile(path)` | `readFile(path)` (`io.dart`) |
| `XLSX.write(wb, {bookType, type:'buffer'})` | `XLSX.write(wb, WriteOptions(bookType: BookType.ods))` → `Uint8List` |
| `XLSX.writeFile(wb, path)` | `writeFile(wb, path)` (`io.dart` writes the file, `web.dart` downloads it) |
| `wb.SheetNames` / `wb.Sheets[n]` | `wb.sheetNames` / `wb.sheets[n]` |
| `wb.Workbook.Names` / `.Sheets[i].Hidden` | `wb.workbook.names` / `wb.workbook.sheets[i].hidden` |
| `ws['!ref']`, `ws['!merges']`, `ws['!cols']`, `ws['!rows']` | `ws.refString` / `ws.ref`, `ws.merges`, `ws.cols`, `ws.rows` |
| `ws['!data'][r][c]` / `ws['A1']` | `ws.cellAt(r, c)` / `ws['A1']` |
| `cell.t` (`'b' 'n' 's' 'd' 'e' 'z'`) | `cell.t` (`CellType.b` …; `cell.t.code` returns the letter) |
| `cell.v`, `w`, `f`, `F`, `z`, `l`, `c` | same names |
| `utils.encode_cell` / `decode_range` … | `encodeCell`, `decodeRange` … (also on `XLSX.utils`) |
| `utils.book_new` / `book_append_sheet` | `bookNew` / `bookAppendSheet` |
| `utils.aoa_to_sheet` / `sheet_add_aoa` | `aoaToSheet` / `sheetAddAoa` |
| `utils.json_to_sheet` / `sheet_add_json` | `jsonToSheet` / `sheetAddJson` |
| `utils.sheet_to_json` | `sheetToJson` (plus the typed `sheetToRows` and `sheetToMaps`) |
| `utils.sheet_to_csv` / `sheet_to_txt` / `sheet_to_html` / `sheet_to_formulae` | `sheetToCsv` / `sheetToTxt` / `sheetToHtml` / `sheetToFormulae` |
| `utils.format_cell` | `formatCell` |
| `utils.cell_set_number_format` / `cell_set_hyperlink` / `cell_add_comment` / `sheet_set_array_formula` | `cellSetNumberFormat` / `cellSetHyperlink` / `cellAddComment` / `sheetSetArrayFormula` |
| `XLSX.SSF.format(fmt, v)` | `SSF.format(fmt, v)` |
| options `cellDates`, `cellNF`, `cellText`, `cellFormula`, `cellStyles`, `sheetRows`, `sheets`, `dateNF`, `raw`, `FS` | `ReadOptions(cellDates: …, cellNF: …, …, fs: …)` |
| `cell.s` (SheetJS Pro / xlsx-js-style) | `cell.s` / `cell.style` (`CellStyle`) |
| `ws['!protect']`, `ws['!autofilter']`, `ws['!margins']` | `ws.protection`, `ws.autofilter`, `ws.margins` |
| options `bookType`, `compression`, `bookSST`, `FS`, `RS` | `WriteOptions(bookType: …, compression: …, bookSST: …, fs: …, rs: …)` |

Dates: a `DateTime` is treated as UTC wall-clock time (`DateTime.utc`), the equivalent of running SheetJS with `TZ=UTC`. `datenum` and `numdate` follow SheetJS, including the 1900 leap-year bug and the 1904 date system.

## Differences from SheetJS

The port reproduces the original's behavior, with the following deliberate exceptions. Each one is a case where SheetJS 0.20.3 produces an incorrect result:

1. **ODS formulas with whole-column references or `$Sheet` references.** `of:=COUNTIF([.L:.L];[$Products.A5])` becomes `COUNTIF(L:L,Products!A5)`. SheetJS leaves `COUNTIF([.L:.L],[Products.A5])`, which Excel rejects. The port uses a tokenizer that respects quoted strings; SheetJS also replaces `;` with `,` inside them (`" ; "` becomes `" , "`).
2. **ODS defined names.** `$Orders.$A$6:.$M$4613` becomes `Orders!$A$6:$M$4613`. SheetJS drops the `$` before `:` and produces `$A6`.
3. **`number:textual="false"`.** The port reads the attribute as a boolean. SheetJS treats it as true, so an `mm` month turns into `mmmm` when re-reading an ODS file that SheetJS itself wrote.
4. **CSV bytes without a BOM.** The port decodes them as UTF-8 (falling back to cp1252 when the bytes are not valid UTF-8). SheetJS treats them as latin1 (`Â»` instead of `»`).
5. **ODS cell with `office:string-value` and no `text:p`.** The port keeps it as a text cell instead of turning it into a stub.
6. **Merged empty cells in ODS.** LibreOffice writes the anchor as a self-closing element (`<table:table-cell table:number-columns-spanned="3" …/>`). SheetJS ignores that merge; the port reads it.
7. **ODS array formulas.** SheetJS does not reset its list of array ranges between sheets, so a cell without a formula at the same position in a later sheet inherits the `F` range. The port resets the list for every sheet.
8. **XLSX dimension smaller than the cells.** When `<dimension ref>` is a range that does not cover every cell read, the port widens `ref` to include them; SheetJS keeps the declared range, so `sheet_to_json` misses the cells outside it. (A single-cell dimension such as the `ref="A1"` that the `excel` package always writes is ignored by both, and the range comes from the cells.)
9. **XLSX formula without a cached value** (`<c><f>A1*2</f></c>`, as written by the `excel` and `dart_excel` packages). The port keeps the cell with its formula (`t: 'z'`); SheetJS drops the cell unless `sheetStubs` is set.
10. **Writing text that contains `_xHHHH_`.** The port writes `_x005F_` before each such sequence (as Excel does), so the text reads back unchanged in Excel, SheetJS and the port; SheetJS writes it verbatim, and `_x0041_` reads back as `A`.
11. **Date and time helpers.**
   - `numdate(v)` with `60 <= v < 61` (the fictitious 1900-02-29) returns 1900-03-01 plus the fraction. JavaScript returns the number itself, but in Dart the return type must be `DateTime`.
   - `parseIsoDuration` returns `null` where JavaScript throws.
   - `parseIsoDate` accepts only the SheetJS patterns and ISO 8601 with `Z` or `±HH:MM`. It does not accept the free-form strings that V8's `Date.parse` understands.

Number formatting (`SSF`) matches `xlsx.full.min.js` 0.20.3 exactly in 377,713 test cases and in another 5.5 million randomized cases. That includes rounding without sign handling: `SSF.format('0.00', -0.125)` returns `-0.12`.

With `cellStyles: true`, `cell.s` holds the complete style (`CellStyle`) instead of the fill-only object of SheetJS CE.

Not ported: binary formats (XLS/BIFF, XLSB, Numbers, Lotus, etc.), charts, pivot tables and VBA (in XLSX).

## Performance

Sample `test/fixtures/amostra.ods` (synthetic data, see below): 0.8 MB compressed with a 14 MB `content.xml`, 5 sheets and about 86,000 cells, each sheet declared with 1,048,576 rows (the empty ones as repeated rows). Best of 5 runs, Windows 11, Dart 3.6 AOT and Node 22:

| Operation | sheetjs_dart (AOT) | SheetJS 0.20.3 (Node 22) |
|---|---:|---:|
| read ODS | 581 ms | 2251 ms |
| write XLSX | 119 ms | 219 ms |
| read XLSX | 155 ms | 471 ms |
| write ODS | 296 ms | 397 ms |
| read the written ODS | 428 ms | 1946 ms |
| `sheetToJson` (5 sheets) | 19 ms | 60 ms |
| `sheetToCsv` (5 sheets) | 12 ms | 41 ms |
| `OdsDocument.open` | 389 ms | n/a |
| `OdsDocument`: edit 1 cell and save | 244 ms | n/a |

JIT (`dart run`) timings are similar. To reproduce: `dart run tool/bench.dart`, or `dart compile exe tool/bench.dart`.

Compared with other Dart XLSX libraries (AOT, best of 3, same machine). Reading: two real 2.3 MB workbooks with about 90,000 rows (17–19 MB of sheet XML), first sheet into rows. Writing: a styled report with 14 columns (title, colored header, dates with `dd/mm/yyyy`, frozen header, autofilter):

| Operation | sheetjs_dart | table_parser 1.0 / spreadsheet_decoder | dart_excel | excel 4.0.6 |
|---|---:|---:|---:|---:|
| read 90,000 rows | 0.5 s, 220–280 MB | 2.3–2.8 s, 600–660 MB | n/a | 5.2–6.4 s, 670–780 MB |
| write 16,000 rows | 0.3 s | n/a | 1.7 s | 4.2 s |
| write 16,000 rows with column auto-fit | 0.3 s | n/a | 5.1 s | n/a |
| write 90,000 rows | 2.2 s, 480 MB | n/a | 10 s, 2.2 GB | 23 s, 2.9 GB |

Compiled to JavaScript (dart2js, Node 22) the port reads the first workbook in about 0.7 s, 1.7 times the AOT time.

What makes it fast:
- single-pass XML scanning, with no DOM and no RegExp;
- a dense cell model;
- repeated rows kept compact;
- table-driven inflate;
- worksheet rows written straight to UTF-8 bytes, escaping in the same pass;
- raw copying of unchanged ZIP entries;
- a cache of compiled number formats.

## Tests

The tests do not use `package:test`, to keep zero dependencies. Each file runs on its own:

```sh
dart run test/compat_test.dart     # parsing identical to SheetJS (references in test/fixtures/ref)
dart run test/ods_edit_test.dart   # ODS editing
dart run test/utils_test.dart      # utils and round trips through every format
dart run test/xlsx_features_test.dart  # XLSX styles, view, validation, conditional formatting, images, tables...
dart run test/generators_test.dart # files written by excel, excel_community, dart_excel and LiteXlsx
dart run test/ssf_test.dart        # number formatting against the SheetJS SSF
dart run test/zip_test.dart        # inflate/deflate/zip
```

### Fixtures

Every test spreadsheet is synthetic and generated by code:

- `tool/gen_amostra.dart` generates `test/fixtures/amostra.ods` and `test/fixtures/dados.csv`. It is deterministic, and CI checks that the committed files match the generator. The sample reproduces what LibreOffice writes in practice: repeated rows and columns, date/time/currency/percentage/text styles, conditional number formats, merges (including empty ones), formulas, errors, list validation, defined names, autofilter, comments, hyperlinks, an image, a hidden sheet and the whitespace cases of `text:p`.
- `tool/gen_fixtures.sh` runs the generator and the original SheetJS to create `test/fixtures/amostra_sheetjs.{ods,fods,xlsx}` and the references in `test/fixtures/ref/` (not committed):

```sh
curl -sSfLO https://cdn.sheetjs.com/xlsx-0.20.3/xlsx-0.20.3.tgz && tar xzf xlsx-0.20.3.tgz
SHEETJS_LIB=$PWD/package/dist/xlsx.full.min.js sh tool/gen_fixtures.sh
```

- `test/fixtures/generators/` holds small XLSX files written by other Dart libraries, with the same fictitious content; its README says how they were made.

With `SHEETJS_LIB` set, `utils_test` also checks that SheetJS reads the XLSX, ODS and FODS files written by the port. `tool/web_smoke.dart` runs the essentials compiled with dart2js on Node, including `web.dart` (download and `readBlob`), with the stand-in `document` of `tool/web_smoke_node.js`:

```sh
dart compile js -O2 -o build/web_smoke.js tool/web_smoke.dart
node tool/web_smoke_node.js build/web_smoke.js
```

### CI

`.github/workflows/ci.yml` runs on Linux (Dart stable and 3.6.2) and Windows:
- static analysis with `--fatal-infos`;
- fixture and reference generation with the official SheetJS 0.20.3 (hash-checked);
- every test;
- the web smoke test;
- the CLI and the example compiled AOT;
- the benchmark, published to the run summary.

## License and attribution

This package is a derivative work of SheetJS Community Edition, © SheetJS LLC, distributed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). The code was translated to Dart and restructured (RegExp-free parsers, a custom ZIP implementation, the ODS editor). Function names and the data model follow the original.
