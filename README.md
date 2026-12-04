# sheetjs_dart

[![CI](https://github.com/insinfo/sheetjs_dart/actions/workflows/ci.yml/badge.svg)](https://github.com/insinfo/sheetjs_dart/actions/workflows/ci.yml)

A pure Dart port of [SheetJS](https://git.sheetjs.com/sheetjs/sheetjs) 0.20.3 (Community Edition) for reading and writing spreadsheets. It also includes an ODS editor that modifies a file in place instead of rebuilding it.

- **Zero dependencies.** `pubspec.yaml` declares no packages. ZIP (inflate/deflate), CRC-32, the XML layer and number formatting (SSF) are implemented here.
- **Runs on every Dart platform** (VM, AOT, Flutter and the web). Only `lib/io.dart` uses `dart:io`.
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

## Usage

```dart
import 'package:sheetjs_dart/io.dart'; // readFile/writeFile; on the web use package:sheetjs_dart/sheetjs_dart.dart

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

On the web (or anywhere without `dart:io`), use `XLSX.read(bytes)` and `XLSX.write(wb, WriteOptions(...))`, which take and return `Uint8List`.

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
| `XLSX.writeFile(wb, path)` | `writeFile(wb, path)` (`io.dart`) |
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
8. **Date and time helpers.**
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
| write XLSX | 166 ms | 219 ms |
| read XLSX | 182 ms | 471 ms |
| write ODS | 296 ms | 397 ms |
| read the written ODS | 428 ms | 1946 ms |
| `sheetToJson` (5 sheets) | 19 ms | 60 ms |
| `sheetToCsv` (5 sheets) | 12 ms | 41 ms |
| `OdsDocument.open` | 389 ms | n/a |
| `OdsDocument`: edit 1 cell and save | 244 ms | n/a |

JIT (`dart run`) timings are similar. To reproduce: `dart run tool/bench.dart`, or `dart compile exe tool/bench.dart`.

What makes it fast:
- single-pass XML scanning, with no DOM and no RegExp;
- a dense cell model;
- repeated rows kept compact;
- table-driven inflate;
- raw copying of unchanged ZIP entries;
- a cache of compiled number formats.

## Tests

The tests do not use `package:test`, to keep zero dependencies. Each file runs on its own:

```sh
dart run test/compat_test.dart     # parsing identical to SheetJS (references in test/fixtures/ref)
dart run test/ods_edit_test.dart   # ODS editing
dart run test/utils_test.dart      # utils and round trips through every format
dart run test/xlsx_features_test.dart  # XLSX styles, view, validation, conditional formatting, images, tables...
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

With `SHEETJS_LIB` set, `utils_test` also checks that SheetJS reads the XLSX, ODS and FODS files written by the port. `tool/web_smoke.dart` runs the essentials compiled with dart2js on Node.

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
