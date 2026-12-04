# XLSX files written by other Dart libraries

Read by `test/generators_test.dart`. Every file has the same fictitious
content: a sheet `Dados` with a merged, styled title in `A1:D1` (except the
LiteXlsx file, which has no merges or styles), a header row, one row with
each value type (text with `& < > "`, text with a leading zero, a large
integer, a decimal, a date with `dd/mm/yyyy`, a date-time, a boolean, a
formula with no cached value and a currency value with `#,##0.00`), a row
with gaps, and a second sheet `Segunda` with text in `B2`.

| File | Written by |
|---|---|
| `excel_4_0_6.xlsx` | [excel](https://pub.dev/packages/excel) 4.0.6 (`Excel.createExcel`, `updateCell`, `CellStyle`, `merge`, `setColumnWidth`, `setRowHeight`) |
| `excel_community.xlsx` | [excel_community](https://github.com/decksplayer/excel_community) 2.6.2, same calls |
| `dart_excel.xlsx` | [dart_excel](https://github.com/insinfo/dart_excel) 1.0.0 (`Workbook`, `getRangeByIndex`, `setText`/`setNumber`/`setDateTime`/`setFormula`, `numberFormat`, `merge`, `autoFitColumns`); its boolean cell was written with `setText('TRUE')` |
| `lite_xlsx.xlsx` | `LiteXlsx.create` of [limitless_ui](https://github.com/insinfo/limitless_ui) (rows of plain values; it writes date-times with 6 decimals, about 0.1 s) |
