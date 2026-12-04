/// Lightweight XML DOM, used to edit documents while preserving whatever was
/// not touched: attribute order and prefixes, comments, PIs and whitespace.
library;

import 'escape.dart';
import 'scanner.dart';

/// A tree node.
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

/// Text (already decoded).
final class XmlText extends XmlNode {
  String text;
  XmlText(this.text);

  @override
  void writeTo(StringSink out) => out.write(escapeXmlText(text));
}

/// A fragment kept as is: comment, PI, CDATA or DOCTYPE.
final class XmlRaw extends XmlNode {
  final String raw;
  XmlRaw(this.raw);

  @override
  void writeTo(StringSink out) => out.write(raw);
}

/// An element.
final class XmlElement extends XmlNode {
  /// Qualified name (`table:table-cell`).
  String name;

  /// Attribute names, in their original order.
  final List<String> attrNames;

  /// Attribute values (decoded), in the same order as [attrNames].
  final List<String> attrValues;

  /// Children.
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

  /// Local name, without prefix.
  String get localName {
    final i = name.indexOf(':');
    return i < 0 ? name : name.substring(i + 1);
  }

  /// The value of the attribute, or `null`.
  String? getAttr(String qname) {
    for (var i = 0; i < attrNames.length; i++) {
      if (attrNames[i] == qname) return attrValues[i];
    }
    return null;
  }

  /// Sets the attribute (keeping its position if it already exists; otherwise
  /// it is appended at the end). `null` removes it.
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

  /// Removes the attribute.
  void removeAttr(String qname) => setAttr(qname, null);

  /// Attributes as a map (a copy).
  Map<String, String> get attributes =>
      {for (var i = 0; i < attrNames.length; i++) attrNames[i]: attrValues[i]};

  /// Appends a child at the end.
  void append(XmlNode node) {
    node.parent = this;
    children.add(node);
  }

  /// Inserts a child at [index].
  void insert(int index, XmlNode node) {
    node.parent = this;
    children.insert(index, node);
  }

  /// Inserts [nodes] at [index].
  void insertAll(int index, Iterable<XmlNode> nodes) {
    final list = nodes.toList();
    for (final n in list) {
      n.parent = this;
    }
    children.insertAll(index, list);
  }

  /// Removes all children.
  void clear() {
    for (final c in children) {
      c.parent = null;
    }
    children.clear();
  }

  /// Children that are elements.
  Iterable<XmlElement> get elements => children.whereType<XmlElement>();

  /// Element children with qualified name [qname].
  Iterable<XmlElement> elementsNamed(String qname) sync* {
    for (final c in children) {
      if (c is XmlElement && c.name == qname) yield c;
    }
  }

  /// First element child named [qname].
  XmlElement? firstNamed(String qname) {
    for (final c in children) {
      if (c is XmlElement && c.name == qname) return c;
    }
    return null;
  }

  /// Descendants (depth-first) named [qname].
  Iterable<XmlElement> descendantsNamed(String qname) sync* {
    for (final c in children) {
      if (c is XmlElement) {
        if (c.name == qname) yield c;
        yield* c.descendantsNamed(qname);
      }
    }
  }

  /// Concatenated text of all descendants.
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

  /// Deep copy.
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

/// Document: prologue (declaration, comments) and the root element.
class XmlDocument {
  /// Nodes before the root (XML declaration, comments, DOCTYPE).
  final List<XmlNode> prolog;

  /// Root element.
  XmlElement root;

  /// Nodes after the root.
  final List<XmlNode> epilog;

  XmlDocument(this.root, {List<XmlNode>? prolog, List<XmlNode>? epilog})
      : prolog = prolog ?? [],
        epilog = epilog ?? [];

  /// Builds the tree from [xml]. Whitespace between tags is kept as text.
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
          if (stack.isEmpty) throw FormatException('Closing tag without opening tag: ${sc.name}');
          stack.removeLast();
      }
    }
    if (root == null) throw const FormatException('XML without a root element');
    return XmlDocument(root, prolog: prolog, epilog: epilog);
  }

  /// Serializes the document.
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
