// Reads XLSX files written by other Dart libraries (test/fixtures/generators,
// described in its README): the files that users of those libraries send
// back to an import screen.
//
// Usage: dart run test/generators_test.dart
import 'dart:io';

import 'package:sheetjs_dart/sheetjs_dart.dart';

import 'harness.dart';

const _dir = 'test/fixtures/generators';

const _titles = ['Nome', 'Codigo', 'Inteiro', 'Decimal', 'Data', 'DataHora', 'Ativo', 'Formula', 'Moeda'];

WorkBook _read(String name, [ReadOptions opts = const ReadOptions(cellDates: true, cellStyles: true)]) =>
    XLSX.read(File('$_dir/$name').readAsBytesSync(), opts);

Future<void> main() async {
  // Same content in every file: a merged title in A1:D1 (except LiteXlsx),
  // the header, one row with each type and a row with gaps; text "outra aba"
  // in B2 of a second sheet.
  for (final (file, titleRow) in const [
    ('excel_4_0_6.xlsx', 2),
    ('excel_community.xlsx', 2),
    ('dart_excel.xlsx', 2),
    ('lite_xlsx.xlsx', 0),
  ]) {
    group(file, () {
      test('sheets, header and row values', () {
        final wb = _read(file);
        expect(wb.sheetNames, ['Dados', 'Segunda']);
        expect(wb.sheets['Segunda']!['B2']!.v, 'outra aba');
        final rows = XLSX.utils.sheetToRows(wb.sheets['Dados']);
        expect(rows[titleRow], _titles);
        final r = rows[titleRow + 1];
        expect(r[0], 'Ação & <teste> "aspas"');
        expect(r[1], '01234'); // text keeps the leading zero
        expect(r[2], 98765432100);
        expect(r[3], 12.5);
        expect(r[4], DateTime.utc(2015, 3, 5));
        final dt = r[5] as DateTime;
        // LiteXlsx writes the serial with 6 decimals (about 0.1 s)
        expect(dt.difference(DateTime.utc(2020, 12, 1, 13, 45)).inMilliseconds.abs() < 100, true);
        expect(r[8], 1234.56);
        final gaps = rows[titleRow + 2];
        expect(gaps.first, 'Sem meio');
        expect(gaps.sublist(1, 8).every((v) => v == null), true);
        expect(gaps[8], -0.5);
      });

      test('cell types and formats', () {
        final ws = _read(file, const ReadOptions(cellDates: true, cellNF: true)).sheets['Dados']!;
        Cell at(int c) => ws.cellAt(titleRow + 1, c)!;
        expect(at(0).t, CellType.s);
        expect(at(1).t, CellType.s);
        expect(at(2).t, CellType.n);
        expect(at(4).t, CellType.d);
        expect(SSF.isDate(at(4).z!), true);
        if (file != 'lite_xlsx.xlsx') {
          expect(at(4).w, '05/03/2015'); // dd/mm/yyyy
          expect(at(8).z, '#,##0.00');
          expect(at(8).w, '1,234.56');
        }
        if (file != 'dart_excel.xlsx') expect(at(6).v, true); // dart_excel test wrote "TRUE" as text
        if (file != 'lite_xlsx.xlsx') expect(at(7).f, 'C4*2'); // formula without a cached value
      });

      if (titleRow == 2) {
        test('merge and styles', () {
          final ws = _read(file).sheets['Dados']!;
          expect(ws.merges.map(encodeRange).toList(), ['A1:D1']);
          expect(ws['A1']!.v, 'Titulo mesclado');
          expect(ws['A1']!.style!.font!.bold, true);
          expect(ws['A3']!.style!.font!.bold, true);
          if (file != 'dart_excel.xlsx') {
            final title = ws['A1']!.style!;
            expect(title.font!.size, 14.0);
            expect(title.font!.color, SheetColor('#FFFFFF'));
            expect(title.fill!.fgColor, SheetColor('#1F4E79'));
            expect(title.alignment!.horizontal, HorizontalAlign.center);
            final head = ws['A3']!.style!;
            expect(head.fill!.fgColor, SheetColor('#E9ECEF'));
            expect(head.border!.bottom!.style, BorderStyle.thin);
            expect(head.border!.bottom!.color, SheetColor('#999999'));
            expect(ws['I4']!.style!.font!.bold, true);
            expect(ws.cols![0]!.width, 30.0);
            expect(ws.rows![0]!.hpt, 28.0);
          } else {
            expect(ws.cols!.length, 9); // autoFitColumns of dart_excel
          }
        });
      }

      test('rewritten by the port, the values are kept', () {
        final wb = _read(file);
        final again = XLSX.read(XLSX.write(wb), const ReadOptions(cellDates: true));
        expect(XLSX.utils.sheetToRows(again.sheets['Dados']), XLSX.utils.sheetToRows(wb.sheets['Dados']));
        expect(again.sheets['Dados']!.merges.length, wb.sheets['Dados']!.merges.length);
      });
    });
  }

  group('helpers', () {
    test('BookType.mimeType and bookTypeFromPath', () {
      expect(BookType.xlsx.mimeType, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      expect(BookType.ods.mimeType, 'application/vnd.oasis.opendocument.spreadsheet');
      expect(BookType.csv.mimeType, 'text/csv');
      expect(bookTypeFromPath('Relatório Final.XLSX'), BookType.xlsx);
      expect(bookTypeFromPath('dados.tsv'), BookType.txt);
      expect(bookTypeFromPath('c:/pasta.v2/arquivo'), BookType.xlsx);
      expect(bookTypeFromPath(r'c:\pasta.v2\a.ods'), BookType.ods);
    });

    test('sanitizeSheetName', () {
      const u = SheetUtils();
      expect(u.sanitizeSheetName('Relatório: 2024/01 [final]?'), 'Relatório  2024 01  final');
      expect(u.sanitizeSheetName("'citado'"), 'citado');
      expect(u.sanitizeSheetName('   '), 'Sheet1');
      expect(u.sanitizeSheetName('History', fallback: 'Dados'), 'Dados');
      expect(u.sanitizeSheetName('a/b', replacement: '-'), 'a-b');
      final long = u.sanitizeSheetName('Processos por Setor do Primeiro Trâmite');
      expect(long, 'Processos por Setor do Primeiro');
      expect(long.length <= 31, true);
      expect(u.sanitizeSheetName('${'x' * 30}😀').length, 30); // no half surrogate pair
      for (final n in ['Relatório: 2024/01 [final]?', "'x'", '*', 'a' * 40]) {
        u.checkSheetName(u.sanitizeSheetName(n)); // does not throw
      }
    });
  });

  await runTests();
}
