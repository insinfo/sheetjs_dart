/// Opções de leitura e escrita, com os nomes e padrões do SheetJS
/// (`fix_read_opts` / `fix_write_opts`).
library;

/// Opções de [XLSX.read] (`ParsingOptions` do SheetJS).
class ReadOptions {
  /// Lê fórmulas em `cell.f` (`cellFormula`, padrão `true`).
  final bool cellFormula;

  /// Gera `cell.h` com o texto rico em HTML (`cellHTML`).
  final bool cellHTML;

  /// Guarda o formato numérico em `cell.z` mesmo quando é `General`
  /// (`cellNF`).
  final bool cellNF;

  /// Gera o texto formatado `cell.w` (`cellText`, padrão `true`).
  final bool cellText;

  /// Datas como `DateTime` (`t: 'd'`) em vez de números de série
  /// (`cellDates`).
  final bool cellDates;

  /// Guarda informações de estilo em `cell.s` (`cellStyles`).
  final bool cellStyles;

  /// Formato usado para datas sem formato próprio (`dateNF`).
  final String? dateNF;

  /// Cria células vazias (`t: 'z'`) para células sem valor (`sheetStubs`).
  final bool sheetStubs;

  /// Lê no máximo esse número de linhas por planilha; 0 = todas
  /// (`sheetRows`).
  final int sheetRows;

  /// Lê só os nomes das planilhas (`bookSheets`).
  final bool bookSheets;

  /// Lê só as propriedades do documento (`bookProps`).
  final bool bookProps;

  /// Lê só estas planilhas: nome, índice ou lista de nomes/índices
  /// (`sheets`).
  final Object? sheets;

  /// CSV/texto: não converte números e datas, mantém tudo como texto (`raw`).
  final bool raw;

  /// CSV: separador de campos; `null` detecta (`FS`).
  final String? fs;

  /// Lança erro em vez de ignorar construções não suportadas (`WTF`).
  final bool wtf;

  const ReadOptions({
    this.cellFormula = true,
    this.cellHTML = true,
    this.cellNF = false,
    this.cellText = true,
    this.cellDates = false,
    this.cellStyles = false,
    this.dateNF,
    this.sheetStubs = false,
    this.sheetRows = 0,
    this.bookSheets = false,
    this.bookProps = false,
    this.sheets,
    this.raw = false,
    this.fs,
    this.wtf = false,
  });

  /// A planilha [index] de nome [name] deve ser lida?
  bool wantsSheet(int index, String name) {
    final s = sheets;
    if (s == null) return true;
    if (s is int) return s == index;
    if (s is String) return s == name;
    if (s is Iterable) {
      for (final x in s) {
        if (x == index || x == name) return true;
      }
      return false;
    }
    return true;
  }
}

/// Formatos de saída suportados por [XLSX.write].
enum BookType {
  xlsx,
  xlsm,
  ods,
  fods,
  csv,
  txt,
  html;

  static BookType parse(String s) => switch (s.toLowerCase()) {
        'xlsx' => xlsx,
        'xlsm' => xlsm,
        'ods' => ods,
        'fods' => fods,
        'csv' => csv,
        'txt' || 'tsv' => txt,
        'html' || 'htm' => html,
        _ => throw ArgumentError('Formato de saída não suportado: $s'),
      };

  /// Formatos de uma planilha só (usam [WriteOptions.sheet]).
  bool get singleSheet => this == csv || this == txt || this == html;
}

/// Opções de [XLSX.write] (`WritingOptions` do SheetJS).
class WriteOptions {
  /// Formato (`bookType`), padrão `xlsx`.
  final BookType bookType;

  /// Planilha usada nos formatos de uma planilha só: nome ou índice
  /// (`sheet`).
  final Object? sheet;

  /// Comprime as partes do ZIP (`compression`). Ao contrário do SheetJS, o
  /// padrão é `true`: a compressão é rápida e reduz muito o arquivo.
  final bool compression;

  /// Nível do DEFLATE (1 a 9).
  final int compressionLevel;

  /// XLSX: textos em tabela compartilhada (`bookSST`).
  final bool bookSST;

  /// Grava datas como `t: 'd'` quando o formato suporta (`cellDates`).
  final bool cellDates;

  /// Ignora erros de célula ao escrever (`ignoreEC`), padrão `true`.
  final bool ignoreEC;

  /// CSV: separador de campos (`FS`).
  final String fs;

  /// CSV: separador de linhas (`RS`).
  final String rs;

  /// CSV: remove separadores no fim das linhas (`strip`).
  final bool strip;

  /// CSV: mantém linhas em branco (`blankrows`).
  final bool blankrows;

  /// CSV: grava BOM UTF-8 no começo.
  final bool bom;

  const WriteOptions({
    this.bookType = BookType.xlsx,
    this.sheet,
    this.compression = true,
    this.compressionLevel = 6,
    this.bookSST = false,
    this.cellDates = false,
    this.ignoreEC = true,
    this.fs = ',',
    this.rs = '\n',
    this.strip = false,
    this.blankrows = true,
    this.bom = false,
  });
}
