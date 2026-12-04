/// Pasta de trabalho, equivalente ao objeto `Workbook` do SheetJS.
library;

import 'worksheet.dart';

/// Nome definido (`wb.Workbook.Names[i]`).
class DefinedName {
  /// Nome (`Name`).
  String name;

  /// Referência ou fórmula (`Ref`), como `Planilha1!$A$1:$B$5`.
  String ref;

  /// Índice da planilha quando o nome é local (`Sheet`); `null` = global.
  int? sheet;

  /// Comentário (`Comment`).
  String? comment;

  /// Oculto (`Hidden`).
  bool hidden;

  DefinedName(this.name, this.ref, {this.sheet, this.comment, this.hidden = false});

  @override
  String toString() => 'DefinedName($name = $ref${sheet == null ? '' : ' @$sheet'})';
}

/// Propriedades de cada planilha (`wb.Workbook.Sheets[i]`).
class SheetProps {
  /// Visibilidade (`Hidden`): 0 = visível, 1 = oculta, 2 = "muito oculta".
  int hidden;

  /// Nome de código VBA (`CodeName`).
  String? codeName;

  SheetProps({this.hidden = 0, this.codeName});
}

/// Propriedades da pasta (`wb.Workbook.WBProps`).
class WorkbookProps {
  /// Sistema de datas de 1904 (`date1904`).
  bool date1904;

  /// Nome de código VBA (`CodeName`).
  String? codeName;

  WorkbookProps({this.date1904 = false, this.codeName});
}

/// Dados da pasta além das planilhas (`wb.Workbook`).
class WorkbookInfo {
  /// Nomes definidos (`Names`).
  final List<DefinedName> names;

  /// Propriedades por planilha (`Sheets`), na ordem de [WorkBook.sheetNames].
  final List<SheetProps> sheets;

  /// Propriedades da pasta (`WBProps`).
  final WorkbookProps props;

  WorkbookInfo({List<DefinedName>? names, List<SheetProps>? sheets, WorkbookProps? props})
      : names = names ?? [],
        sheets = sheets ?? [],
        props = props ?? WorkbookProps();
}

/// Propriedades do documento (`wb.Props`).
class DocumentProperties {
  String? title;
  String? subject;
  String? author;
  String? manager;
  String? company;
  String? category;
  String? keywords;
  String? comments;
  String? lastAuthor;
  DateTime? createdDate;
  DateTime? modifiedDate;
  String? application;
  String? appVersion;

  DocumentProperties({
    this.title,
    this.subject,
    this.author,
    this.manager,
    this.company,
    this.category,
    this.keywords,
    this.comments,
    this.lastAuthor,
    this.createdDate,
    this.modifiedDate,
    this.application,
    this.appVersion,
  });
}

/// Pasta de trabalho.
class WorkBook {
  /// Nomes das planilhas, na ordem (`SheetNames`).
  final List<String> sheetNames;

  /// Planilhas por nome (`Sheets`).
  final Map<String, WorkSheet> sheets;

  /// Nomes definidos e propriedades (`Workbook`).
  WorkbookInfo workbook;

  /// Propriedades do documento (`Props`).
  DocumentProperties? props;

  /// Propriedades personalizadas (`Custprops`).
  Map<String, Object?>? custprops;

  /// Formato de origem (`bookType`): `xlsx`, `ods`, `fods`, `csv`...
  String? bookType;

  WorkBook({List<String>? sheetNames, Map<String, WorkSheet>? sheets, WorkbookInfo? workbook})
      : sheetNames = sheetNames ?? [],
        sheets = sheets ?? {},
        workbook = workbook ?? WorkbookInfo();

  /// Planilha pelo nome ou pelo índice.
  WorkSheet? sheet(Object nameOrIndex) {
    if (nameOrIndex is int) {
      if (nameOrIndex < 0 || nameOrIndex >= sheetNames.length) return null;
      return sheets[sheetNames[nameOrIndex]];
    }
    return sheets[nameOrIndex];
  }

  /// Propriedades da planilha [index], criando as que faltam.
  SheetProps sheetProps(int index) {
    while (workbook.sheets.length <= index) {
      workbook.sheets.add(SheetProps());
    }
    return workbook.sheets[index];
  }

  @override
  String toString() => 'WorkBook($sheetNames)';
}
