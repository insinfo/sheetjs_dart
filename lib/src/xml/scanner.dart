/// Leitor de tags XML por varredura, sem montar árvore nem usar RegExp.
///
/// Faz o papel do `xlmlregex`/`parsexmltag` do SheetJS, mas em um único passo
/// sobre o texto: cada chamada a [XmlScanner.next] avança até a próxima tag e
/// expõe posições; nome e atributos só viram `String` quando pedidos.
library;

import 'escape.dart';

/// Texto de [start, end) de [s] sem marcação: decodifica entidades, descarta
/// comentários/PIs e mantém o conteúdo de CDATA literal.
String xmlText(String s, int start, int end) {
  final lt = s.indexOf('<', start);
  if (lt < 0 || lt >= end) return unescapeXml(s, start, end);
  final b = StringBuffer();
  var i = start;
  while (i < end) {
    final p = s.indexOf('<', i);
    if (p < 0 || p >= end) {
      b.write(unescapeXml(s, i, end));
      break;
    }
    if (p > i) b.write(unescapeXml(s, i, p));
    if (s.startsWith('<![CDATA[', p)) {
      final q = s.indexOf(']]>', p + 9);
      final qe = q < 0 || q > end ? end : q;
      b.write(s.substring(p + 9, qe));
      i = qe + 3;
    } else if (s.startsWith('<!--', p)) {
      final q = s.indexOf('-->', p + 4);
      i = q < 0 ? end : q + 3;
    } else {
      final q = s.indexOf('>', p + 1);
      i = q < 0 ? end : q + 1;
    }
  }
  return b.toString();
}

/// Tipo do token atual.
enum XmlTokenKind {
  /// `<a ...>`
  start,

  /// `</a>`
  end,

  /// `<a .../>`
  empty,

  /// Comentário, instrução de processamento, CDATA ou DOCTYPE (só com
  /// `reportSpecial`).
  special,
}

class XmlScanner {
  /// Texto XML completo.
  final String src;

  /// Devolve também comentários, PIs, CDATA e DOCTYPE como [XmlTokenKind.special].
  final bool reportSpecial;

  int _pos;

  /// Tipo do token atual.
  XmlTokenKind kind = XmlTokenKind.start;

  /// Posição do `<` da tag atual.
  int tagStart = 0;

  /// Posição logo depois do `>` da tag atual.
  int tagEnd = 0;

  /// Fim da tag anterior: o texto entre tags é `[prevEnd, tagStart)`.
  int prevEnd = 0;

  /// Início e fim do nome qualificado (`table:table-cell`).
  int nameStart = 0, nameEnd = 0;

  /// Início do nome local (depois do `:`).
  int localStart = 0;

  /// Fim dos atributos (antes de `/>` ou `>`).
  int _attrEnd = 0;

  XmlScanner(this.src, {this.reportSpecial = false, int start = 0}) : _pos = start;

  /// Posição de leitura atual.
  int get position => _pos;
  set position(int p) => _pos = p;

  bool get isStart => kind == XmlTokenKind.start;
  bool get isEnd => kind == XmlTokenKind.end;
  bool get isEmpty => kind == XmlTokenKind.empty;

  /// Abre um elemento (com ou sem conteúdo).
  bool get opens => kind == XmlTokenKind.start || kind == XmlTokenKind.empty;

  /// Avança para a próxima tag. Devolve `false` no fim do texto.
  bool next() {
    final s = src;
    final n = s.length;
    prevEnd = tagEnd;
    var i = _pos;
    while (true) {
      final lt = s.indexOf('<', i);
      if (lt < 0 || lt + 1 >= n) {
        _pos = n;
        tagStart = tagEnd = n;
        return false;
      }
      final c1 = s.codeUnitAt(lt + 1);
      if (c1 == 33 /* ! */ || c1 == 63 /* ? */) {
        final end = _specialEnd(lt);
        if (reportSpecial) {
          kind = XmlTokenKind.special;
          tagStart = lt;
          tagEnd = end;
          nameStart = nameEnd = localStart = lt;
          _pos = end;
          return true;
        }
        i = end;
        continue;
      }
      tagStart = lt;
      var j = lt + 1;
      if (c1 == 47 /* / */) {
        kind = XmlTokenKind.end;
        j++;
      } else {
        kind = XmlTokenKind.start;
      }
      nameStart = j;
      localStart = j;
      // nome
      while (j < n) {
        final c = s.codeUnitAt(j);
        if (c == 32 || c == 62 || c == 47 || c == 9 || c == 10 || c == 13) break;
        if (c == 58) localStart = j + 1;
        j++;
      }
      nameEnd = j;
      // fim da tag, respeitando aspas
      while (j < n) {
        final c = s.codeUnitAt(j);
        if (c == 62) break;
        if (c == 34 || c == 39) {
          final q = s.indexOf(String.fromCharCode(c), j + 1);
          j = q < 0 ? n : q + 1;
          continue;
        }
        j++;
      }
      if (j >= n) throw FormatException('Tag XML sem fim', s, lt);
      if (kind == XmlTokenKind.start && s.codeUnitAt(j - 1) == 47) {
        kind = XmlTokenKind.empty;
        _attrEnd = j - 1;
      } else {
        _attrEnd = j;
      }
      tagEnd = j + 1;
      _pos = tagEnd;
      return true;
    }
  }

  int _specialEnd(int lt) {
    final s = src;
    if (s.startsWith('<!--', lt)) {
      final e = s.indexOf('-->', lt + 4);
      return e < 0 ? s.length : e + 3;
    }
    if (s.startsWith('<![CDATA[', lt)) {
      final e = s.indexOf(']]>', lt + 9);
      return e < 0 ? s.length : e + 3;
    }
    if (s.codeUnitAt(lt + 1) == 63) {
      final e = s.indexOf('?>', lt + 2);
      return e < 0 ? s.length : e + 2;
    }
    // <!DOCTYPE ... [ ... ]>
    var depth = 0;
    for (var j = lt + 2; j < s.length; j++) {
      final c = s.codeUnitAt(j);
      if (c == 91) depth++;
      if (c == 93) depth--;
      if (c == 62 && depth <= 0) return j + 1;
    }
    return s.length;
  }

  /// Nome qualificado da tag atual.
  String get name => src.substring(nameStart, nameEnd);

  /// Nome local (sem prefixo).
  String get localName => src.substring(localStart, nameEnd);

  /// O nome qualificado é [qname]? Não aloca.
  bool nameIs(String qname) =>
      nameEnd - nameStart == qname.length && src.startsWith(qname, nameStart);

  /// O nome local é [local]? Não aloca.
  bool localIs(String local) =>
      nameEnd - localStart == local.length && src.startsWith(local, localStart);

  /// Texto bruto da tag atual, de `<` a `>`.
  String get raw => src.substring(tagStart, tagEnd);

  /// Valor (já decodificado) do atributo de nome qualificado [qname].
  String? attr(String qname) {
    final s = src;
    var i = nameEnd;
    final e = _attrEnd;
    final qn = qname.length;
    while (i < e) {
      var c = s.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        i++;
        continue;
      }
      final ns = i;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 61 || c == 32 || c == 9 || c == 10 || c == 13) break;
        i++;
      }
      final ne = i;
      while (i < e && s.codeUnitAt(i) != 61) {
        i++;
      }
      i++;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 34 || c == 39) break;
        i++;
      }
      if (i >= e) return null;
      final q = s.indexOf(String.fromCharCode(c), i + 1);
      if (q < 0) return null;
      if (ne - ns == qn && s.startsWith(qname, ns)) return unescapeXml(s, i + 1, q);
      i = q + 1;
    }
    return null;
  }

  /// Valor do primeiro atributo cujo nome local é [local], com qualquer prefixo.
  String? attrLocal(String local) {
    final s = src;
    var i = nameEnd;
    final e = _attrEnd;
    final ln = local.length;
    while (i < e) {
      var c = s.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        i++;
        continue;
      }
      final ns = i;
      var ls = i;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 61 || c == 32 || c == 9 || c == 10 || c == 13) break;
        if (c == 58) ls = i + 1;
        i++;
      }
      final ne = i;
      while (i < e && s.codeUnitAt(i) != 61) {
        i++;
      }
      i++;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 34 || c == 39) break;
        i++;
      }
      if (i >= e) return null;
      final q = s.indexOf(String.fromCharCode(c), i + 1);
      if (q < 0) return null;
      if (ne - ls == ln && s.startsWith(local, ls) && !(ls == ns + 6 && s.startsWith('xmlns:', ns))) {
        return unescapeXml(s, i + 1, q);
      }
      i = q + 1;
    }
    return null;
  }

  /// Todos os atributos, na ordem, com nomes qualificados e valores
  /// decodificados.
  void forEachAttr(void Function(String name, String value) f) {
    final s = src;
    var i = nameEnd;
    final e = _attrEnd;
    while (i < e) {
      var c = s.codeUnitAt(i);
      if (c == 32 || c == 9 || c == 10 || c == 13) {
        i++;
        continue;
      }
      final ns = i;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 61 || c == 32 || c == 9 || c == 10 || c == 13) break;
        i++;
      }
      final ne = i;
      while (i < e && s.codeUnitAt(i) != 61) {
        i++;
      }
      i++;
      while (i < e) {
        c = s.codeUnitAt(i);
        if (c == 34 || c == 39) break;
        i++;
      }
      if (i >= e) return;
      final q = s.indexOf(String.fromCharCode(c), i + 1);
      if (q < 0) return;
      f(s.substring(ns, ne), unescapeXml(s, i + 1, q));
      i = q + 1;
    }
  }

  /// Atributos como mapa. Com [local], as chaves ficam sem prefixo (como o
  /// `parsexmltag` do SheetJS); a primeira ocorrência de cada nome vence.
  Map<String, String> attrs({bool local = false}) {
    final m = <String, String>{};
    forEachAttr((k, v) {
      if (local) {
        if (k.startsWith('xmlns')) return;
        final i = k.indexOf(':');
        if (i >= 0) k = k.substring(i + 1);
      }
      m.putIfAbsent(k, () => v);
    });
    return m;
  }

  /// Texto decodificado de [from] até o início da tag atual. Comentários e PIs
  /// no meio são descartados; o conteúdo de CDATA é mantido literal.
  String textSince(int from) => xmlText(src, from, tagStart);

  /// Pula o conteúdo do elemento atual até o fechamento correspondente.
  /// Devolve a posição do `<` da tag de fechamento.
  int skipElement() {
    if (kind != XmlTokenKind.start) return tagStart;
    var depth = 1;
    while (next()) {
      if (kind == XmlTokenKind.start) {
        depth++;
      } else if (kind == XmlTokenKind.end) {
        if (--depth == 0) return tagStart;
      }
    }
    return src.length;
  }
}
