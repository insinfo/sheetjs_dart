// Compara a leitura do port com a do SheetJS original (referências geradas
// por tool/ref_sheetjs.js em test/fixtures/ref).
//
// Uso: dart run test/compat_test.dart [-v]
import 'dart:convert';
import 'dart:io';

import 'package:sheetjs_dart/sheetjs_dart.dart';

import 'harness.dart';

bool verbose = false;

/// Desvios deliberados do port em relação ao SheetJS 0.20.3, onde o original
/// produz um resultado incorreto. Chave: `campo|local`; valor: o motivo.
const knownDeviations = <String, String>{
  // O regex de `ods_to_csf_formula` exige linha e não aceita `$Planilha`:
  // `[.L:.L]` e `[$Pedidos.A7:.A20]` ficam sem converter (inválido no Excel).
  'f|Pedidos!L1': 'ods_to_csf_formula não converte colunas inteiras',
  'f|Produtos!G12': 'ods_to_csf_formula não converte refs com \$Planilha',
  // `ods_to_csf_formula` troca `;` por `,` também dentro de strings.
  'f|Produtos!B12': 'ods_to_csf_formula altera o texto entre aspas',
  // A lista de fórmulas matriciais não é zerada entre planilhas: a matriz de
  // Produtos!C12 vaza para Controle!C12.
  'F|Controle!C12': 'parse_content_xml não limpa arrayf entre planilhas',
  // A mesclagem de uma célula autofechada (como o LibreOffice grava
  // mesclagens vazias) é ignorada: falta Contatos!A1:C1.
  'merges|Contatos': 'parse_content_xml ignora spans em <table:table-cell/>',
};

/// `ods_to_csf_3D` não exclui `:` da classe `[^\]\. #$]`, então `$7:` perde
/// o `$` (`$B$7:` vira `$B7:`). O nome é aceito se só os `$` diferirem.
bool _nameDeviation(String mine, String ref) =>
    mine.replaceAll(r'$', '').replaceAll("'", '') == ref.replaceAll(r'$', '').replaceAll("'", '');

Object? _norm(Object? v) {
  if (v is DateTime) return v.toUtc().toIso8601String();
  if (v is double && v == v.truncateToDouble() && v.abs() < 1e15) return v.toInt();
  return v;
}

bool _sameValue(Object? a, Object? b) {
  a = _norm(a);
  b = _norm(b);
  if (a is num && b is num) {
    if (a == b) return true;
    final d = (a - b).abs();
    return d <= 1e-9 * (a.abs() > 1 ? a.abs() : 1);
  }
  if (a is String && b is String && a.endsWith('Z') && b.endsWith('Z')) {
    // datas ISO: compara o instante
    final da = DateTime.tryParse(a), db = DateTime.tryParse(b);
    if (da != null && db != null) return da.millisecondsSinceEpoch == db.millisecondsSinceEpoch;
  }
  return a == b;
}

/// Devolve a contagem de divergências por campo.
Map<String, int> compareWorkbook(WorkBook wb, Map<String, dynamic> ref, String label, {bool knownDevAllZ = false}) {
  final diffs = <String, int>{};
  final samples = <String, List<String>>{};
  // knownDevAllZ: `number:textual="false"` é string não vazia (verdadeira) no
  // JS, e o mês `mm` vira `mmmm` ao reler um ODS gravado pelo próprio SheetJS.
  void diff(String field, String msg, [String? where]) {
    if (where != null && (knownDeviations.containsKey('$field|$where') || (knownDevAllZ && field == 'z'))) return;
    diffs[field] = (diffs[field] ?? 0) + 1;
    final l = samples.putIfAbsent(field, () => []);
    if (l.length < (verbose ? 20 : 4)) l.add(msg);
  }

  final names = (ref['SheetNames'] as List).cast<String>();
  if (wb.sheetNames.join('|') != names.join('|')) diff('SheetNames', '${wb.sheetNames} != $names');
  final hidden = (ref['Hidden'] as List).cast<int>();
  for (var i = 0; i < hidden.length && i < wb.workbook.sheets.length; i++) {
    if (wb.workbook.sheets[i].hidden != hidden[i]) diff('Hidden', 'planilha $i: ${wb.workbook.sheets[i].hidden} != ${hidden[i]}');
  }
  final refNames = (ref['Names'] as List).cast<Map<String, dynamic>>();
  for (final n in refNames) {
    final mine = wb.workbook.names.where((x) => x.name == n['Name']).toList();
    if (mine.isEmpty) {
      diff('Names', 'falta ${n['Name']}');
    } else if (mine.first.ref.replaceAll("'", '') != (n['Ref'] as String).replaceAll("'", '') &&
        !_nameDeviation(mine.first.ref, n['Ref'] as String)) {
      diff('Names', '${n['Name']}: ${mine.first.ref} != ${n['Ref']}');
    }
  }
  final sheets = ref['sheets'] as Map<String, dynamic>;
  for (final name in sheets.keys) {
    final rs = sheets[name] as Map<String, dynamic>;
    final ws = wb.sheets[name];
    if (ws == null) {
      diff('sheet', 'falta $name');
      continue;
    }
    if (ws.refString != rs['ref']) diff('ref', '$name: ${ws.refString} != ${rs['ref']}');
    final merges = (rs['merges'] as List).cast<String>();
    final myMerges = ws.merges.map(encodeRange).toList();
    if (myMerges.join(',') != merges.join(',')) diff('merges', '$name: $myMerges != $merges', name);
    final seen = <int>{};
    for (final c in (rs['cells'] as List).cast<Map<String, dynamic>>()) {
      final r = c['r'] as int, col = c['c'] as int;
      seen.add(r * 20000 + col);
      final a1 = '$name!${encodeCellRC(r, col)}';
      final cell = ws.cellAt(r, col);
      if (cell == null) {
        diff('cell', '$a1 falta (ref $c)');
        continue;
      }
      if (cell.t.code != c['t']) diff('t', '$a1: ${cell.t.code} != ${c['t']} ($cell / $c)');
      if (!_sameValue(cell.v, c['v'])) diff('v', '$a1: ${cell.v} != ${c['v']}');
      if (cell.w != c['w']) diff('w', '$a1: "${cell.w}" != "${c['w']}" (v=${cell.v}, z=${cell.z})');
      if (cell.f != c['f']) diff('f', '$a1: ${cell.f} != ${c['f']}', a1);
      if (cell.F != c['F']) diff('F', '$a1: ${cell.F} != ${c['F']}', a1);
      if (cell.z != c['z']) diff('z', '$a1: ${cell.z} != ${c['z']}', a1);
      if (cell.l?.target != c['l']) diff('l', '$a1: ${cell.l?.target} != ${c['l']}');
      final cm = cell.c?.map((x) => x.t).toList();
      final rcm = (c['cm'] as List?)?.cast<String>();
      if ((cm ?? []).join('|') != (rcm ?? []).join('|')) diff('c', '$a1: $cm != $rcm');
    }
    for (final (r, col, cell) in ws.cells) {
      if (!seen.contains(r * 20000 + col)) diff('extra', '$name!${encodeCellRC(r, col)}: $cell');
    }
    final csv = XLSX.utils.sheetToCsv(ws);
    if (csv != rs['csv']) {
      final a = csv.split('\n'), b = (rs['csv'] as String).split('\n');
      for (var i = 0; i < a.length || i < b.length; i++) {
        final x = i < a.length ? a[i] : '<fim>', y = i < b.length ? b[i] : '<fim>';
        if (x != y) {
          diff('csv', '$name linha ${i + 1}:\n      port:    $x\n      sheetjs: $y');
          break;
        }
      }
    }
  }
  if (diffs.isNotEmpty) {
    stdout.writeln('[$label] divergências: $diffs');
    samples.forEach((k, v) {
      for (final s in v) {
        stdout.writeln('  $k: $s');
      }
    });
  }
  return diffs;
}

Map<String, dynamic> _ref(String name) {
  final f = File('test/fixtures/ref/$name.json');
  if (!f.existsSync()) {
    throw StateError('referência ${f.path} não encontrada; gere com '
        'SHEETJS_LIB=/caminho/xlsx.full.min.js sh tool/gen_fixtures.sh');
  }
  return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
}

void main(List<String> args) async {
  verbose = args.contains('-v');
  final fixtures = <(String, ReadOptions, String)>[
    ('amostra.ods', const ReadOptions(), 'amostra.ods'),
    ('amostra.ods', const ReadOptions(cellNF: true, cellDates: true), 'amostra.ods.cellnf'),
    ('amostra_sheetjs.ods', const ReadOptions(), 'amostra_sheetjs.ods'),
    ('amostra_sheetjs.fods', const ReadOptions(), 'amostra_sheetjs.fods'),
    ('amostra_sheetjs.xlsx', const ReadOptions(), 'amostra_sheetjs.xlsx'),
    // referência gerada com type: 'string' (o SheetJS lê bytes sem BOM como
    // latin1; o port decodifica UTF-8)
    ('dados.csv', const ReadOptions(), 'dados.csv'),
  ];
  group('compatibilidade com o SheetJS', () {
    for (final (file, opts, refName) in fixtures) {
      test(refName, () {
        final sw = Stopwatch()..start();
        final wb = XLSX.read(File('test/fixtures/$file').readAsBytesSync(), opts);
        final t = sw.elapsedMilliseconds;
        // o ODS/FODS gravado pelo SheetJS traz number:textual="false"
        final d = compareWorkbook(wb, _ref(refName), refName, knownDevAllZ: refName.startsWith('amostra_sheetjs.'));
        stdout.writeln('[$refName] lido em $t ms; ${d.isEmpty ? 'idêntico ao SheetJS' : 'com divergências'}');
        expect(d, <String, int>{});
      });
    }
  });
  await runTests();
}
