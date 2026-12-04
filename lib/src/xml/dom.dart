/// DOM XML leve, usada para editar documentos preservando o que não foi
/// tocado: ordem e prefixos dos atributos, comentários, PIs e espaços.
library;

import 'escape.dart';
import 'scanner.dart';

/// Nó da árvore.
sealed class XmlNode {
  XmlElement? parent;

  void writeTo(StringSink out);

  @override
  String toString() {
    final b = StringBuffer();
    writeTo(b);
    return b.toString();
  }
}

/// Texto (já decodificado).
final class XmlText extends XmlNode {
  String text;
  XmlText(this.text);

  @override
  void writeTo(StringSink out) => out.write(escapeXmlText(text));
}

/// Trecho mantido como está: comentário, PI, CDATA ou DOCTYPE.
final class XmlRaw extends XmlNode {
  final String raw;
  XmlRaw(this.raw);

  @override
  void writeTo(StringSink out) => out.write(raw);
}

/// Elemento.
final class XmlElement extends XmlNode {
  /// Nome qualificado (`table:table-cell`).
  String name;

  /// Nomes dos atributos, na ordem original.
  final List<String> attrNames;

  /// Valores dos atributos (decodificados), na mesma ordem de [attrNames].
  final List<String> attrValues;

  /// Filhos.
  final List<XmlNode> children;

  XmlElement(this.name, {Map<String, String>? attributes, List<XmlNode>? children})
      : attrNames = [],
        attrValues = [],
        children = [] {
    attributes?.forEach(setAttr);
    if (children != null) {
      for (final c in children) {
        append(c);
      }
    }
  }

  XmlElement._raw(this.name, this.attrNames, this.attrValues) : children = [];

  /// Nome local, sem prefixo.
  String get localName {
    final i = name.indexOf(':');
    return i < 0 ? name : name.substring(i + 1);
  }

  /// Valor do atributo, ou `null`.
  String? getAttr(String qname) {
    for (var i = 0; i < attrNames.length; i++) {
      if (attrNames[i] == qname) return attrValues[i];
    }
    return null;
  }

  /// Define o atributo (mantém a posição se já existir; senão, vai no fim).
  /// `null` remove.
  void setAttr(String qname, String? value) {
    for (var i = 0; i < attrNames.length; i++) {
      if (attrNames[i] == qname) {
        if (value == null) {
          attrNames.removeAt(i);
          attrValues.removeAt(i);
        } else {
          attrValues[i] = value;
        }
        return;
      }
    }
    if (value != null) {
      attrNames.add(qname);
      attrValues.add(value);
    }
  }

  /// Remove o atributo.
  void removeAttr(String qname) => setAttr(qname, null);

  /// Atributos como mapa (cópia).
  Map<String, String> get attributes =>
      {for (var i = 0; i < attrNames.length; i++) attrNames[i]: attrValues[i]};

  /// Acrescenta um filho no fim.
  void append(XmlNode node) {
    node.parent = this;
    children.add(node);
  }

  /// Insere um filho em [index].
  void insert(int index, XmlNode node) {
    node.parent = this;
    children.insert(index, node);
  }

  /// Insere [nodes] em [index].
  void insertAll(int index, Iterable<XmlNode> nodes) {
    final list = nodes.toList();
    for (final n in list) {
      n.parent = this;
    }
    children.insertAll(index, list);
  }

  /// Remove todos os filhos.
  void clear() {
    for (final c in children) {
      c.parent = null;
    }
    children.clear();
  }

  /// Filhos que são elementos.
  Iterable<XmlElement> get elements => children.whereType<XmlElement>();

  /// Filhos elementos com nome qualificado [qname].
  Iterable<XmlElement> elementsNamed(String qname) sync* {
    for (final c in children) {
      if (c is XmlElement && c.name == qname) yield c;
    }
  }

  /// Primeiro filho elemento com nome [qname].
  XmlElement? firstNamed(String qname) {
    for (final c in children) {
      if (c is XmlElement && c.name == qname) return c;
    }
    return null;
  }

  /// Descendentes (em profundidade) com nome [qname].
  Iterable<XmlElement> descendantsNamed(String qname) sync* {
    for (final c in children) {
      if (c is XmlElement) {
        if (c.name == qname) yield c;
        yield* c.descendantsNamed(qname);
      }
    }
  }

  /// Texto de todos os descendentes concatenado.
  String get innerText {
    final b = StringBuffer();
    void walk(XmlElement e) {
      for (final c in e.children) {
        if (c is XmlText) {
          b.write(c.text);
        } else if (c is XmlElement) {
          walk(c);
        }
      }
    }

    walk(this);
    return b.toString();
  }

  /// Cópia profunda.
  XmlElement deepCopy() {
    final e = XmlElement._raw(name, List.of(attrNames), List.of(attrValues));
    for (final c in children) {
      e.append(switch (c) {
        XmlElement() => c.deepCopy(),
        XmlText() => XmlText(c.text),
        XmlRaw() => XmlRaw(c.raw),
      });
    }
    return e;
  }

  @override
  void writeTo(StringSink out) {
    out.write('<');
    out.write(name);
    for (var i = 0; i < attrNames.length; i++) {
      out.write(' ');
      out.write(attrNames[i]);
      out.write('="');
      out.write(escapeXmlAttr(attrValues[i]));
      out.write('"');
    }
    if (children.isEmpty) {
      out.write('/>');
      return;
    }
    out.write('>');
    for (final c in children) {
      c.writeTo(out);
    }
    out.write('</');
    out.write(name);
    out.write('>');
  }
}

/// Documento: prólogo (declaração, comentários) e o elemento raiz.
class XmlDocument {
  /// Nós antes da raiz (declaração XML, comentários, DOCTYPE).
  final List<XmlNode> prolog;

  /// Elemento raiz.
  XmlElement root;

  /// Nós depois da raiz.
  final List<XmlNode> epilog;

  XmlDocument(this.root, {List<XmlNode>? prolog, List<XmlNode>? epilog})
      : prolog = prolog ?? [],
        epilog = epilog ?? [];

  /// Monta a árvore de [xml]. Espaços entre tags são mantidos como texto.
  static XmlDocument parse(String xml) {
    final sc = XmlScanner(xml, reportSpecial: true);
    final prolog = <XmlNode>[];
    final epilog = <XmlNode>[];
    XmlElement? root;
    final stack = <XmlElement>[];
    var textFrom = 0;
    if (xml.isNotEmpty && xml.codeUnitAt(0) == 0xFEFF) textFrom = 1;
    while (sc.next()) {
      final cur = stack.isEmpty ? null : stack.last;
      if (sc.tagStart > textFrom && cur != null) {
        cur.append(XmlText(unescapeXml(xml, textFrom, sc.tagStart)));
      }
      textFrom = sc.tagEnd;
      switch (sc.kind) {
        case XmlTokenKind.special:
          final node = XmlRaw(sc.raw);
          if (cur != null) {
            cur.append(node);
          } else if (root == null) {
            prolog.add(node);
          } else {
            epilog.add(node);
          }
        case XmlTokenKind.start:
        case XmlTokenKind.empty:
          final names = <String>[];
          final values = <String>[];
          sc.forEachAttr((k, v) {
            names.add(k);
            values.add(v);
          });
          final el = XmlElement._raw(sc.name, names, values);
          if (cur != null) {
            cur.append(el);
          } else {
            root ??= el;
          }
          if (sc.kind == XmlTokenKind.start) stack.add(el);
        case XmlTokenKind.end:
          if (stack.isEmpty) throw FormatException('Fechamento sem abertura: ${sc.name}');
          stack.removeLast();
      }
    }
    if (root == null) throw const FormatException('XML sem elemento raiz');
    return XmlDocument(root, prolog: prolog, epilog: epilog);
  }

  /// Serializa o documento.
  String toXmlString() {
    final b = StringBuffer();
    for (final n in prolog) {
      n.writeTo(b);
    }
    root.writeTo(b);
    for (final n in epilog) {
      n.writeTo(b);
    }
    return b.toString();
  }

  @override
  String toString() => toXmlString();
}
