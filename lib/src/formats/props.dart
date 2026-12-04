/// Document properties: `meta.xml` (ODS) and `docProps/core.xml` /
/// `docProps/app.xml` (XLSX), like SheetJS `bits/33_coreprops.js` and
/// `bits/34_extprops.js`.
library;

import '../model/workbook.dart';
import '../ssf/dates.dart';
import '../xml/escape.dart';
import '../xml/scanner.dart';

export '../utils/text.dart' show utf8DecodeBom;

/// Reads the ODS `meta.xml` (or the `<office:meta>` of a FODS file).
DocumentProperties parseOdsMeta(String xml) {
  final p = DocumentProperties();
  final sc = XmlScanner(xml);
  var from = 0;
  while (sc.next()) {
    if (sc.isStart) {
      from = sc.tagEnd;
      continue;
    }
    if (!sc.isEnd) continue;
    final text = sc.textSince(from);
    switch (sc.name) {
      case 'dc:title':
        p.title = text;
      case 'dc:subject':
        p.subject = text;
      case 'dc:description':
        p.comments = text;
      case 'meta:keyword':
        p.keywords = p.keywords == null ? text : '${p.keywords}, $text';
      case 'meta:initial-creator':
        p.author = text;
      case 'dc:creator':
        p.lastAuthor = text;
      case 'meta:creation-date':
        p.createdDate = parseIsoDate(text);
      case 'dc:date':
        p.modifiedDate = parseIsoDate(text);
      case 'meta:generator':
        p.application = text;
    }
  }
  return p;
}

/// Reads the XLSX `docProps/core.xml`.
DocumentProperties parseCoreProps(String xml, [DocumentProperties? into]) {
  final p = into ?? DocumentProperties();
  final sc = XmlScanner(xml);
  var from = 0;
  while (sc.next()) {
    if (sc.isStart) {
      from = sc.tagEnd;
      continue;
    }
    if (!sc.isEnd) continue;
    final text = sc.textSince(from);
    switch (sc.localName) {
      case 'title':
        p.title = text;
      case 'subject':
        p.subject = text;
      case 'creator':
        p.author = text;
      case 'keywords':
        p.keywords = text;
      case 'description':
        p.comments = text;
      case 'lastModifiedBy':
        p.lastAuthor = text;
      case 'created':
        p.createdDate = parseIsoDate(text);
      case 'modified':
        p.modifiedDate = parseIsoDate(text);
      case 'category':
        p.category = text;
    }
  }
  return p;
}

/// Reads the XLSX `docProps/app.xml`.
DocumentProperties parseExtProps(String xml, [DocumentProperties? into]) {
  final p = into ?? DocumentProperties();
  final sc = XmlScanner(xml);
  var from = 0;
  while (sc.next()) {
    if (sc.isStart) {
      from = sc.tagEnd;
      continue;
    }
    if (!sc.isEnd) continue;
    switch (sc.localName) {
      case 'Application':
        p.application = sc.textSince(from);
      case 'AppVersion':
        p.appVersion = sc.textSince(from);
      case 'Company':
        p.company = sc.textSince(from);
      case 'Manager':
        p.manager = sc.textSince(from);
    }
  }
  return p;
}

String _iso(DateTime d) {
  final u = d.isUtc ? d : DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${u.year.toString().padLeft(4, '0')}-${two(u.month)}-${two(u.day)}T${two(u.hour)}:${two(u.minute)}:${two(u.second)}Z';
}

/// ODS `meta.xml`.
String writeOdsMeta(DocumentProperties? p) {
  final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<office:document-meta '
      'xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
      'xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:xlink="http://www.w3.org/1999/xlink" office:version="1.2"><office:meta>'
      '<meta:generator>SheetJS Dart</meta:generator>');
  b.write(odsMetaBody(p));
  b.write('</office:meta></office:document-meta>');
  return b.toString();
}

/// Content of `<office:meta>` without the envelope (also used for FODS).
String odsMetaBody(DocumentProperties? p) {
  if (p == null) return '';
  final b = StringBuffer();
  void el(String tag, String? v) {
    if (v != null && v.isNotEmpty) b.write('<$tag>${escapeXmlText(v)}</$tag>');
  }

  el('dc:title', p.title);
  el('dc:subject', p.subject);
  el('dc:description', p.comments);
  el('meta:keyword', p.keywords);
  el('meta:initial-creator', p.author);
  el('dc:creator', p.lastAuthor);
  if (p.createdDate != null) el('meta:creation-date', _iso(p.createdDate!));
  if (p.modifiedDate != null) el('dc:date', _iso(p.modifiedDate!));
  return b.toString();
}

/// XLSX `docProps/core.xml`.
String writeCoreProps(DocumentProperties? p) {
  final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<cp:coreProperties '
      'xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" '
      'xmlns:dcmitype="http://purl.org/dc/dcmitype/" '
      'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">');
  if (p != null) {
    void el(String tag, String? v) {
      if (v != null && v.isNotEmpty) b.write('<$tag>${escapeXmlText(v)}</$tag>');
    }

    el('dc:title', p.title);
    el('dc:subject', p.subject);
    el('dc:creator', p.author);
    el('cp:keywords', p.keywords);
    el('dc:description', p.comments);
    el('cp:lastModifiedBy', p.lastAuthor);
    el('cp:category', p.category);
    if (p.createdDate != null) {
      b.write('<dcterms:created xsi:type="dcterms:W3CDTF">${_iso(p.createdDate!)}</dcterms:created>');
    }
    if (p.modifiedDate != null) {
      b.write('<dcterms:modified xsi:type="dcterms:W3CDTF">${_iso(p.modifiedDate!)}</dcterms:modified>');
    }
  }
  b.write('</cp:coreProperties>');
  return b.toString();
}

/// XLSX `docProps/app.xml`.
String writeExtProps(WorkBook wb) {
  final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Properties '
      'xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties" '
      'xmlns:vt="http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes">'
      '<Application>${escapeXmlText(wb.props?.application ?? 'SheetJS')}</Application>');
  final n = wb.sheetNames.length;
  b.write('<HeadingPairs><vt:vector size="2" baseType="variant"><vt:variant><vt:lpstr>Worksheets</vt:lpstr>'
      '</vt:variant><vt:variant><vt:i4>$n</vt:i4></vt:variant></vt:vector></HeadingPairs>');
  b.write('<TitlesOfParts><vt:vector size="$n" baseType="lpstr">');
  for (final s in wb.sheetNames) {
    b.write('<vt:lpstr>${escapeXmlText(s)}</vt:lpstr>');
  }
  b.write('</vt:vector></TitlesOfParts>');
  if (wb.props?.company != null) b.write('<Company>${escapeXmlText(wb.props!.company!)}</Company>');
  if (wb.props?.manager != null) b.write('<Manager>${escapeXmlText(wb.props!.manager!)}</Manager>');
  b.write('</Properties>');
  return b.toString();
}
