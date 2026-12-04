/// Workbook, equivalent to SheetJS's `Workbook` object.
library;

import 'worksheet.dart';

/// Defined name (`wb.Workbook.Names[i]`).
class DefinedName {
  /// Name (`Name`).
  String name;

  /// Reference or formula (`Ref`), such as `Sheet1!$A$1:$B$5`.
  String ref;

  /// Sheet index when the name is local (`Sheet`); `null` = global.
  int? sheet;

  /// Comment (`Comment`).
  String? comment;

  /// Hidden (`Hidden`).
  bool hidden;

  DefinedName(this.name, this.ref, {this.sheet, this.comment, this.hidden = false});

  @override
  String toString() => 'DefinedName($name = $ref${sheet == null ? '' : ' @$sheet'})';
}

/// Per-sheet properties (`wb.Workbook.Sheets[i]`).
class SheetProps {
  /// Visibility (`Hidden`): 0 = visible, 1 = hidden, 2 = "very hidden".
  int hidden;

  /// VBA code name (`CodeName`).
  String? codeName;

  SheetProps({this.hidden = 0, this.codeName});
}

/// Workbook properties (`wb.Workbook.WBProps`).
class WorkbookProps {
  /// 1904 date system (`date1904`).
  bool date1904;

  /// VBA code name (`CodeName`).
  String? codeName;

  WorkbookProps({this.date1904 = false, this.codeName});
}

/// Workbook data beyond the sheets (`wb.Workbook`).
class WorkbookInfo {
  /// Defined names (`Names`).
  final List<DefinedName> names;

  /// Per-sheet properties (`Sheets`), in the order of [WorkBook.sheetNames].
  final List<SheetProps> sheets;

  /// Workbook properties (`WBProps`).
  final WorkbookProps props;

  WorkbookInfo({List<DefinedName>? names, List<SheetProps>? sheets, WorkbookProps? props})
      : names = names ?? [],
        sheets = sheets ?? [],
        props = props ?? WorkbookProps();
}

/// Document properties (`wb.Props`).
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

/// A workbook.
class WorkBook {
  /// Sheet names, in order (`SheetNames`).
  final List<String> sheetNames;

  /// Sheets by name (`Sheets`).
  final Map<String, WorkSheet> sheets;

  /// Defined names and properties (`Workbook`).
  WorkbookInfo workbook;

  /// Document properties (`Props`).
  DocumentProperties? props;

  /// Custom properties (`Custprops`).
  Map<String, Object?>? custprops;

  /// Source format (`bookType`): `xlsx`, `ods`, `fods`, `csv`...
  String? bookType;

  WorkBook({List<String>? sheetNames, Map<String, WorkSheet>? sheets, WorkbookInfo? workbook})
      : sheetNames = sheetNames ?? [],
        sheets = sheets ?? {},
        workbook = workbook ?? WorkbookInfo();

  /// Sheet by name or by index.
  WorkSheet? sheet(Object nameOrIndex) {
    if (nameOrIndex is int) {
      if (nameOrIndex < 0 || nameOrIndex >= sheetNames.length) return null;
      return sheets[sheetNames[nameOrIndex]];
    }
    return sheets[nameOrIndex];
  }

  /// Properties of sheet [index], creating any that are missing.
  SheetProps sheetProps(int index) {
    while (workbook.sheets.length <= index) {
      workbook.sheets.add(SheetProps());
    }
    return workbook.sheets[index];
  }

  @override
  String toString() => 'WorkBook($sheetNames)';
}
