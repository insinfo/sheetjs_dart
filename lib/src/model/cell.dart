/// Célula, como o objeto `Cell` do SheetJS (`{t, v, w, f, F, z, l, c, ...}`).
library;

/// Tipo da célula (`cell.t` do SheetJS). Os nomes repetem as letras do SheetJS.
enum CellType {
  /// Booleano (`'b'`).
  b,

  /// Número (`'n'`). Datas também são números quando `cellDates` é falso.
  n,

  /// Texto (`'s'`).
  s,

  /// Data (`'d'`), com `v` do tipo `DateTime` (UTC "de parede").
  d,

  /// Erro (`'e'`): `v` é o código numérico (ver [errorCodes]) e `w` o texto.
  e,

  /// Célula vazia mantida só pelo estilo ou comentário (`'z'`, "stub").
  z;

  /// A letra do SheetJS.
  String get code => name;

  static CellType? fromCode(String code) => switch (code) {
        'b' => b,
        'n' => n,
        's' || 'str' => s,
        'd' => d,
        'e' => e,
        'z' => z,
        _ => null,
      };
}

/// Códigos de erro do Excel (`BErr` do SheetJS).
const Map<int, String> errorCodes = {
  0x00: '#NULL!',
  0x07: '#DIV/0!',
  0x0F: '#VALUE!',
  0x17: '#REF!',
  0x1D: '#NAME?',
  0x24: '#NUM!',
  0x2A: '#N/A',
  0x2B: '#GETTING_DATA',
  0xFF: '#WTF?',
};

/// Inverso de [errorCodes] (`RBErr` do SheetJS).
const Map<String, int> errorValues = {
  '#NULL!': 0x00,
  '#DIV/0!': 0x07,
  '#VALUE!': 0x0F,
  '#REF!': 0x17,
  '#NAME?': 0x1D,
  '#NUM!': 0x24,
  '#N/A': 0x2A,
  '#GETTING_DATA': 0x2B,
  '#WTF?': 0xFF,
};

/// Hiperlink da célula (`cell.l`).
class Hyperlink {
  /// Destino: URL, caminho ou referência interna `#Planilha!A1`.
  String target;

  /// Dica exibida ao passar o mouse.
  String? tooltip;

  Hyperlink(this.target, {this.tooltip});

  @override
  String toString() => 'Hyperlink($target)';
}

/// Comentário da célula (um item de `cell.c`).
class CellComment {
  /// Autor.
  String? a;

  /// Texto.
  String t;

  /// Comentário encadeado (Excel 365).
  bool threaded;

  CellComment(this.t, {this.a, this.threaded = false});

  @override
  String toString() => 'CellComment(${a ?? ''}: $t)';
}

/// Uma célula. Os campos repetem os nomes do SheetJS:
///
/// | campo | SheetJS | conteúdo |
/// | --- | --- | --- |
/// | [t] | `t` | tipo |
/// | [v] | `v` | valor bruto: `num`, `String`, `bool`, `DateTime` ou código de erro |
/// | [w] | `w` | texto formatado |
/// | [f] | `f` | fórmula no estilo A1, sem o `=` |
/// | [F] | `F` | intervalo da fórmula matricial, na célula de origem |
/// | [z] | `z` | formato numérico |
/// | [l] | `l` | hiperlink |
/// | [c] | `c` | comentários |
/// | [h] | `h` | texto rico em HTML |
/// | [s] | `s` | estilo, livre (depende do formato) |
class Cell {
  CellType t;
  Object? v;
  String? w;
  String? f;
  // ignore: non_constant_identifier_names
  String? F;
  String? z;
  Hyperlink? l;
  List<CellComment>? c;

  /// Comentários ocultos (`cell.c.hidden` do SheetJS).
  bool commentsHidden = false;
  String? h;
  Object? s;

  Cell(this.t, [this.v, this.w]) ;

  /// Célula de texto.
  Cell.string(String value) : this(CellType.s, value);

  /// Célula numérica, opcionalmente com formato.
  Cell.number(num value, {this.z}) : t = CellType.n, v = value;

  /// Célula booleana.
  Cell.boolean(bool value) : this(CellType.b, value);

  /// Célula de data (`t: 'd'`).
  Cell.date(DateTime value, {this.z}) : t = CellType.d, v = value;

  /// Célula de erro a partir do texto (`#N/A`) ou do código.
  factory Cell.error(Object err) {
    if (err is int) return Cell(CellType.e, err, errorCodes[err]);
    final s = err.toString();
    return Cell(CellType.e, errorValues[s] ?? 0x0F, s);
  }

  /// Célula de fórmula; [v] é o último valor calculado, se houver.
  factory Cell.formula(String formula, [Object? v]) {
    final f = formula.startsWith('=') ? formula.substring(1) : formula;
    final cell = Cell.fromValue(v)..f = f;
    if (v == null) cell.t = CellType.n;
    return cell;
  }

  /// Infere o tipo pelo valor, como o `sheet_add_aoa` do SheetJS.
  factory Cell.fromValue(Object? value) {
    if (value is Cell) return value;
    if (value == null) return Cell(CellType.z);
    if (value is num) {
      if (value.isFinite) return Cell(CellType.n, value);
      return value.isNaN ? Cell.error(0x0F) : Cell.error(0x07);
    }
    if (value is bool) return Cell(CellType.b, value);
    if (value is DateTime) return Cell(CellType.d, value);
    return Cell(CellType.s, value.toString());
  }

  /// Cópia rasa (comentários e hiperlink são copiados).
  Cell copy() => Cell(t, v, w)
    ..f = f
    ..F = F
    ..z = z
    ..l = l == null ? null : Hyperlink(l!.target, tooltip: l!.tooltip)
    ..c = c == null
        ? null
        : [for (final x in c!) CellComment(x.t, a: x.a, threaded: x.threaded)]
    ..commentsHidden = commentsHidden
    ..h = h
    ..s = s;

  @override
  String toString() {
    final b = StringBuffer('Cell(${t.code}');
    if (v != null) b.write(', v: ${v is String ? '"$v"' : v}');
    if (w != null) b.write(', w: "$w"');
    if (f != null) b.write(', f: $f');
    if (z != null) b.write(', z: $z');
    b.write(')');
    return b.toString();
  }
}
