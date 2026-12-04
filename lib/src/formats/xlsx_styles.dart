/// `xl/styles.xml` for XLSX: writing (deduplicated tables of fonts, fills,
/// borders, cell formats and differential formats) and reading into
/// [CellStyle].
library;

import '../model/style.dart';
import '../ssf/ssf.dart';
import '../xml/escape.dart';
import '../xml/scanner.dart';

const String _defaultFont =
    '<font><sz val="11"/><color theme="1"/><name val="Calibri"/><family val="2"/><scheme val="minor"/></font>';

String _num(double v) => v == v.truncateToDouble() ? v.toInt().toString() : v.toString();

/// `<tag rgb|theme|indexed|auto .../>`.
String colorXml(String tag, SheetColor c) {
  final b = StringBuffer('<$tag');
  if (c.auto) b.write(' auto="1"');
  if (c.argb != null) b.write(' rgb="${c.argb}"');
  if (c.theme != null) b.write(' theme="${c.theme}"');
  if (c.indexed != null) b.write(' indexed="${c.indexed}"');
  if (c.tint != null) b.write(' tint="${c.tint}"');
  b.write('/>');
  return b.toString();
}

/// Style tables accumulated while the sheets are written.
class XlsxStyleWriter {
  /// Format code → numFmtId; ids below 164 are the built-in table.
  final Map<String, int> _numFmtIds = {};
  final Map<int, String> _customFmts = {};

  final List<String> _fonts = [_defaultFont];
  final Map<String, int> _fontIdx = {_defaultFont: 0};
  final List<String> _fills = [
    '<fill><patternFill patternType="none"/></fill>',
    '<fill><patternFill patternType="gray125"/></fill>',
  ];
  late final Map<String, int> _fillIdx = {_fills[0]: 0, _fills[1]: 1};
  static const String _emptyBorder = '<border><left/><right/><top/><bottom/><diagonal/></border>';
  final List<String> _borders = [_emptyBorder];
  final Map<String, int> _borderIdx = {_emptyBorder: 0};

  final List<String> _xfs = ['<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'];
  final Map<int, int> _xfByFmt = {0: 0};

  /// Style object → index in [_bases] (identity first: styles are usually
  /// shared by many cells).
  final Map<CellStyle, int> _baseByObject = Map.identity();
  final Map<String, int> _baseByKey = {};
  final List<String> _baseAttrs = [];
  final List<String> _baseChildren = [];
  final Map<int, int> _xfByBaseFmt = {};

  final List<String> _dxfs = [];
  final Map<String, int> _dxfIdx = {};

  XlsxStyleWriter() {
    final table = SSF.getTable();
    for (final e in table.entries) {
      _numFmtIds.putIfAbsent(e.value, () => e.key);
    }
  }

  /// numFmtId of [fmt], registering custom formats.
  int numFmtId(String fmt) {
    var id = _numFmtIds[fmt];
    if (id == null) {
      id = 164 + _customFmts.length;
      _numFmtIds[fmt] = id;
      _customFmts[id] = fmt;
    }
    return id;
  }

  /// Index in `cellXfs` for a cell with number format [fmt] and [style].
  int xf(String? fmt, CellStyle? style) {
    final f = fmt ?? style?.numFmt;
    final fid = f == null || f == 'General' ? 0 : numFmtId(f);
    if (style == null) {
      var x = _xfByFmt[fid];
      if (x == null) {
        x = _xfs.length;
        _xfs.add('<xf numFmtId="$fid" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>');
        _xfByFmt[fid] = x;
      }
      return x;
    }
    final base = _baseByObject[style] ??= _base(style);
    final key = base * 65536 + fid;
    var x = _xfByBaseFmt[key];
    if (x == null) {
      x = _xfs.length;
      final children = _baseChildren[base];
      _xfs.add('<xf numFmtId="$fid"${_baseAttrs[base]} xfId="0"${fid != 0 ? ' applyNumberFormat="1"' : ''}'
          '${children.isEmpty ? '/>' : '>$children</xf>'}');
      _xfByBaseFmt[key] = x;
    }
    return x;
  }

  int _base(CellStyle st) {
    final font = st.font == null ? 0 : _intern(_fonts, _fontIdx, fontXml(st.font!, full: true));
    final fill = st.fill == null || st.fill!.pattern == FillPattern.none
        ? 0
        : _intern(_fills, _fillIdx, fillXml(st.fill!, dxf: false));
    final border = st.border == null ? 0 : _intern(_borders, _borderIdx, borderXml(st.border!));
    final a = st.alignment;
    final align = a == null || a.isEmpty ? '' : alignmentXml(a);
    final prot = st.locked && !st.hidden
        ? ''
        : '<protection${st.locked ? '' : ' locked="0"'}${st.hidden ? ' hidden="1"' : ''}/>';
    final attrs = StringBuffer(' fontId="$font" fillId="$fill" borderId="$border"');
    if (font != 0) attrs.write(' applyFont="1"');
    if (fill != 0) attrs.write(' applyFill="1"');
    if (border != 0) attrs.write(' applyBorder="1"');
    if (align.isNotEmpty) attrs.write(' applyAlignment="1"');
    if (prot.isNotEmpty) attrs.write(' applyProtection="1"');
    final key = '$attrs|$align$prot';
    final known = _baseByKey[key];
    if (known != null) return known;
    _baseAttrs.add(attrs.toString());
    _baseChildren.add('$align$prot');
    return _baseByKey[key] = _baseAttrs.length - 1;
  }

  /// Index in `dxfs` (conditional formatting) for [style].
  int dxf(CellStyle style) {
    final b = StringBuffer('<dxf>');
    if (style.font != null) b.write(fontXml(style.font!, full: false));
    if (style.numFmt != null) {
      b.write('<numFmt numFmtId="${numFmtId(style.numFmt!)}" formatCode="${escapeXmlAttr(style.numFmt!)}"/>');
    }
    if (style.fill != null) b.write(fillXml(style.fill!, dxf: true));
    if (style.alignment != null && !style.alignment!.isEmpty) b.write(alignmentXml(style.alignment!));
    if (style.border != null) b.write(borderXml(style.border!));
    b.write('</dxf>');
    return _intern(_dxfs, _dxfIdx, b.toString());
  }

  static int _intern(List<String> list, Map<String, int> idx, String xml) {
    var i = idx[xml];
    if (i == null) {
      i = list.length;
      list.add(xml);
      idx[xml] = i;
    }
    return i;
  }

  /// `<font>`; with [full], missing fields take the workbook defaults.
  static String fontXml(CellFont f, {required bool full}) {
    final b = StringBuffer('<font>');
    if (f.bold) b.write('<b/>');
    if (f.italic) b.write('<i/>');
    if (f.strike) b.write('<strike/>');
    final u = f.underline;
    if (u != null && u != Underline.none) b.write(u == Underline.single ? '<u/>' : '<u val="${u.xml}"/>');
    if (f.verticalAlign != null) b.write('<vertAlign val="${f.verticalAlign!.name}"/>');
    if (f.size != null || full) b.write('<sz val="${_num(f.size ?? 11)}"/>');
    if (f.color != null) {
      b.write(colorXml('color', f.color!));
    } else if (full) {
      b.write('<color theme="1"/>');
    }
    if (f.name != null || full) b.write('<name val="${escapeXmlAttr(f.name ?? 'Calibri')}"/>');
    final family = f.family ?? (f.name == null && full ? 2 : null);
    if (family != null) b.write('<family val="$family"/>');
    final scheme = f.scheme ?? (f.name == null && full ? 'minor' : null);
    if (scheme != null) b.write('<scheme val="$scheme"/>');
    b.write('</font>');
    return b.toString();
  }

  /// `<fill>`. In a dxf the solid color goes in `bgColor`, as Excel writes it.
  static String fillXml(CellFill f, {required bool dxf}) {
    final b = StringBuffer('<fill><patternFill');
    if (dxf && f.pattern == FillPattern.solid) {
      b.write('>');
      final c = f.fgColor ?? f.bgColor;
      if (c != null) b.write(colorXml('bgColor', c));
    } else {
      b.write(' patternType="${f.pattern.name}">');
      if (f.fgColor != null) b.write(colorXml('fgColor', f.fgColor!));
      if (f.bgColor != null) {
        b.write(colorXml('bgColor', f.bgColor!));
      } else if (f.pattern == FillPattern.solid) {
        b.write('<bgColor indexed="64"/>');
      }
    }
    b.write('</patternFill></fill>');
    return b.toString();
  }

  static String borderXml(CellBorder br) {
    final b = StringBuffer('<border');
    if (br.diagonalUp) b.write(' diagonalUp="1"');
    if (br.diagonalDown) b.write(' diagonalDown="1"');
    b.write('>');
    void side(String tag, BorderSide? s) {
      if (s == null || s.style == BorderStyle.none) {
        b.write('<$tag/>');
        return;
      }
      b.write('<$tag style="${s.style.xml}">');
      b.write(colorXml('color', s.color ?? const SheetColor.indexed(64)));
      b.write('</$tag>');
    }

    side('left', br.left);
    side('right', br.right);
    side('top', br.top);
    side('bottom', br.bottom);
    side('diagonal', br.diagonal);
    b.write('</border>');
    return b.toString();
  }

  static String alignmentXml(CellAlignment a) {
    final b = StringBuffer('<alignment');
    if (a.horizontal != null) b.write(' horizontal="${a.horizontal!.name}"');
    if (a.vertical != null) b.write(' vertical="${a.vertical!.name}"');
    if (a.textRotation != null) b.write(' textRotation="${a.textRotation}"');
    if (a.wrapText) b.write(' wrapText="1"');
    if (a.indent != null) b.write(' indent="${a.indent}"');
    if (a.shrinkToFit) b.write(' shrinkToFit="1"');
    b.write('/>');
    return b.toString();
  }

  /// The complete `styles.xml`.
  String xml(String header, String ns) {
    final b = StringBuffer('$header<styleSheet xmlns="$ns">');
    if (_customFmts.isNotEmpty) {
      b.write('<numFmts count="${_customFmts.length}">');
      _customFmts.forEach((id, code) {
        b.write('<numFmt numFmtId="$id" formatCode="${escapeXmlAttr(code)}"/>');
      });
      b.write('</numFmts>');
    }
    void list(String tag, List<String> items) {
      b.write('<$tag count="${items.length}">');
      items.forEach(b.write);
      b.write('</$tag>');
    }

    list('fonts', _fonts);
    list('fills', _fills);
    list('borders', _borders);
    b.write('<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>');
    list('cellXfs', _xfs);
    b.write('<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>');
    if (_dxfs.isEmpty) {
      b.write('<dxfs count="0"/>');
    } else {
      list('dxfs', _dxfs);
    }
    b.write('<tableStyles count="0" defaultTableStyle="TableStyleMedium9" defaultPivotStyle="PivotStyleMedium4"/>'
        '</styleSheet>');
    return b.toString();
  }
}

/// Styles read from `styles.xml`.
class XlsxStyles {
  final Map<int, String> numFmts = {};

  /// numFmtId of each `cellXfs` entry.
  final List<int> xfNumFmt = [];

  final List<CellFont> fonts = [];
  final List<CellFill?> fills = [];
  final List<CellBorder?> borders = [];
  final List<_Xf> _xfs = [];
  final List<CellStyle?> _styleCache = [];

  /// Differential formats (conditional formatting), without the number
  /// format resolved through the built-in table.
  final List<CellStyle> dxfs = [];

  /// [CellStyle] of `cellXfs[index]` (shared between cells), or `null` for
  /// the default style. [fmtOf] resolves the number format id.
  CellStyle? styleOf(int index, String Function(int) fmtOf) {
    if (index < 0 || index >= _xfs.length) return null;
    while (_styleCache.length <= index) {
      _styleCache.add(null);
    }
    final cached = _styleCache[index];
    if (cached != null) return cached;
    final x = _xfs[index];
    final font = x.font >= 0 && x.font < fonts.length && x.font != 0 ? fonts[x.font] : null;
    final fill = x.fill >= 0 && x.fill < fills.length ? fills[x.fill] : null;
    final border = x.border >= 0 && x.border < borders.length ? borders[x.border] : null;
    final fmt = x.numFmt == 0 ? null : fmtOf(x.numFmt);
    if (font == null && fill == null && border == null && x.alignment == null && fmt == null && x.locked && !x.hidden) {
      return null;
    }
    return _styleCache[index] = CellStyle(
      font: font,
      fill: fill,
      border: border,
      alignment: x.alignment,
      numFmt: fmt,
      locked: x.locked,
      hidden: x.hidden,
    );
  }
}

class _Xf {
  int numFmt = 0, font = 0, fill = 0, border = 0;
  CellAlignment? alignment;
  bool locked = true, hidden = false;
}

SheetColor? readXlsxColor(XmlScanner sc) {
  final rgb = sc.attr('rgb');
  if (rgb != null && (rgb.length == 6 || rgb.length == 8)) {
    try {
      return SheetColor(rgb);
    } catch (_) {
      return null;
    }
  }
  final tint = double.tryParse(sc.attr('tint') ?? '');
  final theme = int.tryParse(sc.attr('theme') ?? '');
  if (theme != null) return SheetColor.theme(theme, tint: tint == 0 ? null : tint);
  final indexed = int.tryParse(sc.attr('indexed') ?? '');
  if (indexed != null) return SheetColor.indexed(indexed);
  if (parseXmlBool(sc.attr('auto'))) return const SheetColor.automatic();
  return null;
}

bool _boolAttr(XmlScanner sc, [String name = 'val']) {
  final v = sc.attr(name);
  return v == null || parseXmlBool(v);
}

/// Reads `styles.xml`. With [full], also reads fonts, fills, borders,
/// alignment and protection (`cellStyles: true`).
XlsxStyles parseXlsxStyles(String xml, String Function(String) unescape, {required bool full}) {
  final st = XlsxStyles();
  final sc = XmlScanner(xml);
  var section = '';
  // current font / fill / border / xf / dxf under construction
  var fName = '', fSize = 0.0, fBold = false, fItalic = false, fStrike = false;
  Underline? fUnder;
  SheetColor? fColor;
  FontVerticalAlign? fVert;
  int? fFamily;
  String? fScheme;
  var hasName = false, hasSize = false;
  FillPattern? pType;
  SheetColor? pFg, pBg;
  var bSides = <String, BorderSide?>{};
  var bUp = false, bDown = false;
  String? bSide;
  BorderStyle? bStyle;
  SheetColor? bColor;
  _Xf? xf;
  CellFont? dFont;
  CellFill? dFill;
  CellBorder? dBorder;
  CellAlignment? dAlign;
  String? dFmt;

  void resetFont() {
    fName = '';
    fSize = 0;
    fBold = fItalic = fStrike = false;
    fUnder = null;
    fColor = null;
    fVert = null;
    fFamily = null;
    fScheme = null;
    hasName = hasSize = false;
  }

  CellFont buildFont() => CellFont(
        name: hasName ? fName : null,
        size: hasSize ? fSize : null,
        bold: fBold,
        italic: fItalic,
        strike: fStrike,
        underline: fUnder,
        color: fColor,
        verticalAlign: fVert,
        family: fFamily,
        scheme: fScheme,
      );

  CellFill? buildFill(bool dxf) {
    if (dxf) {
      // in a dxf, patternFill without a type is solid with the color in bgColor
      final c = pBg ?? pFg;
      if ((pType == null || pType == FillPattern.solid) && c != null) return CellFill.solid(c);
    }
    if (pType == null || pType == FillPattern.none) return null;
    return CellFill(pattern: pType, fgColor: pFg, bgColor: pBg == const SheetColor.indexed(64) ? null : pBg);
  }

  CellBorder? buildBorder() {
    if (bSides.values.every((s) => s == null) && !bUp && !bDown) return null;
    return CellBorder(
      left: bSides['left'],
      right: bSides['right'],
      top: bSides['top'],
      bottom: bSides['bottom'],
      diagonal: bSides['diagonal'],
      diagonalUp: bUp,
      diagonalDown: bDown,
    );
  }

  CellAlignment readAlign() => CellAlignment(
        horizontal: HorizontalAlign.fromXml(sc.attr('horizontal')),
        vertical: VerticalAlign.fromXml(sc.attr('vertical')),
        wrapText: parseXmlBool(sc.attr('wrapText')),
        shrinkToFit: parseXmlBool(sc.attr('shrinkToFit')),
        textRotation: int.tryParse(sc.attr('textRotation') ?? ''),
        indent: int.tryParse(sc.attr('indent') ?? ''),
      );

  final inDxf = <bool>[false];
  while (sc.next()) {
    final name = sc.localName;
    switch (name) {
      case 'numFmt':
        if (!sc.opens) break;
        final id = int.tryParse(sc.attr('numFmtId') ?? '');
        final code = sc.attr('formatCode');
        if (id != null && code != null) {
          if (inDxf[0]) {
            dFmt = unescape(code);
          } else {
            st.numFmts[id] = unescape(code);
          }
        }
      case 'fonts' || 'fills' || 'borders' || 'cellXfs' || 'dxfs' || 'cellStyleXfs':
        if (sc.isStart) section = name;
        if (sc.isEnd) section = '';
        if (name == 'dxfs') inDxf[0] = sc.isStart;
      case 'dxf':
        if (sc.isStart) {
          dFont = null;
          dFill = null;
          dBorder = null;
          dAlign = null;
          dFmt = null;
        } else if (sc.isEnd) {
          st.dxfs.add(CellStyle(font: dFont, fill: dFill, border: dBorder, alignment: dAlign, numFmt: dFmt));
        } else if (sc.isEmpty) {
          st.dxfs.add(const CellStyle());
        }
      case 'xf':
        if (section != 'cellXfs') break;
        if (sc.opens) {
          final x = _Xf()
            ..numFmt = int.tryParse(sc.attr('numFmtId') ?? '0') ?? 0
            ..font = int.tryParse(sc.attr('fontId') ?? '0') ?? 0
            ..fill = int.tryParse(sc.attr('fillId') ?? '0') ?? 0
            ..border = int.tryParse(sc.attr('borderId') ?? '0') ?? 0;
          st.xfNumFmt.add(x.numFmt);
          if (full) st._xfs.add(x);
          xf = sc.isStart ? x : null;
        } else if (sc.isEnd) {
          xf = null;
        }
      case 'alignment':
        if (!full || !sc.opens) break;
        if (section == 'cellXfs' && xf != null) {
          final a = readAlign();
          if (!a.isEmpty) xf.alignment = a;
        } else if (section == 'dxfs') {
          dAlign = readAlign();
        }
      case 'protection':
        if (!full || !sc.opens || section != 'cellXfs' || xf == null) break;
        xf.locked = sc.attr('locked') == null || parseXmlBool(sc.attr('locked'));
        xf.hidden = parseXmlBool(sc.attr('hidden'));
      case 'font':
        if (!full || (section != 'fonts' && section != 'dxfs')) break;
        if (sc.isStart) {
          resetFont();
        } else if (sc.isEnd || sc.isEmpty) {
          if (sc.isEmpty) resetFont();
          if (section == 'fonts') {
            st.fonts.add(buildFont());
          } else {
            dFont = buildFont();
          }
        }
      case 'b':
        if (full && sc.opens) fBold = _boolAttr(sc);
      case 'i':
        if (full && sc.opens) fItalic = _boolAttr(sc);
      case 'strike':
        if (full && sc.opens) fStrike = _boolAttr(sc);
      case 'u':
        if (full && sc.opens) fUnder = Underline.fromXml(sc.attr('val') ?? 'single');
      case 'vertAlign':
        if (full && sc.opens) fVert = FontVerticalAlign.fromXml(sc.attr('val'));
      case 'sz':
        if (full && sc.opens) {
          final v = double.tryParse(sc.attr('val') ?? '');
          if (v != null) {
            fSize = v;
            hasSize = true;
          }
        }
      case 'name':
        if (full && sc.opens && sc.attr('val') != null) {
          fName = sc.attr('val')!;
          hasName = true;
        }
      case 'family':
        if (full && sc.opens) fFamily = int.tryParse(sc.attr('val') ?? '');
      case 'scheme':
        if (full && sc.opens) fScheme = sc.attr('val');
      case 'color':
        if (!full || !sc.opens) break;
        if (bSide != null) {
          bColor = readXlsxColor(sc);
        } else {
          fColor = readXlsxColor(sc);
        }
      case 'fill':
        if (!full || (section != 'fills' && section != 'dxfs')) break;
        if (sc.isStart) {
          pType = null;
          pFg = pBg = null;
        } else if (sc.isEnd || sc.isEmpty) {
          if (section == 'fills') {
            st.fills.add(sc.isEmpty ? null : buildFill(false));
          } else {
            dFill = buildFill(true);
          }
        }
      case 'patternFill':
        if (full && sc.opens) pType = FillPattern.fromXml(sc.attr('patternType'));
      case 'fgColor':
        if (full && sc.opens) pFg = readXlsxColor(sc);
      case 'bgColor':
        if (full && sc.opens) pBg = readXlsxColor(sc);
      case 'border':
        if (!full || (section != 'borders' && section != 'dxfs')) break;
        if (sc.opens) {
          bSides = {};
          bUp = parseXmlBool(sc.attr('diagonalUp'));
          bDown = parseXmlBool(sc.attr('diagonalDown'));
        }
        if (sc.isEnd || sc.isEmpty) {
          if (section == 'borders') {
            st.borders.add(buildBorder());
          } else {
            dBorder = buildBorder();
          }
        }
      case 'left' || 'right' || 'top' || 'bottom' || 'diagonal' || 'start' || 'end':
        if (!full || (section != 'borders' && section != 'dxfs')) break;
        final key = name == 'start' ? 'left' : (name == 'end' ? 'right' : name);
        if (sc.opens) {
          bStyle = BorderStyle.fromXml(sc.attr('style'));
          bColor = null;
          bSide = key;
        }
        if (sc.isEnd || sc.isEmpty) {
          bSides[key] = bStyle == null || bStyle == BorderStyle.none
              ? null
              : BorderSide(bStyle, bColor == const SheetColor.indexed(64) ? null : bColor);
          bSide = null;
        }
    }
  }
  return st;
}
