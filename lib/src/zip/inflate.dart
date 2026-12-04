/// Descompressão DEFLATE raw (RFC 1951), sem cabeçalho zlib/gzip.
///
/// Decodificação por tabela no estilo do zlib (`inflate_fast`): uma tabela
/// raiz de 10 bits (literais/comprimentos) ou 8 bits (distâncias), com
/// subtabelas para os códigos mais longos. Cada entrada já traz o símbolo
/// decodificado, a base do comprimento/distância e a quantidade de bits extras,
/// evitando consultas adicionais no laço quente.
library;

import 'dart:typed_data';

/// `true` quando compilado para JavaScript: lá as operações de bits são de 32
/// bits, então o buffer de bits não pode passar de 32 bits.
const bool _web = identical(0, 0.0);

/// O buffer é recarregado byte a byte enquanto tiver no máximo esta quantidade
/// de bits. Na VM (inteiros de 64 bits) cabem até 56 bits; na web, 32.
const int _fillLimit = _web ? 24 : 48;

// Layout de uma entrada de tabela (inteiro não negativo de 31 bits):
//   bits 0..3   quantidade de bits consumidos neste nível (0 = código inválido)
//   bits 4..7   bits extras (comprimento/distância) ou largura da subtabela
//   bits 8..10  tipo da entrada
//   bits 16..30 valor: literal, base do comprimento/distância ou deslocamento
//               da subtabela
const int _kLit = 0x100; // literal (ou símbolo da tabela de code lengths)
const int _kLen = 0x200; // comprimento (tabela lit/len) ou distância
const int _kEob = 0x300; // fim de bloco
const int _kLink = 0x400; // aponta para uma subtabela
const int _kMask = 0x700;

const int _litRootBits = 10;
const int _distRootBits = 8;

const List<int> _lenBase = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, //
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
];
const List<int> _lenExtra = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, //
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
];
const List<int> _distBase = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, //
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289,
  16385, 24577,
];
const List<int> _distExtra = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, //
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
];

/// Ordem dos comprimentos do alfabeto de code lengths no cabeçalho dinâmico.
const List<int> _clOrder = [
  16,
  17,
  18,
  0,
  8,
  7,
  9,
  6,
  10,
  5,
  11,
  4,
  12,
  3,
  13,
  2,
  14,
  1,
  15,
];

const int _tabLit = 0;
const int _tabDist = 1;
const int _tabCode = 2;

/// Inversão de bits de um byte.
final Uint8List _rev8 = () {
  final t = Uint8List(256);
  for (var i = 0; i < 256; i++) {
    var r = 0;
    for (var b = 0; b < 8; b++) {
      if ((i >> b) & 1 != 0) r |= 0x80 >> b;
    }
    t[i] = r;
  }
  return t;
}();

/// Entrada (sem a quantidade de bits) correspondente ao símbolo [sym].
int _symEntry(int kind, int sym) {
  if (kind == _tabLit) {
    if (sym < 256) return (sym << 16) | _kLit;
    if (sym == 256) return _kEob;
    final i = sym - 257;
    if (i >= 29) return -1; // 286 e 287 não existem
    return (_lenBase[i] << 16) | _kLen | (_lenExtra[i] << 4);
  } else if (kind == _tabDist) {
    if (sym >= 30) return -1; // 30 e 31 não existem
    return (_distBase[sym] << 16) | _kLen | (_distExtra[sym] << 4);
  }
  return (sym << 16) | _kLit;
}

/// Monta a tabela de decodificação dos comprimentos `lens[off:off+n]`.
///
/// Códigos incompletos são aceitos (as posições livres ficam com 0 e geram
/// erro se forem usadas); códigos sobre-inscritos geram [FormatException].
Int32List _buildTable(Uint8List lens, int off, int n, int rootBits, int kind) {
  final count = Int32List(16);
  var maxLen = 0;
  for (var i = 0; i < n; i++) {
    final l = lens[off + i];
    count[l]++;
    if (l > maxLen) maxLen = l;
  }
  count[0] = 0;
  var left = 1;
  for (var len = 1; len < 16; len++) {
    left = (left << 1) - count[len];
    if (left < 0) {
      throw const FormatException(
          'Dados DEFLATE inválidos: código Huffman sobre-inscrito');
    }
  }
  // Primeiro código canônico de cada comprimento.
  final next = Int32List(16);
  var code = 0;
  for (var len = 1; len < 16; len++) {
    code = (code + count[len - 1]) << 1;
    next[len] = code;
  }
  final rootSize = 1 << rootBits;
  final rootMask = rootSize - 1;
  // Códigos invertidos (o DEFLATE lê os códigos Huffman do bit mais alto para
  // o mais baixo, mas o buffer de bits é LSB-first).
  final rev = Int32List(n);
  for (var i = 0; i < n; i++) {
    final l = lens[off + i];
    if (l == 0) continue;
    final c = next[l]++;
    rev[i] = ((_rev8[c & 0xff] << 8) | _rev8[(c >> 8) & 0xff]) >> (16 - l);
  }
  var size = rootSize;
  Int32List? subLen;
  Int32List? subOff;
  if (maxLen > rootBits) {
    subLen = Int32List(rootSize);
    subOff = Int32List(rootSize);
    for (var i = 0; i < n; i++) {
      final l = lens[off + i];
      if (l <= rootBits) continue;
      final idx = rev[i] & rootMask;
      if (l > subLen[idx]) subLen[idx] = l;
    }
    for (var idx = 0; idx < rootSize; idx++) {
      final l = subLen[idx];
      if (l == 0) continue;
      subOff[idx] = size;
      size += 1 << (l - rootBits);
    }
  }
  final table = Int32List(size);
  if (subLen != null) {
    for (var idx = 0; idx < rootSize; idx++) {
      final l = subLen[idx];
      if (l == 0) continue;
      table[idx] =
          (subOff![idx] << 16) | _kLink | ((l - rootBits) << 4) | rootBits;
    }
  }
  for (var i = 0; i < n; i++) {
    final l = lens[off + i];
    if (l == 0) continue;
    final se = _symEntry(kind, i);
    if (se < 0) continue; // símbolo inexistente: fica inválido (0)
    final r = rev[i];
    if (l <= rootBits) {
      final e = se | l;
      final step = 1 << l;
      for (var j = r; j < rootSize; j += step) {
        table[j] = e;
      }
    } else {
      final idx = r & rootMask;
      final sub = subLen![idx] - rootBits;
      final base = subOff![idx];
      final e = se | (l - rootBits);
      final step = 1 << (l - rootBits);
      final subSize = 1 << sub;
      for (var j = r >>> rootBits; j < subSize; j += step) {
        table[base + j] = e;
      }
    }
  }
  return table;
}

Int32List? _fixedLitTable;
Int32List? _fixedDistTable;

Int32List _fixedLit() {
  var t = _fixedLitTable;
  if (t == null) {
    final lens = Uint8List(288);
    for (var i = 0; i < 288; i++) {
      lens[i] = i < 144 ? 8 : (i < 256 ? 9 : (i < 280 ? 7 : 8));
    }
    t = _fixedLitTable = _buildTable(lens, 0, 288, 9, _tabLit);
  }
  return t;
}

Int32List _fixedDist() {
  var t = _fixedDistTable;
  if (t == null) {
    final lens = Uint8List(32)..fillRange(0, 32, 5);
    t = _fixedDistTable = _buildTable(lens, 0, 32, 5, _tabDist);
  }
  return t;
}

FormatException _truncated() =>
    const FormatException('Dados DEFLATE truncados');

Uint8List _grow(Uint8List out, int used, int need) {
  var cap = out.length * 2;
  if (cap < need) cap = need;
  if (cap < 1024) cap = 1024;
  final n = Uint8List(cap);
  n.setRange(0, used, out);
  return n;
}

/// Descomprime um fluxo DEFLATE raw contido em `data[start:end]`.
///
/// Se [expectedSize] for informado (por exemplo, o tamanho descomprimido de
/// uma entrada ZIP), a saída é alocada de uma vez com esse tamanho; caso
/// contrário cresce geometricamente. Lança [FormatException] se os dados
/// estiverem corrompidos ou truncados.
Uint8List inflateRaw(Uint8List data,
    {int start = 0, int? end, int? expectedSize}) {
  final inEnd = RangeError.checkValidRange(start, end, data.length);
  var cap = expectedSize ?? 0;
  if (expectedSize == null) {
    cap = (inEnd - start) * 4;
    if (cap < 1024) cap = 1024;
  } else if (cap < 0) {
    cap = 0;
  }
  var out = Uint8List(cap);
  var op = 0;
  var ip = start;
  var bb = 0; // buffer de bits (LSB primeiro)
  var bc = 0; // quantidade de bits válidos em bb
  var last = 0;

  do {
    // Cabeçalho do bloco: BFINAL (1 bit) e BTYPE (2 bits).
    if (bc < 3) {
      while (bc <= _fillLimit) {
        if (ip < inEnd) {
          bb |= data[ip] << bc;
        } else if (ip > inEnd + 8) {
          throw _truncated();
        }
        ip++;
        bc += 8;
      }
    }
    last = bb & 1;
    final type = (bb >>> 1) & 3;
    bb >>>= 3;
    bc -= 3;

    Int32List lt;
    Int32List dt;
    int lbits;
    int dbits;
    if (type == 0) {
      // Bloco stored: descarta até o limite de byte e devolve os bytes
      // inteiros que já estavam no buffer.
      final drop = bc & 7;
      bb >>>= drop;
      bc -= drop;
      ip -= bc >>> 3;
      bb = 0;
      bc = 0;
      if (ip + 4 > inEnd) throw _truncated();
      final len = data[ip] | (data[ip + 1] << 8);
      final nlen = data[ip + 2] | (data[ip + 3] << 8);
      ip += 4;
      if (len != (~nlen & 0xffff)) {
        throw const FormatException(
            'Dados DEFLATE inválidos: tamanho de bloco stored inconsistente');
      }
      if (ip + len > inEnd) throw _truncated();
      if (op + len > cap) {
        out = _grow(out, op, op + len);
        cap = out.length;
      }
      out.setRange(op, op + len, data, ip);
      op += len;
      ip += len;
      continue;
    } else if (type == 1) {
      lt = _fixedLit();
      lbits = 9;
      dt = _fixedDist();
      dbits = 5;
    } else if (type == 2) {
      if (bc < 14) {
        while (bc <= _fillLimit) {
          if (ip < inEnd) {
            bb |= data[ip] << bc;
          } else if (ip > inEnd + 8) {
            throw _truncated();
          }
          ip++;
          bc += 8;
        }
      }
      final hlit = (bb & 31) + 257;
      final hdist = ((bb >>> 5) & 31) + 1;
      final hclen = ((bb >>> 10) & 15) + 4;
      bb >>>= 14;
      bc -= 14;
      if (hlit > 286 || hdist > 30) {
        throw const FormatException(
            'Dados DEFLATE inválidos: quantidade de códigos excessiva');
      }
      final clens = Uint8List(19);
      for (var i = 0; i < hclen; i++) {
        if (bc < 3) {
          while (bc <= _fillLimit) {
            if (ip < inEnd) {
              bb |= data[ip] << bc;
            } else if (ip > inEnd + 8) {
              throw _truncated();
            }
            ip++;
            bc += 8;
          }
        }
        clens[_clOrder[i]] = bb & 7;
        bb >>>= 3;
        bc -= 3;
      }
      final ct = _buildTable(clens, 0, 19, 7, _tabCode);
      final total = hlit + hdist;
      final lens = Uint8List(total);
      var i = 0;
      while (i < total) {
        if (bc < 14) {
          while (bc <= _fillLimit) {
            if (ip < inEnd) {
              bb |= data[ip] << bc;
            } else if (ip > inEnd + 8) {
              throw _truncated();
            }
            ip++;
            bc += 8;
          }
        }
        final e = ct[bb & 127];
        final n = e & 15;
        if (n == 0) {
          throw const FormatException(
              'Dados DEFLATE inválidos: código de comprimento inválido');
        }
        bb >>>= n;
        bc -= n;
        final sym = e >>> 16;
        if (sym < 16) {
          lens[i++] = sym;
          continue;
        }
        int rep;
        var val = 0;
        if (sym == 16) {
          if (i == 0) {
            throw const FormatException(
                'Dados DEFLATE inválidos: repetição sem comprimento anterior');
          }
          val = lens[i - 1];
          rep = 3 + (bb & 3);
          bb >>>= 2;
          bc -= 2;
        } else if (sym == 17) {
          rep = 3 + (bb & 7);
          bb >>>= 3;
          bc -= 3;
        } else {
          rep = 11 + (bb & 127);
          bb >>>= 7;
          bc -= 7;
        }
        if (i + rep > total) {
          throw const FormatException(
              'Dados DEFLATE inválidos: repetição além do fim');
        }
        while (rep-- > 0) {
          lens[i++] = val;
        }
      }
      if (lens[256] == 0) {
        throw const FormatException(
            'Dados DEFLATE inválidos: bloco sem código de fim');
      }
      lt = _buildTable(lens, 0, hlit, _litRootBits, _tabLit);
      lbits = _litRootBits;
      dt = _buildTable(lens, hlit, hdist, _distRootBits, _tabDist);
      dbits = _distRootBits;
    } else {
      throw const FormatException('Dados DEFLATE inválidos: tipo de bloco 3');
    }

    // Laço quente de decodificação dos símbolos do bloco.
    final lmask = (1 << lbits) - 1;
    final dmask = (1 << dbits) - 1;
    while (true) {
      if (bc < 20) {
        while (bc <= _fillLimit) {
          if (ip < inEnd) {
            bb |= data[ip] << bc;
          } else if (ip > inEnd + 8) {
            throw _truncated();
          }
          ip++;
          bc += 8;
        }
      }
      var e = lt[bb & lmask];
      var n = e & 15;
      if ((e & _kMask) == _kLink) {
        bb >>>= n;
        bc -= n;
        e = lt[(e >>> 16) + (bb & ((1 << ((e >>> 4) & 15)) - 1))];
        n = e & 15;
      }
      bb >>>= n;
      bc -= n;
      final k = e & _kMask;
      if (k == _kLit) {
        if (op >= cap) {
          out = _grow(out, op, op + 1);
          cap = out.length;
        }
        out[op++] = e >>> 16;
        continue;
      }
      if (k == _kLen) {
        var len = e >>> 16;
        final lx = (e >>> 4) & 15;
        if (lx != 0) {
          len += bb & ((1 << lx) - 1);
          bb >>>= lx;
          bc -= lx;
        }
        if (bc < 15) {
          while (bc <= _fillLimit) {
            if (ip < inEnd) {
              bb |= data[ip] << bc;
            } else if (ip > inEnd + 8) {
              throw _truncated();
            }
            ip++;
            bc += 8;
          }
        }
        e = dt[bb & dmask];
        n = e & 15;
        if ((e & _kMask) == _kLink) {
          bb >>>= n;
          bc -= n;
          e = dt[(e >>> 16) + (bb & ((1 << ((e >>> 4) & 15)) - 1))];
          n = e & 15;
        }
        if ((e & _kMask) != _kLen) {
          throw const FormatException(
              'Dados DEFLATE inválidos: código de distância inválido');
        }
        bb >>>= n;
        bc -= n;
        var dist = e >>> 16;
        final dx = (e >>> 4) & 15;
        if (dx != 0) {
          if (bc < dx) {
            while (bc <= _fillLimit) {
              if (ip < inEnd) {
                bb |= data[ip] << bc;
              } else if (ip > inEnd + 8) {
                throw _truncated();
              }
              ip++;
              bc += 8;
            }
          }
          dist += bb & ((1 << dx) - 1);
          bb >>>= dx;
          bc -= dx;
        }
        if (dist > op) {
          throw const FormatException(
              'Dados DEFLATE inválidos: distância antes do início da saída');
        }
        final stop = op + len;
        if (stop > cap) {
          out = _grow(out, op, stop);
          cap = out.length;
        }
        var from = op - dist;
        if (dist >= len && len > 32) {
          out.setRange(op, stop, out, from);
          op = stop;
        } else {
          while (op < stop) {
            out[op++] = out[from++];
          }
        }
        continue;
      }
      if (k == _kEob) break;
      throw const FormatException(
          'Dados DEFLATE inválidos: código literal/comprimento inválido');
    }
  } while (last == 0);

  // Bits efetivamente consumidos não podem passar do fim da entrada.
  if ((ip - inEnd) * 8 > bc) throw _truncated();
  if (op == out.length) return out;
  return out.sublist(0, op);
}
