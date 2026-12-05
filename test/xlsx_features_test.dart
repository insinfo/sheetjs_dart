// Tests of the XLSX features beyond SheetJS Community Edition: cell styles,
// sheet view, protection, data validation, conditional formatting, page
// setup, images, tables, and row/column insertion and deletion.
// Usage: dart run test/xlsx_features_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sheetjs_dart/sheetjs_dart.dart';
import 'package:sheetjs_dart/src/zip/zip.dart';

import 'harness.dart';

/// 1x1 PNG.
final Uint8List png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

const header = CellStyle(
  font: CellFont(bold: true, color: SheetColor.white, size: 12, name: 'Arial'),
  fill: CellFill.solid(SheetColor.blue),
  border: CellBorder.all(BorderSide(BorderStyle.thin, SheetColor.black)),
  alignment: CellAlignment(horizontal: HorizontalAlign.center, vertical: VerticalAlign.center, wrapText: true),
);

const money = CellStyle(numFmt: '#,##0.00', font: CellFont(italic: true, underline: Underline.doubleLine));

WorkBook sample() {
  final ws = XLSX.utils.aoaToSheet([
    ['Name', 'Amount', 'Date'],
    ['a', 10, DateTime.utc(2024, 1, 2)],
    ['b', 20.5, DateTime.utc(2024, 1, 3)],
    ['c', 30, DateTime.utc(2024, 1, 4)],
  ]);
  ws.setStyle('A1:C1', header);
  for (var r = 1; r <= 3; r++) {
    ws.cellAt(r, 1)!.style = money;
  }
  ws['D5'] = Cell.formula('SUM(B2:B4)', 60.5)..style = const CellStyle(font: CellFont(bold: true));
  ws['E1'] = Cell.blank(style: const CellStyle(fill: CellFill.solid(SheetColor.yellow), locked: false));
  return XLSX.utils.bookNew(ws, 'Data');
}

String part(Uint8List xlsx, String name) => ZipArchive.decode(xlsx).find(name)!.text;

WorkSheet roundTrip(WorkBook wb, [String sheet = 'Data']) =>
    XLSX.read(XLSX.write(wb), const ReadOptions(cellStyles: true)).sheets[sheet]!;

void main() async {
  group('cell styles', () {
    test('write and read back font, fill, border, alignment, format and protection', () {
      final ws = roundTrip(sample());
      final a1 = ws['A1']!.style!;
      expect(a1.font!.bold, true);
      expect(a1.font!.size, 12.0);
      expect(a1.font!.name, 'Arial');
      expect(a1.font!.color, SheetColor.white);
      expect(a1.fill, const CellFill.solid(SheetColor.blue));
      expect(a1.border!.left, const BorderSide(BorderStyle.thin, SheetColor.black));
      expect(a1.border!.bottom!.style, BorderStyle.thin);
      expect(a1.alignment, header.alignment);
      expect(identical(ws['B1']!.style, a1), true, reason: 'cells with the same xf share the style');
      final b2 = ws['B2']!;
      expect(b2.style!.numFmt, '#,##0.00');
      expect(b2.style!.font!.italic, true);
      expect(b2.style!.font!.underline, Underline.doubleLine);
      expect(b2.w, '10.00');
      expect(ws['D5']!.style!.font!.bold, true);
      expect(ws['C2']!.style!.numFmt, 'm/d/yy');
      expect(ws['A2']!.style, null);
      final e1 = XLSX.read(XLSX.write(sample()), const ReadOptions(cellStyles: true, sheetStubs: true))
          .sheets['Data']!['E1']!;
      expect(e1.style!.locked, false);
      expect(e1.style!.fill!.fgColor, SheetColor.yellow);
    });

    test('identical styles are written once', () {
      final ws = WorkSheet();
      for (var r = 0; r < 1000; r++) {
        // new (equal) objects on every row
        ws.setCellAt(r, 0, Cell.string('x$r', style: const CellStyle(font: CellFont(bold: true)).copyWith()));
        ws.setCellAt(r, 1, Cell.number(r, style: const CellStyle(fill: CellFill.solid(SheetColor.red))));
      }
      final styles = part(XLSX.write(XLSX.utils.bookNew(ws, 'S')), 'xl/styles.xml');
      expectTrue(styles.contains('<cellXfs count="3">'), styles);
      expectTrue(styles.contains('<fonts count="2">'), styles);
      expectTrue(styles.contains('<fills count="3">'), styles);
    });

    test('without cellStyles the style is not read', () {
      final wb = XLSX.read(XLSX.write(sample()));
      expect(wb.sheets['Data']!['A1']!.s, null);
    });

    test('theme and indexed colors are kept', () {
      final ws = XLSX.utils.aoaToSheet([
        ['t']
      ]);
      ws['A1']!.style = const CellStyle(
          font: CellFont(color: SheetColor.theme(4, tint: -0.25)),
          fill: CellFill(pattern: FillPattern.darkGrid, fgColor: SheetColor.indexed(10), bgColor: SheetColor.theme(0)));
      final st = roundTrip(XLSX.utils.bookNew(ws, 'Data'))['A1']!.style!;
      expect(st.font!.color, const SheetColor.theme(4, tint: -0.25));
      expect(st.fill!.pattern, FillPattern.darkGrid);
      expect(st.fill!.fgColor, const SheetColor.indexed(10));
      expect(st.fill!.bgColor, const SheetColor.theme(0));
    });

    test('SheetColor parses hex forms', () {
      expect(SheetColor('#1f4e79').argb, 'FF1F4E79');
      expect(SheetColor('f00').argb, 'FFFF0000');
      expect(SheetColor('80112233').argb, '80112233');
      expect(SheetColor.fromRgb(255, 128, 0).css, '#FF8000');
      expectThrows(() => SheetColor('xyz1'));
    });
  });

  group('sheet features', () {
    test('view, tab color, default sizes, widths and heights', () {
      final wb = sample();
      final ws = wb.sheets['Data']!;
      ws.freeze(rows: 1, cols: 1);
      ws.view!
        ..showGridLines = false
        ..zoom = 120;
      ws.tabColor = SheetColor('FF0000');
      ws.defaultColWidth = 12;
      ws.defaultRowHeight = 18;
      ws.setColumnWidth(0, 30);
      ws.setRowHeight(0, 24);
      ws.column(2).hidden = true;
      final xml = part(XLSX.write(wb), 'xl/worksheets/sheet1.xml');
      expectTrue(xml.contains('<pane xSplit="1" ySplit="1" topLeftCell="B2" activePane="bottomRight" state="frozen"/>'), xml);
      final back = roundTrip(wb);
      expect(back.view!.frozenRows, 1);
      expect(back.view!.frozenCols, 1);
      expect(back.view!.showGridLines, false);
      expect(back.view!.zoom, 120);
      expect(back.view!.activeCell, null);
      expect(back.tabColor, SheetColor('FF0000'));
      expect(back.defaultColWidth, 12.0);
      expect(back.defaultRowHeight, 18.0);
      expect(back.cols![0]!.width, 30.71);
      expect(back.cols![2]!.hidden, true);
      expect(back.rows![0]!.hpt, 24.0);
    });

    test('only rows frozen', () {
      final wb = sample();
      wb.sheets['Data']!.freeze(rows: 2);
      final xml = part(XLSX.write(wb), 'xl/worksheets/sheet1.xml');
      expectTrue(xml.contains('<pane ySplit="2" topLeftCell="A3" activePane="bottomLeft" state="frozen"/>'), xml);
      expect(roundTrip(wb).view!.frozenCols, 0);
    });

    test('protection with the legacy password hash', () {
      expect(SheetProtection.legacyHash('password'), '83AF');
      final wb = sample();
      wb.sheets['Data']!.protection = SheetProtection(password: 'password', formatColumns: true, sort: true);
      final xml = part(XLSX.write(wb), 'xl/worksheets/sheet1.xml');
      expectTrue(xml.contains('<sheetProtection password="83AF" sheet="1" objects="1" scenarios="1" '
          'formatColumns="0" sort="0"/>'), xml);
      // must come right after sheetData
      expectTrue(xml.indexOf('<sheetProtection') == xml.indexOf('</sheetData>') + 12, 'element order');
      final p = roundTrip(wb).protection!;
      expect(p.passwordHash, '83AF');
      expect(p.formatColumns, true);
      expect(p.sort, true);
      expect(p.formatCells, false);
      expect(p.editObjects, false);
      expect(p.selectLockedCells, true);
      // re-writing without knowing the password keeps the hash
      final again = XLSX.utils.bookNew(roundTrip(wb), 'Data');
      expectTrue(part(XLSX.write(again), 'xl/worksheets/sheet1.xml').contains('password="83AF"'));
    });

    test('data validation', () {
      final wb = sample();
      final ws = wb.sheets['Data']!;
      ws.dataValidations
        ..add(DataValidation.list('A2:A100', items: ['a', 'b', 'c "q"'], prompt: 'Pick one'))
        ..add(DataValidation.between('B2:B100', 0, 1000, error: 'Out of range'))
        ..add(DataValidation.list(r'E2:E5 G2', source: r'Lists!$A$1:$A$3')..showDropDown = false)
        ..add(DataValidation.custom('C2:C10', '=C2>DATE(2020,1,1)')..errorStyle = ValidationErrorStyle.warning);
      final back = roundTrip(wb).dataValidations;
      expect(back.length, 4);
      expect(back[0].type, ValidationType.list);
      expect(back[0].formula1, '"a,b,c ""q"""');
      expect(back[0].prompt, 'Pick one');
      expect(back[1].type, ValidationType.decimal);
      expect(back[1].operator, null); // between is the default
      expect(back[1].formula2, '1000');
      expect(back[1].error, 'Out of range');
      expect(encodeRanges(back[2].ranges), 'E2:E5 G2');
      expect(back[2].showDropDown, false);
      expect(back[2].formula1, r'Lists!$A$1:$A$3');
      expect(back[3].formula1, 'C2>DATE(2020,1,1)');
      expect(back[3].errorStyle, ValidationErrorStyle.warning);
    });

    test('conditional formatting', () {
      final wb = sample();
      final ws = wb.sheets['Data']!;
      const red = CellStyle(font: CellFont(color: SheetColor.red, bold: true), fill: CellFill.solid(SheetColor.yellow));
      ws.conditionalFormats
        ..add(ConditionalFormat.range('B2:B4', [
          CfRule.cellIs(CompareOperator.greaterThan, '15', red),
          CfRule.cellIs(CompareOperator.between, '1', red, '5'),
        ]))
        ..add(ConditionalFormat.range('A2:A4', [CfRule.containsText('b', red), CfRule.duplicateValues(red)]))
        ..add(ConditionalFormat.range('A2:C4', [CfRule.expression(r'=$B2>25', red)]))
        ..add(ConditionalFormat.range('B2:B4', [
          CfRule.colorScale([SheetColor('F8696B'), SheetColor('FFEB84'), SheetColor('63BE7B')]),
          CfRule.dataBar(SheetColor('638EC6')),
          CfRule.top(1, red, bottom: true),
        ]));
      final out = XLSX.write(wb);
      final styles = part(out, 'xl/styles.xml');
      expectTrue(styles.contains('<dxfs count="1"><dxf><font><b/><color rgb="FFFF0000"/></font>'
          '<fill><patternFill><bgColor rgb="FFFFFF00"/></patternFill></fill></dxf></dxfs>'), styles);
      final xml = part(out, 'xl/worksheets/sheet1.xml');
      expectTrue(xml.contains('<cfRule type="containsText" dxfId="0" priority="3" operator="containsText" text="b">'
          '<formula>NOT(ISERROR(SEARCH("b",A2)))</formula></cfRule>'), xml);
      final back = roundTrip(wb).conditionalFormats;
      expect(back.length, 4);
      final gt = back[0].rules[0];
      expect(gt.type, 'cellIs');
      expect(gt.operator, CompareOperator.greaterThan);
      expect(gt.formulas, ['15']);
      expect(gt.style!.font!.color, SheetColor.red);
      expect(gt.style!.font!.bold, true);
      expect(gt.style!.fill, const CellFill.solid(SheetColor.yellow));
      expect(back[0].rules[1].formulas, ['1', '5']);
      expect(back[1].rules[0].text, 'b');
      expect(back[1].rules[1].type, 'duplicateValues');
      expect(back[2].rules[0].formulas, [r'$B2>25']);
      final scale = back[3].rules[0];
      expect(scale.type, 'colorScale');
      expect(scale.cfvos.map((v) => v.type).toList(), ['min', 'percentile', 'max']);
      expect(scale.colors, [SheetColor('F8696B'), SheetColor('FFEB84'), SheetColor('63BE7B')]);
      expect(back[3].rules[1].colors, [SheetColor('638EC6')]);
      expect(back[3].rules[2].bottom, true);
      expect(back[3].rules[2].rank, 1);
      // re-writing what was read gives the same sheet XML
      final again = XLSX.read(out, const ReadOptions(cellStyles: true, sheetStubs: true));
      expect(part(XLSX.write(again), 'xl/worksheets/sheet1.xml'), xml);
    });

    test('page setup, print area and print titles', () {
      final wb = sample();
      final ws = wb.sheets['Data']!;
      ws.pageSetup = PageSetup(
        orientation: PageOrientation.landscape,
        paperSize: PageSetup.a4,
        fitToWidth: 1,
        fitToHeight: 0,
        centerHorizontally: true,
        printGridLines: true,
        header: '&CReport',
        footer: '&LPage &P of &N',
      );
      ws.printArea = decodeRange('A1:D5');
      ws.printTitleRows = (0, 0);
      ws.printTitleCols = (0, 1);
      final out = XLSX.write(wb);
      final wbXml = part(out, 'xl/workbook.xml');
      expectTrue(wbXml.contains(r'<definedName name="_xlnm.Print_Area" localSheetId="0">Data!$A$1:$D$5</definedName>'), wbXml);
      expectTrue(wbXml.contains(r'<definedName name="_xlnm.Print_Titles" localSheetId="0">Data!$A:$B,Data!$1:$1</definedName>'),
          wbXml);
      final back = XLSX.read(out, const ReadOptions(cellStyles: true));
      final p = back.sheets['Data']!.pageSetup!;
      expect(p.orientation, PageOrientation.landscape);
      expect(p.paperSize, 9);
      expect(p.fitToWidth, 1);
      expect(p.fitToHeight, 0);
      expect(p.centerHorizontally, true);
      expect(p.printGridLines, true);
      expect(p.header, '&CReport');
      expect(p.footer, '&LPage &P of &N');
      final bws = back.sheets['Data']!;
      expect(encodeRange(bws.printArea!), 'A1:D5');
      expect(bws.printTitleRows, (0, 0));
      expect(bws.printTitleCols, (0, 1));
      // the names are not duplicated when written again
      final again = part(XLSX.write(back), 'xl/workbook.xml');
      expect(RegExp('_xlnm.Print_Area').allMatches(again).length, 1);
      expect(RegExp('_xlnm.Print_Titles').allMatches(again).length, 1);
    });

    test('images', () {
      final wb = sample();
      final ws = wb.sheets['Data']!;
      ws.images.add(SheetImage.at('E2', png, width: 120, description: 'logo'));
      ws.images.add(SheetImage(png, row: 10, col: 1, offsetX: 5));
      final out = XLSX.write(wb);
      final zip = ZipArchive.decode(out);
      expectTrue(zip.find('xl/media/image1.png') != null);
      expectTrue(zip.find('xl/drawings/drawing1.xml') != null);
      expectTrue(part(out, '[Content_Types].xml').contains('<Default Extension="png" ContentType="image/png"/>'));
      final back = roundTrip(wb).images;
      expect(back.length, 2);
      expect(back[0].row, 1);
      expect(back[0].col, 4);
      expect(back[0].width, 120);
      expect(back[0].height, 120); // keeps the aspect ratio of the 1x1 image
      expect(back[0].description, 'logo');
      expect(back[0].bytes, png);
      expect(back[1].offsetX, 5);
      expect(back[1].width, 1);
      expect(imageSize(png), (1, 1));
    });

    test('tables', () {
      final wb = sample();
      final ws = wb.sheets['Data']!;
      ws.tables.add(SheetTable.range('A1:C4', name: 'Sales', style: 'TableStyleLight9'));
      final ws2 = XLSX.utils.aoaToSheet([
        ['x', 'x', null],
        [1, 2, 3],
      ]);
      ws2.tables.add(SheetTable.range('A1:C2'));
      wb.sheetNames.add('Other');
      wb.sheets['Other'] = ws2;
      final out = XLSX.write(wb);
      final t1 = part(out, 'xl/tables/table1.xml');
      expectTrue(t1.contains('name="Sales"') && t1.contains('<tableColumn id="2" name="Amount"/>'), t1);
      final t2 = part(out, 'xl/tables/table2.xml');
      expectTrue(t2.contains('<tableColumn id="2" name="x2"/><tableColumn id="3" name="Column3"/>'), t2);
      final back = roundTrip(wb).tables.single;
      expect(back.name, 'Sales');
      expect(encodeRange(back.range), 'A1:C4');
      expect(back.style, 'TableStyleLight9');
      expect(back.showRowStripes, true);
    });

    test('merge helpers and autofit', () {
      final ws = XLSX.utils.aoaToSheet([
        ['Title spanning columns', null, null],
        ['short', 'a much longer text here', 12345.678],
        ['two\nlines that are long', 'x', 1],
      ]);
      ws.merge('A1:C1');
      ws.merge('A1:B1'); // replaces the overlapping one
      expect(ws.merges.map(encodeRange).toList(), ['A1:B1']);
      ws.unmerge('B1');
      expect(ws.merges, <CellRange>[]);
      ws.merge('A1:C1');
      ws.autoFitColumns();
      expect(ws.cols![0]!.wch, 21.0); // 'lines that are long' + 2 (merged title ignored)
      expect(ws.cols![1]!.wch, 25.0);
      expect(ws.cols![2]!.wch, 11.0);
    });
  });

  group('insert and delete rows and columns', () {
    WorkSheet build() {
      final ws = XLSX.utils.aoaToSheet([
        ['h1', 'h2', 'h3'],
        [1, 2, 3],
        [4, 5, 6],
        [7, 8, 9],
      ]);
      ws['D2'] = Cell.formula(r'SUM(A2:C2)+$A$4+Data!B3+Other!A1', 0);
      ws['A6'] = Cell.formula('SUM(A2:A4)', 12);
      ws.merges.add(decodeRange('A1:C1'));
      ws.autofilter = decodeRange('A1:C4');
      ws.dataValidations.add(DataValidation.list('B2:B4', items: ['x']));
      ws.conditionalFormats.add(ConditionalFormat.range('C3:C4', [CfRule.duplicateValues(const CellStyle())]));
      ws.images.add(SheetImage(png, row: 3, col: 2));
      ws.setRowHeight(2, 30);
      return ws;
    }

    test('insert rows', () {
      final ws = build()..insertRows(2, 2, sheetName: 'Data');
      expect(ws['A3'], null);
      expect(ws['A5']!.v, 4);
      expect(ws['D2']!.f, r'SUM(A2:C2)+$A$6+Data!B5+Other!A1');
      expect(ws['A8']!.f, 'SUM(A2:A6)');
      expect(encodeRange(ws.autofilter!), 'A1:C6');
      expect(encodeRanges(ws.dataValidations.single.ranges), 'B2:B6');
      expect(encodeRanges(ws.conditionalFormats.single.ranges), 'C5:C6');
      expect(ws.images.single.row, 5);
      expect(ws.rows![4]!.hpt, 30.0);
      expect(encodeRange(ws.merges.single), 'A1:C1');
      expect(ws.refString, 'A1:D8');
    });

    test('delete rows', () {
      final ws = build()..deleteRows(1, 2);
      expect(ws['A2']!.v, 7);
      expect(ws['D2'], null);
      expect(ws['A4']!.f, 'SUM(A2:A2)');
      expect(encodeRange(ws.autofilter!), 'A1:C2');
      expect(encodeRanges(ws.conditionalFormats.single.ranges), 'C2');
      expect(ws.images.single.row, 1);
      final ws2 = build()..deleteRows(3, 1);
      expect(ws2['D2']!.f, r'SUM(A2:C2)+#REF!+Data!B3+Other!A1');
    });

    test('insert and delete columns', () {
      final ws = build()..insertColumns(1, 1);
      expect(ws['C2']!.v, 2);
      expect(ws['E2']!.f, r'SUM(A2:D2)+$A$4+Data!B3+Other!A1');
      expect(encodeRange(ws.merges.single), 'A1:D1');
      expect(ws.images.single.col, 3);
      ws.deleteColumns(0, 2);
      expect(ws['A2']!.v, 2);
      expect(ws['C2']!.f, r'SUM(A2:B2)+#REF!+Data!B3+Other!A1');
      expect(encodeRange(ws.merges.single), 'A1:B1');
    });

    test('formula references in strings and functions are not touched', () {
      expect(adjustFormula('IF(A5="A5",LOG10(A5),A1)', 1), 'IF(A6="A5",LOG10(A6),A1)');
      expect(adjustFormula("'My Sheet'!A5+A5", 1, sheet: 'My Sheet'), "'My Sheet'!A6+A6");
    });
  });

  group('reading and writing details', () {
    final texts = [
      'plain', 'a&b<c>d"e\'f', '_x0041_', '_x1234_x5678_', '__x0041_', '_x004', 'ctl\u0001\u001Fx', 'tab\tnl\n',
      ' lead', 'trail ', 'two  spaces', 'emoji 😀', 'ação ü 中文', 'x' * 5000,
    ];

    test('text survives the byte writer (inline and shared strings)', () {
      for (final sst in [false, true]) {
        final ws = XLSX.utils.aoaToSheet([texts, ['lone \uD800 x']]);
        final back = XLSX.read(XLSX.write(XLSX.utils.bookNew(ws, 'S'), WriteOptions(bookSST: sst))).sheets['S']!;
        for (var c = 0; c < texts.length; c++) {
          expect(back.cellAt(0, c)!.v, texts[c]);
        }
        expect(back['A2']!.v, 'lone � x'); // as utf8.encode
      }
    });

    test('sheetRows keeps what follows the rows, and cuts the range as SheetJS', () {
      final ws = XLSX.utils.aoaToSheet([
        for (var r = 0; r < 8; r++) [for (var c = 0; c < 4; c++) r * 10 + c]
      ]);
      ws['F7'] = Cell.string('link')..l = Hyperlink('https://example.com');
      ws['A8']!.c = [CellComment('late')];
      ws['B1']!.c = [CellComment('early')];
      ws.merge('A10:C10');
      ws.autofilter = decodeRange('A1:D8');
      ws.updateRef();
      final bytes = XLSX.write(XLSX.utils.bookNew(ws, 'S'));
      final s = XLSX.read(bytes, const ReadOptions(sheetRows: 3)).sheets['S']!;
      expect(s.refString, 'A1:D3'); // cut at sheetRows and at the cells read
      expect(encodeRange(s.fullref!), 'A1:F8');
      expect(s.merges.map(encodeRange).toList(), ['A10:C10']);
      expect(encodeRange(s.autofilter!), 'A1:D8');
      expect(s['F7']!.l!.target, 'https://example.com'); // stub with the link, outside the range
      expect(s['A8'], null); // comment beyond sheetRows is ignored
      expect(s['B1']!.c!.single.t, 'early');
      expect(s['D4'], null);
    });

    test('a single-cell dimension is ignored, as in SheetJS', () {
      final wb = XLSX.read(File('test/fixtures/generators/excel_4_0_6.xlsx').readAsBytesSync());
      expect(wb.sheets['Segunda']!.refString, 'B2'); // the file says <dimension ref="A1"/>
      expect(XLSX.utils.sheetToRows(wb.sheets['Segunda']), [
        ['outra aba']
      ]);
      final empty = XLSX.read(XLSX.write(XLSX.utils.bookNew(WorkSheet(), 'E'))).sheets['E']!;
      expect(empty.ref, null);
    });

    test('a dimension smaller than the cells is widened (SheetJS cuts the data)', () {
      final ws = XLSX.utils.aoaToSheet([
        ['a', 'b'],
        ['c', 'd']
      ]);
      final bytes = XLSX.write(XLSX.utils.bookNew(ws, 'S'));
      final z = ZipArchive.decode(bytes);
      final w = ZipWriter();
      for (final e in z.entries) {
        final text = e.name.endsWith('sheet1.xml') ? e.text.replaceFirst('<dimension ref="A1:B2"/>', '<dimension ref="A1:A1"/>') : null;
        if (text != null) {
          w.addString(e.name, text);
        } else {
          w.addFile(e.name, e.content);
        }
      }
      expect(XLSX.read(w.finish()).sheets['S']!.refString, 'A1:B2');
    });

    test('a formula without a cached value is kept (SheetJS drops the cell)', () {
      final ws = XLSX.read(File('test/fixtures/generators/excel_4_0_6.xlsx').readAsBytesSync()).sheets['Dados']!;
      expect(ws['H4']!.f, 'C4*2');
      expect(ws['H4']!.t, CellType.z);
    });
  });

  group('performance', () {
    test('100k styled cells', () {
      final ws = WorkSheet();
      const styles = [header, money, CellStyle(fill: CellFill.solid(SheetColor.lightGray))];
      for (var r = 0; r < 20000; r++) {
        for (var c = 0; c < 5; c++) {
          ws.setCellAt(r, c, Cell.number(r * 5 + c, style: styles[(r + c) % 3]));
        }
      }
      final wb = XLSX.utils.bookNew(ws, 'Big');
      final sw = Stopwatch()..start();
      final out = XLSX.write(wb);
      final tw = sw.elapsedMilliseconds;
      final back = XLSX.read(out, const ReadOptions(cellStyles: true));
      stdout.writeln('  write: $tw ms, read: ${sw.elapsedMilliseconds - tw} ms, ${out.length} bytes');
      final bws = back.sheets['Big']!;
      expect(bws.cellAt(19999, 4)!.v, 99999);
      expect(bws.cellAt(1, 0)!.style!.numFmt, '#,##0.00');
    });
  });

  await runTests();
}

String adjustFormula(String f, int delta, {String? sheet}) {
  final ws = WorkSheet()..setCellAt(0, 0, Cell.formula(f));
  ws.insertRows(1, delta, sheetName: sheet);
  return ws.cellAt(0, 0)!.f!;
}
