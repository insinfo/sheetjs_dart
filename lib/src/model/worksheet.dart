/// Planilha, equivalente ao objeto `Worksheet` do SheetJS em modo denso
/// (`ws["!data"]`), que é o modo rápido: as células ficam em listas de linhas,
/// sem um mapa de strings `"A1"`.
library;

import 'address.dart';
import 'cell.dart';

/// Propriedades de uma coluna (`ws["!cols"][C]`).
class ColInfo {
  /// Largura em pixels (`wpx`).
  double? wpx;

  /// Largura em caracteres (`wch`).
  double? wch;

  /// Largura no padrão do Excel (`width`, "MDW").
  double? width;

  /// Oculta.
  bool hidden;

  /// Nível do agrupamento (outline).
  int? level;

  ColInfo({this.wpx, this.wch, this.width, this.hidden = false, this.level});
}

/// Propriedades de uma linha (`ws["!rows"][R]`).
class RowInfo {
  /// Altura em pixels (`hpx`).
  double? hpx;

  /// Altura em pontos (`hpt`).
  double? hpt;

  /// Oculta.
  bool hidden;

  /// Nível do agrupamento (outline).
  int? level;

  RowInfo({this.hpx, this.hpt, this.hidden = false, this.level});
}

/// Uma planilha.
///
/// As células ficam em [data] (`ws["!data"]`), indexadas por linha e coluna
/// base zero. O intervalo usado é [ref] (`ws["!ref"]`).
class WorkSheet {
  /// Linhas da planilha; cada linha é uma lista de células (`null` = vazia).
  final List<List<Cell?>?> data;

  /// Intervalo usado (`!ref`). `null` = planilha vazia.
  CellRange? ref;

  /// Intervalo completo quando `sheetRows` cortou a leitura (`!fullref`).
  CellRange? fullref;

  /// Células mescladas (`!merges`).
  List<CellRange> merges = [];

  /// Colunas (`!cols`), por índice.
  List<ColInfo?>? cols;

  /// Linhas (`!rows`), por índice.
  List<RowInfo?>? rows;

  /// Autofiltro (`!autofilter.ref`).
  CellRange? autofilter;

  /// Margens de impressão (`!margins`), em polegadas.
  Map<String, double>? margins;

  WorkSheet() : data = [];

  WorkSheet.fromData(this.data, {this.ref});

  /// `!ref` como texto (`"A1:C10"`), ou `null`.
  String? get refString => ref == null ? null : encodeRange(ref!);
  set refString(String? value) =>
      ref = value == null ? null : decodeRange(value);

  /// Célula em [r], [c] (base zero), ou `null`.
  Cell? cellAt(int r, int c) {
    if (r < 0 || r >= data.length) return null;
    final row = data[r];
    if (row == null || c < 0 || c >= row.length) return null;
    return row[c];
  }

  /// Grava a célula em [r], [c]. Com [expandRef] (padrão), amplia [ref] para
  /// incluir a célula, o que o SheetJS deixa a cargo de quem chama.
  void setCellAt(int r, int c, Cell? cell, {bool expandRef = true}) {
    if (r < 0 || c < 0) throw RangeError('endereço inválido: ($r, $c)');
    while (data.length <= r) {
      data.add(null);
    }
    var row = data[r];
    if (row == null) {
      if (cell == null) return;
      row = data[r] = <Cell?>[];
    }
    if (row.length <= c) {
      if (cell == null) return;
      row.length = c + 1;
    }
    row[c] = cell;
    if (cell != null && expandRef) _expand(r, c);
  }

  void _expand(int r, int c) {
    final rf = ref;
    if (rf == null) {
      ref = CellRange.fromBounds(r, c, r, c);
      return;
    }
    if (r < rf.s.r) rf.s.r = r;
    if (c < rf.s.c) rf.s.c = c;
    if (r > rf.e.r) rf.e.r = r;
    if (c > rf.e.c) rf.e.c = c;
  }

  /// Célula pelo endereço A1 (`ws["A1"]`).
  Cell? operator [](String a1) {
    final a = decodeCell(a1);
    return cellAt(a.r, a.c);
  }

  /// Grava a célula pelo endereço A1 (`ws["A1"] = cell`), ampliando [ref].
  void operator []=(String a1, Cell? cell) {
    final a = decodeCell(a1);
    setCellAt(a.r, a.c, cell);
  }

  /// Apaga a célula.
  void remove(String a1) {
    final a = decodeCell(a1);
    setCellAt(a.r, a.c, null, expandRef: false);
  }

  /// Todas as células não nulas, em ordem de linha e coluna.
  Iterable<(int r, int c, Cell cell)> get cells sync* {
    for (var r = 0; r < data.length; r++) {
      final row = data[r];
      if (row == null) continue;
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        if (cell != null) yield (r, c, cell);
      }
    }
  }

  /// Recalcula [ref] a partir das células presentes (útil depois de apagar
  /// células). Planilha vazia fica com `ref = null`.
  void updateRef() {
    var sr = -1, sc = 1 << 30, er = -1, ec = -1;
    for (var r = 0; r < data.length; r++) {
      final row = data[r];
      if (row == null) continue;
      for (var c = 0; c < row.length; c++) {
        if (row[c] == null) continue;
        if (sr < 0) sr = r;
        er = r;
        if (c < sc) sc = c;
        if (c > ec) ec = c;
      }
    }
    ref = sr < 0 ? null : CellRange.fromBounds(sr, sc, er, ec);
  }

  @override
  String toString() => 'WorkSheet(${refString ?? 'vazia'})';
}
