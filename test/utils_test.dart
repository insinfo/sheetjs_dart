// Tests for XLSX.utils and round trips through every write format.
// Usage: dart run test/utils_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:sheetjs_dart/sheetjs_dart.dart';

import 'harness.dart';

const u = SheetUtils();

WorkBook _sample() {
  final ws = u.aoaToSheet([
    ['Nome', 'Idade', 'Ativo', 'Nascimento', 'Saldo'],
    ['Ana', 31, true, DateTime.utc(1993, 5, 17), 1234.5],
    ['Bruno "B"', 45, false, DateTime.utc(1979, 12, 1), -10],
    ['Ça, ção\nnova linha', 0.1, null, null, 1e-7],
  ]);
  ws['F2'] = Cell.formula('B2*2', 62);
  ws['A6'] = Cell.error(0x07); // #DIV/0!
  ws.updateRef();
  ws.merges.add(decodeRange('A8:C9'));
  ws['A8'] = Cell.string('mesclado');
  ws.updateRef();
  u.cellSetHyperlink(ws['A2']!, 'https://example.com/a?b=1&c=2', 'dica');
  u.cellAddComment(ws['B2']!, 'idade conferida', 'Equipe');
  final wb = u.bookNew(ws, 'Dados');
  u.bookAppendSheet(wb, u.aoaToSheet([
    ['x'],
    [1]
  ]), 'Segunda planilha');
  return wb;
}

void main() async {
  group('addresses', () {
    test('columns and cells', () {
      expect(encodeCol(0), 'A');
      expect(encodeCol(25), 'Z');
      expect(encodeCol(26), 'AA');
      expect(encodeCol(16383), 'XFD');
      expect(decodeCol('XFD'), 16383);
      expect(encodeCellRC(4661, 13), 'N4662');
      final c = decodeCell(r'$B$7');
      expect([c.r, c.c], [6, 1]);
      expect(encodeRange(decodeRange('A1:N4662')), 'A1:N4662');
      expect(encodeRange(decodeRange('C3')), 'C3');
    });
  });

  group('aoa / json', () {
    test('aoaToSheet and sheetToJson', () {
      final ws = u.aoaToSheet([
        ['a', 'b'],
        [1, 'x'],
        [2, null],
      ]);
      expect(ws.refString, 'A1:B3');
      expect(u.sheetToJson(ws), [
        {'a': 1, 'b': 'x'},
        {'a': 2},
      ]);
      expect(u.sheetToJson(ws, header: 1), [
        ['a', 'b'],
        [1, 'x'],
        [2],
      ]);
      expect(u.sheetToJson(ws, header: 'A'), [
        {'A': 'a', 'B': 'b'},
        {'A': 1, 'B': 'x'},
        {'A': 2},
      ]);
      expect(u.sheetToJson(ws, defval: null), [
        {'a': 1, 'b': 'x'},
        {'a': 2, 'b': null},
      ]);
    });

    test('jsonToSheet with header and origin', () {
      final ws = u.jsonToSheet([
        {'nome': 'Ana', 'idade': 31},
        {'nome': 'Bia', 'cidade': 'Rio'},
      ]);
      expect(u.sheetToCsv(ws), 'nome,idade,cidade\nAna,31,\nBia,,Rio');
      u.sheetAddAoa(ws, [
        ['fim']
      ], origin: -1);
      expect(u.sheetToCsv(ws), 'nome,idade,cidade\nAna,31,\nBia,,Rio\nfim,,');
    });

    test('dates in aoa use the default format', () {
      final ws = u.aoaToSheet([
        [DateTime.utc(2023, 1, 26)]
      ]);
      expect(ws['A1']!.t, CellType.n);
      expect(ws['A1']!.v, 44952);
      expect(ws['A1']!.z, 'm/d/yy');
      expect(ws['A1']!.w, '1/26/23');
      final ws2 = u.aoaToSheet([
        [DateTime.utc(2023, 1, 26)]
      ], cellDates: true);
      expect(ws2['A1']!.t, CellType.d);
    });
  });

  group('csv / txt / html / formulas', () {
    test('sheetToCsv escapes quotes, separators and line breaks', () {
      final ws = u.aoaToSheet([
        ['a,b', 'c"d', 'e\nf', 1.5, true]
      ]);
      expect(u.sheetToCsv(ws), '"a,b","c""d","e\nf",1.5,TRUE');
      expect(u.sheetToCsv(ws, fs: ';'), 'a,b;"c""d";"e\nf";1.5;TRUE');
      expect(u.sheetToTxt(ws), 'a,b\t"c""d"\t"e\nf"\t1.5\tTRUE');
    });

    test('csv → sheet detects separator, numbers and dates', () {
      final wb = XLSX.read(utf8.encode('nome;valor;data\nAna;1.234,5;01/02/2023\nBia;7;x'));
      final ws = wb.sheets[wb.sheetNames.first]!;
      expect(ws['A2']!.v, 'Ana');
      expect(ws['B3']!.v, 7);
      expect(ws['C2']!.t, CellType.n);
    });

    test('sheetToFormulae', () {
      final ws = u.aoaToSheet([
        [1, 2]
      ]);
      ws['C1'] = Cell.formula('A1+B1', 3);
      ws.updateRef();
      expect(u.sheetToFormulae(ws), ['A1=1', 'B1=2', 'C1=A1+B1']);
    });

    test('html round trip', () {
      final ws = _sample().sheets['Dados']!;
      final html = u.sheetToHtml(ws);
      expectTrue(html.contains('<table'), 'table');
      final wb2 = XLSX.read(utf8.encode(html));
      final ws2 = wb2.sheets[wb2.sheetNames.first]!;
      expect(ws2['A1']!.v, 'Nome');
      expect(ws2['B2']!.v, 31);
      expectTrue(ws2.merges.any((m) => encodeRange(m) == 'A8:C9'), 'merge');
    });
  });

  group('write and re-read', () {
    for (final bt in [BookType.xlsx, BookType.ods, BookType.fods]) {
      test('${bt.name}: values, formulas, links, comments and merges', () {
        final wb = _sample();
        final bytes = XLSX.write(wb, WriteOptions(bookType: bt));
        final back = XLSX.read(bytes);
        expect(back.sheetNames, ['Dados', 'Segunda planilha']);
        final ws = back.sheets['Dados']!;
        expect(ws['A1']!.v, 'Nome');
        expect(ws['A3']!.v, 'Bruno "B"');
        expect(ws['A4']!.v, 'Ça, ção\nnova linha');
        expect(ws['B2']!.v, 31);
        expect(ws['C2']!.v, true);
        expect(ws['C3']!.v, false);
        expect(ws['D2']!.v, 34106); // 1993-05-17
        expect(ws['E2']!.v, 1234.5);
        expect(ws['E3']!.v, -10);
        expect(ws['E4']!.v, 1e-7);
        expect(ws['F2']!.f, 'B2*2');
        expect(ws['F2']!.v, 62);
        expect(ws['A6']!.t, CellType.e);
        expect(ws['A6']!.w, '#DIV/0!');
        expect(ws['A2']!.l?.target, 'https://example.com/a?b=1&c=2');
        expect(ws['B2']!.c?.first.t, 'idade conferida');
        expectTrue(ws.merges.any((m) => encodeRange(m) == 'A8:C9'), 'merge');
        expect(u.sheetToCsv(back.sheets['Segunda planilha']), 'x\n1');
      });
    }

    test('csv and txt', () {
      final wb = _sample();
      final csv = utf8.decode(XLSX.write(wb, const WriteOptions(bookType: BookType.csv)));
      expect(csv.split('\n').first, 'Nome,Idade,Ativo,Nascimento,Saldo,');
      final txt = XLSX.write(wb, const WriteOptions(bookType: BookType.txt));
      expect([txt[0], txt[1]], [0xFF, 0xFE]); // UTF-16LE with BOM
    });

    test('xlsx with sharedStrings and no compression', () {
      final wb = _sample();
      final bytes = XLSX.write(wb, const WriteOptions(bookSST: true, compression: false));
      final back = XLSX.read(bytes);
      expect(back.sheets['Dados']!['A4']!.v, 'Ça, ção\nnova linha');
    });

    test('amostra.ods survives ods → xlsx → ods', () {
      // compares type and value; the displayed text (w) may change, as in
      // SheetJS, because the "@" format of date cells is rewritten in xlsx.
      final orig = XLSX.read(File('test/fixtures/amostra.ods').readAsBytesSync());
      final viaXlsx = XLSX.read(XLSX.write(orig));
      final viaOds = XLSX.read(XLSX.write(viaXlsx, const WriteOptions(bookType: BookType.ods)));
      for (final back in [viaXlsx, viaOds]) {
        for (final name in orig.sheetNames) {
          final a = orig.sheets[name]!, b = back.sheets[name]!;
          var diffs = 0;
          for (final (r, c, cell) in a.cells) {
            final o = b.cellAt(r, c);
            if (o == null || o.t != cell.t || o.v != cell.v || o.f != cell.f) {
              if (diffs++ < 3) stdout.writeln('  $name ${encodeCellRC(r, c)}: $cell != $o');
            }
          }
          expect(diffs, 0, reason: name);
        }
      }
    });
  });

  group('cross-validation with SheetJS (Node)', () {
    final lib = Platform.environment['SHEETJS_LIB'];
    for (final bt in [BookType.xlsx, BookType.ods, BookType.fods]) {
      test('SheetJS reads the ${bt.name} generated by the port', () {
        if (lib == null) {
          stdout.writeln('  (skipped: set SHEETJS_LIB to the path of xlsx.full.min.js)');
          return;
        }
        final wb = _sample();
        final dir = Directory.systemTemp.createTempSync('sheetjs_dart');
        try {
          final bytes = XLSX.write(wb, WriteOptions(bookType: bt));
          final f = File('${dir.path}/out.${bt.name}')..writeAsBytesSync(bytes);
          final r = Process.runSync('node', [
            '-e',
            'const X=require(process.argv[1]);const wb=X.read(require("fs").readFileSync(process.argv[2]));'
                'console.log(JSON.stringify(wb.SheetNames.map(n=>X.utils.sheet_to_csv(wb.Sheets[n]))))',
            lib,
            f.path,
          ], environment: {'TZ': 'UTC'}, stdoutEncoding: utf8, stderrEncoding: utf8);
          expect(r.exitCode, 0, reason: '${r.stderr}');
          final csvs = (jsonDecode(r.stdout as String) as List).cast<String>();
          // both readers must see the same content in the port's file
          final mine = XLSX.read(bytes);
          expect(csvs, [for (final n in mine.sheetNames) u.sheetToCsv(mine.sheets[n])]);
        } finally {
          dir.deleteSync(recursive: true);
        }
      });
    }
  });

  await runTests();
}
