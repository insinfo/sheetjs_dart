// Testes da edição de ODS ([OdsDocument]) sobre a amostra fictícia gerada
// por tool/gen_amostra.dart.
// Uso: dart run test/ods_edit_test.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:sheetjs_dart/sheetjs_dart.dart';
import 'package:sheetjs_dart/src/zip/zip.dart';

import 'harness.dart';

final Uint8List amostra = File('test/fixtures/amostra.ods').readAsBytesSync();

const _nomes = ['Pedidos', 'Produtos', 'Contatos', 'Controle', 'Oculta'];

void main() async {
  group('OdsDocument', () {
    test('abre e lista as planilhas', () {
      final sw = Stopwatch()..start();
      final doc = OdsDocument.open(amostra);
      stdout.writeln('  abrir: ${sw.elapsedMilliseconds} ms');
      expect(doc.sheetNames, _nomes);
      final p = doc.sheet('Produtos')!;
      expect(p.getValue('A2'), 'P-001'); // só office:string-value
      expect(p.getValue('B2'), 'Caderno A4 200 folhas');
      expect(p.getValue('E2'), true);
      expect(p.getValue('D3'), -3);
      // NBSP no início e espaço no fim são removidos, como no leitor
      expect(doc.sheet('Contatos')!.getValue('J7'), '(11) 5555-0101');
      expect(doc.sheet('Contatos')!.getValue('J9'), '(11) 5555-0102  /  5555-0103');
    });

    test('lê valores tipados e o texto exibido', () {
      final doc = OdsDocument.open(amostra);
      final s = doc.sheet('Pedidos')!;
      final b5 = s.cell('B5')!;
      expect(b5.valueType, 'date');
      expect(b5.value, DateTime.utc(2026, 3, 9));
      expect(b5.text, '9 de março de 2026');
      final c5 = s.cell('C5')!;
      expect(c5.valueType, 'time');
      expect(c5.value, const Duration(hours: 14, minutes: 5, seconds: 30));
      expect(s.cell('G7')!.valueType, 'currency');
      expect(s.cell('I7')!.valueType, 'percentage');
      expect(s.cell('H7')!.formula, 'F7*G7');
      expect(s.cell('L11')!.text, 'Primeira linha\nsegunda linha');
      expect(s.cell('L13')!.text, 'Parágrafo 1\nParágrafo 2');
      expect(s.cell('L8')!.text, 'Entregar  na  portaria');
    });

    test('edita, salva e relê preservando o resto do pacote', () {
      final doc = OdsDocument.open(amostra);
      final p = doc.sheet('Produtos')!;
      p.setValue('A2', 'CONCLUÍDO');
      p.setValue('L2', 1234.5);
      p.setValue('M2', true);
      p.setValue('N2', DateTime.utc(2024, 3, 15));
      p.setValue('P200', 'longe');
      p.setFormula('O2', 'L2*2', cachedValue: 2469);
      p.setValue('Q2', 'várias\nlinhas  com  espaços');
      p.setComment('A2', 'revisado', author: 'Equipe');
      final sw = Stopwatch()..start();
      final out = doc.save();
      stdout.writeln('  salvar: ${sw.elapsedMilliseconds} ms, ${out.length} bytes (original ${amostra.length})');

      // as partes não editadas saem idênticas (inclusive comprimidas)
      final a = ZipArchive.decode(amostra), b = ZipArchive.decode(out);
      expect(b.entries.first.name, 'mimetype');
      expect(b.entries.first.method, 0);
      for (final e in a.entries) {
        final n = b.find(e.name);
        expectTrue(n != null, 'faltou ${e.name}');
        if (e.name == 'content.xml') continue;
        expect(n!.crc32, e.crc32, reason: e.name);
        expectTrue(_sameBytes(n.rawData, e.rawData), 'bytes alterados em ${e.name}');
      }

      // relê com o editor e com o leitor rápido
      final p2 = OdsDocument.open(out).sheet('Produtos')!;
      expect(p2.getValue('A2'), 'CONCLUÍDO');
      expect(p2.getValue('L2'), 1234.5);
      expect(p2.getValue('M2'), true);
      expect(p2.getValue('N2'), DateTime.utc(2024, 3, 15));
      expect(p2.getValue('P200'), 'longe');
      expect(p2.cell('O2')!.formula, 'L2*2');
      expect(p2.getValue('O2'), 2469);
      expect(p2.getValue('Q2'), 'várias\nlinhas  com  espaços');
      expect(p2.getValue('B3'), 'Caneta azul (caixa c/ 50)');

      final wb = XLSX.read(out);
      final ws = wb.sheets['Produtos']!;
      expect(ws['A2']!.v, 'CONCLUÍDO');
      expect(ws['A2']!.c!.first.t, 'revisado');
      expect(ws['B2']!.c!.first.t, 'Produto mais vendido');
      expect(ws['L2']!.v, 1234.5);
      expect(ws['M2']!.v, true);
      expect(ws['O2']!.f, 'L2*2');
      expect(ws['P200']!.v, 'longe');
      expect(ws['Q2']!.v, 'várias\nlinhas  com  espaços');
      // as outras planilhas continuam iguais
      final orig = XLSX.read(amostra);
      for (final name in ['Pedidos', 'Contatos', 'Controle', 'Oculta']) {
        expect(XLSX.utils.sheetToCsv(wb.sheets[name]), XLSX.utils.sheetToCsv(orig.sheets[name]), reason: name);
      }
      expect(wb.workbook.sheets[4].hidden, 1);
    });

    test('mantém o estilo e formata o texto exibido pelo formato do estilo', () {
      final doc = OdsDocument.open(amostra);
      final s = doc.sheet('Controle')!;
      final before = s.cell('B6')!.styleName;
      s.setValue('B6', DateTime.utc(2023, 2, 1));
      final c = s.cell('B6')!;
      expect(c.styleName, before);
      expect(c.valueType, 'date');
      expect(c.text, '02/01/23'); // formato mm/dd/yy do estilo
      s.setValue('C6', const Duration(hours: 8, minutes: 5));
      expect(s.cell('C6')!.text, '08:05');
      s.setValue('H6', DateTime.utc(2023, 2, 1));
      expect(s.cell('H6')!.text, '01/02/2023'); // dd/mm/yyyy
      final p = doc.sheet('Produtos')!;
      p.setValue('C2', 10.5);
      expect(p.cell('C2')!.valueType, 'currency');
      expect(p.cell('C2')!.text, 'R\$ 10.50');
    });

    test('não expande linhas repetidas ao editar longe', () {
      final doc = OdsDocument.open(amostra);
      final s = doc.sheet('Contatos')!;
      s.setValue('A100000', 'fim');
      final xml = doc.contentXml();
      // a planilha segue com repetições (não há 100 mil linhas no XML)
      final start = xml.indexOf('table:name="Contatos"');
      final end = xml.indexOf('</table:table>', start);
      final rows = RegExp('<table:table-row').allMatches(xml.substring(start, end)).length;
      expectTrue(rows < 40, 'linhas no XML: $rows');
      final wb = XLSX.read(doc.save());
      expect(wb.sheets['Contatos']!['A100000']!.v, 'fim');
    });

    test('nova planilha, renomear e remover', () {
      final doc = OdsDocument.open(amostra);
      final s = doc.addSheet('Nova');
      s.addRows([
        ['Nome', 'Valor'],
        ['a', 1],
        ['b', 2.5],
      ]);
      s.appendRow(['c', 3]);
      doc.sheet('Contatos')!.name = 'Fones';
      doc.removeSheet('Pedidos');
      final wb = XLSX.read(doc.save());
      expect(wb.sheetNames, ['Produtos', 'Fones', 'Controle', 'Oculta', 'Nova']);
      expect(XLSX.utils.sheetToCsv(wb.sheets['Nova']), 'Nome,Valor\na,1\nb,2.5\nc,3');
    });

    test('mesclar, inserir e remover linhas', () {
      final doc = OdsDocument.open(amostra);
      final s = doc.sheet('Produtos')!;
      s.merge('A2:B3');
      var ws = XLSX.read(doc.save()).sheets['Produtos']!;
      expectTrue(ws.merges.any((m) => encodeRange(m) == 'A2:B3'), 'mesclagem');
      s.unmerge('A2');
      s.insertRows(1, 2);
      ws = XLSX.read(doc.save()).sheets['Produtos']!;
      expect(ws['A4']!.v, 'P-001');
      expect(ws['A2'], null);
      s.deleteRows(1, 2);
      ws = XLSX.read(doc.save()).sheets['Produtos']!;
      expect(ws['A2']!.v, 'P-001');
      expect(ws['B3']!.v, 'Caneta azul (caixa c/ 50)');
    });

    test('cria a partir de um WorkBook', () {
      final ws = XLSX.utils.aoaToSheet([
        ['x', 'y'],
        [1, 2],
      ]);
      final doc = OdsDocument.fromWorkBook(XLSX.utils.bookNew(ws, 'Dados'));
      doc.sheet(0)!.setValue('C2', 3);
      final wb = XLSX.read(doc.save());
      expect(XLSX.utils.sheetToCsv(wb.sheets['Dados']), 'x,y,\n1,2,3');
    });

    test('edição em massa é rápida', () {
      final doc = OdsDocument.open(amostra);
      final s = doc.sheet('Controle')!;
      final sw = Stopwatch()..start();
      for (var r = 0; r < 2000; r++) {
        for (var c = 0; c < 10; c++) {
          s.setValueAt(r, c, r * 10 + c);
        }
      }
      final t = sw.elapsedMilliseconds;
      final out = doc.save();
      stdout.writeln('  20.000 células: $t ms; salvar: ${sw.elapsedMilliseconds - t} ms');
      final ws = XLSX.read(out).sheets['Controle']!;
      expect(ws.cellAt(1999, 9)!.v, 19999);
    });
  });
  await runTests();
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
