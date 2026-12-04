/// Raw DEFLATE compression (RFC 1951), without a zlib/gzip header.
///
/// Follows the structure of zlib: LZ77 with hash chains (32 KiB window),
/// per-level `good`/`lazy`/`nice`/`chain` parameters identical to zlib's,
/// lazy matching at levels 4..9 and greedy search at levels 1..3. Each block
/// (up to 16 Ki symbols) is emitted as stored, fixed Huffman or dynamic
/// Huffman, whichever is smallest. The Huffman codes are optimal (Moffat's
/// algorithm, in-place) and limited to 15 bits (7 bits for the code lengths
/// alphabet) by the same Kraft adjustment used in miniz.
///
/// Since the whole input is in memory, the "window" is the input itself: the
/// hash tables store absolute positions and no data is copied.
library;

import 'dart:typed_data';

/// `true` when compiled to JavaScript (32-bit bitwise operations).
const bool _web = identical(0, 0.0);

/// In the emit loop, the bit buffer is flushed every 32 bits on the VM
/// (64-bit integers) and every 16 bits on the web.
const int _flushBits = _web ? 16 : 32;

const int _wSize = 1 << 15;
const int _wMask = _wSize - 1;
const int _hashBits = 15;
const int _hashSize = 1 << _hashBits;
const int _hashMask = _hashSize - 1;
const int _minMatch = 3;
const int _maxMatch = 258;
const int _minLookahead = _maxMatch + _minMatch + 1;
const int _maxDist = _wSize - _minLookahead;
const int _tooFar = 4096;

/// Symbols (literals or length/distance pairs) per block, like zlib's
/// `lit_bufsize` with memLevel 8.
const int _symBufSize = 1 << 14;

const int _lCodes = 286;
const int _dCodes = 30;
const int _blCodes = 19;

const List<int> _lenExtra = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, //
  3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0,
];
const List<int> _lenBase = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, //
  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258,
];
const List<int> _distExtra = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, //
  7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
];
const List<int> _distBase = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, //
  257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289,
  16385, 24577,
];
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

/// Per-level parameters: good, lazy (or max_insert at the fast levels), nice,
/// chain — the same as zlib's `configuration_table`.
const List<List<int>> _config = [
  [0, 0, 0, 0],
  [4, 4, 8, 4],
  [4, 5, 16, 8],
  [4, 6, 32, 32],
  [4, 4, 16, 16],
  [8, 16, 32, 32],
  [8, 16, 128, 128],
  [8, 32, 128, 256],
  [32, 128, 258, 1024],
  [32, 258, 258, 4096],
];

/// Precomputed static tables.
class _Tables {
  /// Length code (0..28) for `len - 3`.
  final Uint8List lenCode = Uint8List(256);

  /// Distance code: index `dist - 1` if < 256, otherwise
  /// `256 + ((dist - 1) >> 7)`.
  final Uint8List distCode = Uint8List(512);

  /// Base length - 3 of each length code (Int32 for speed).
  final Int32List lenBase0 = Int32List(29);
  final Int32List lenExtra = Int32List(29);
  final Int32List distBase0 = Int32List(30);
  final Int32List distExtra = Int32List(30);

  final Uint8List fixedLLen = Uint8List(288);
  final Uint16List fixedLCode = Uint16List(288);
  final Uint8List fixedDLen = Uint8List(30);
  final Uint16List fixedDCode = Uint16List(30);

  _Tables() {
    for (var c = 0; c < 29; c++) {
      lenBase0[c] = _lenBase[c] - 3;
      lenExtra[c] = _lenExtra[c];
    }
    for (var c = 0; c < 28; c++) {
      final b = _lenBase[c] - 3;
      for (var k = 0; k < (1 << _lenExtra[c]); k++) {
        lenCode[b + k] = c;
      }
    }
    lenCode[255] = 28;
    for (var c = 0; c < 30; c++) {
      distBase0[c] = _distBase[c] - 1;
      distExtra[c] = _distExtra[c];
      final b = _distBase[c] - 1;
      for (var k = 0; k < (1 << _distExtra[c]); k++) {
        final dd = b + k;
        if (dd < 256) {
          distCode[dd] = c;
        } else {
          distCode[256 + (dd >> 7)] = c;
        }
      }
    }
    for (var i = 0; i < 288; i++) {
      fixedLLen[i] = i < 144 ? 8 : (i < 256 ? 9 : (i < 280 ? 7 : 8));
    }
    _genCodes(fixedLLen, 288, fixedLCode);
    fixedDLen.fillRange(0, 30, 5);
    _genCodes(fixedDLen, 30, fixedDCode);
  }
}

final _Tables _tables = _Tables();

/// Hash of the next 4 bytes (read as a little-endian integer), as in
/// Chromium's zlib. Hashing 4 bytes instead of 3 makes the chains more
/// selective: it compresses faster and, on XML, even slightly better. The
/// arithmetic stays below 2^53, so the result is exact on the web too.
int _hash(int v) => (((v * 66521 + 66521) & 0xFFFFFFFF) >>> 16) & _hashMask;

/// Generates the canonical codes (already bit-reversed, ready for LSB-first
/// writing) from the lengths.
void _genCodes(Uint8List lens, int n, Uint16List codes) {
  final count = Int32List(16);
  for (var i = 0; i < n; i++) {
    count[lens[i]]++;
  }
  count[0] = 0;
  final next = Int32List(16);
  var code = 0;
  for (var len = 1; len < 16; len++) {
    code = (code + count[len - 1]) << 1;
    next[len] = code;
  }
  for (var i = 0; i < n; i++) {
    final l = lens[i];
    if (l == 0) {
      codes[i] = 0;
      continue;
    }
    var c = next[l]++;
    var r = 0;
    for (var b = 0; b < l; b++) {
      r = (r << 1) | (c & 1);
      c >>= 1;
    }
    codes[i] = r;
  }
}

/// Computes optimal Huffman code lengths for `freq[0:n]`, limited to
/// [maxBits], and writes them to `lens[0:n]`. Guarantees at least two codes
/// (as zlib does), since some decoders reject trees with a single code.
void _huffLengths(Int32List freq, int n, int maxBits, Uint8List lens) {
  lens.fillRange(0, n, 0);
  final keys = Int32List(n);
  var m = 0;
  for (var i = 0; i < n; i++) {
    final f = freq[i];
    if (f != 0) keys[m++] = (f << 9) | i;
  }
  if (m == 0) {
    lens[0] = 1;
    lens[1] = 1;
    return;
  }
  if (m == 1) {
    final s = keys[0] & 511;
    lens[s] = 1;
    lens[s == 0 ? 1 : 0] = 1;
    return;
  }
  final sorted = Int32List.sublistView(keys, 0, m)..sort();
  final a = Int32List(m);
  for (var i = 0; i < m; i++) {
    a[i] = sorted[i] >>> 9;
  }
  _minimumRedundancy(a, m);
  final numCodes = Int32List(64);
  for (var i = 0; i < m; i++) {
    final l = a[i];
    numCodes[l < 63 ? l : 63]++;
  }
  // Limita o comprimento máximo mantendo a desigualdade de Kraft
  // (tdefl_huffman_enforce_max_code_size do miniz).
  for (var i = maxBits + 1; i < 64; i++) {
    numCodes[maxBits] += numCodes[i];
    numCodes[i] = 0;
  }
  var total = 0;
  for (var i = maxBits; i > 0; i--) {
    total += numCodes[i] << (maxBits - i);
  }
  while (total != (1 << maxBits)) {
    numCodes[maxBits]--;
    for (var i = maxBits - 1; i > 0; i--) {
      if (numCodes[i] != 0) {
        numCodes[i]--;
        numCodes[i + 1] += 2;
        break;
      }
    }
    total--;
  }
  // Os símbolos mais frequentes (fim da lista ordenada) recebem os códigos
  // mais curtos.
  var j = m;
  for (var len = 1; len <= maxBits; len++) {
    for (var k = numCodes[len]; k > 0; k--) {
      lens[sorted[--j] & 511] = len;
    }
  }
}

/// In-place Moffat & Katajainen algorithm: takes the frequencies in ascending
/// order and returns, in the same array, the code length of each one.
void _minimumRedundancy(Int32List a, int n) {
  a[0] += a[1];
  var root = 0;
  var leaf = 2;
  for (var next = 1; next < n - 1; next++) {
    if (leaf >= n || a[root] < a[leaf]) {
      a[next] = a[root];
      a[root++] = next;
    } else {
      a[next] = a[leaf++];
    }
    if (leaf >= n || (root < next && a[root] < a[leaf])) {
      a[next] += a[root];
      a[root++] = next;
    } else {
      a[next] += a[leaf++];
    }
  }
  a[n - 2] = 0;
  for (var next = n - 3; next >= 0; next--) {
    a[next] = a[a[next]] + 1;
  }
  var avbl = 1;
  var used = 0;
  var dpth = 0;
  root = n - 2;
  var next = n - 1;
  while (avbl > 0) {
    while (root >= 0 && a[root] == dpth) {
      used++;
      root--;
    }
    while (avbl > used) {
      a[next--] = dpth;
      avbl--;
    }
    avbl = 2 * used;
    dpth++;
    used = 0;
  }
}

class _Deflater {
  final Uint8List d;
  final ByteData bd;
  final int n;
  final _Tables t = _tables;

  // Saída e buffer de bits.
  Uint8List out;
  int o = 0;
  int bb = 0;
  int bc = 0;

  // Símbolos do bloco atual: em `sLL` o literal ou `len - 3`; em `sD` a
  // distância (0 para literais).
  final Uint8List sLL = Uint8List(_symBufSize + 2);
  final Uint16List sD = Uint16List(_symBufSize + 2);
  final Int32List lFreq = Int32List(_lCodes);
  final Int32List dFreq = Int32List(_dCodes);

  // Árvores dinâmicas.
  final Uint8List lLen = Uint8List(_lCodes);
  final Uint16List lCode = Uint16List(_lCodes);
  final Uint8List dLen = Uint8List(_dCodes);
  final Uint16List dCode = Uint16List(_dCodes);
  final Uint8List blLen = Uint8List(_blCodes);
  final Uint16List blCode = Uint16List(_blCodes);
  final Int32List blFreq = Int32List(_blCodes);
  final Uint8List allLens = Uint8List(_lCodes + _dCodes);
  final Int32List rle = Int32List(_lCodes + _dCodes);

  // Cadeias de hash.
  late final Int32List head;
  late final Int32List prev;

  // Parâmetros do nível.
  int good = 0;
  int lazy = 0;
  int nice = 0;
  int maxChain = 0;
  int matchStart = 0;

  _Deflater(this.d)
      : n = d.length,
        bd = ByteData.sublistView(d),
        out = Uint8List(d.length ~/ 4 + 1024);

  Uint8List run(int level) {
    if (level <= 0) {
      _storedAll();
    } else {
      final c = _config[level > 9 ? 9 : level];
      good = c[0];
      lazy = c[1];
      nice = c[2];
      maxChain = c[3];
      head = Int32List(_hashSize)..fillRange(0, _hashSize, -1);
      prev = Int32List(_wSize);
      if (level <= 3) {
        _fast();
      } else {
        _slow();
      }
    }
    // Esvazia o buffer de bits.
    while (bc > 0) {
      _ensure(1);
      out[o++] = bb;
      bb >>>= 8;
      bc -= 8;
    }
    bb = 0;
    bc = 0;
    return out.sublist(0, o);
  }

  void _ensure(int extra) {
    if (o + extra <= out.length) return;
    var cap = out.length * 2;
    if (cap < o + extra) cap = o + extra;
    final no = Uint8List(cap);
    no.setRange(0, o, out);
    out = no;
  }

  // Escreve [len] bits (len <= 16) de [value]. Requer espaço reservado. Na VM
  // `bc` pode chegar a 31 após [_compressBlock]; continua cabendo em 64 bits.
  void _put(int value, int len) {
    bb |= value << bc;
    bc += len;
    if (bc >= 16) {
      out[o++] = bb;
      out[o++] = bb >>> 8;
      bb >>>= 16;
      bc -= 16;
    }
  }

  void _alignByte() {
    while (bc > 0) {
      out[o++] = bb;
      bb >>>= 8;
      bc -= 8;
    }
    bb = 0;
    bc = 0;
  }

  /// Emits `d[start:end]` as one or more stored blocks.
  void _emitStored(int start, int end, bool last) {
    var p = start;
    do {
      var len = end - p;
      if (len > 0xffff) len = 0xffff;
      final fin = last && p + len == end;
      _ensure(len + 16);
      _put(fin ? 1 : 0, 3);
      _alignByte();
      out[o++] = len;
      out[o++] = len >>> 8;
      out[o++] = ~len;
      out[o++] = (~len) >>> 8;
      out.setRange(o, o + len, d, p);
      o += len;
      p += len;
    } while (p < end);
  }

  void _storedAll() {
    _emitStored(0, n, true);
  }

  /// Finishes the block with the [sn] accumulated symbols, which cover
  /// `d[blockStart:blockEnd]`, choosing the most compact encoding.
  void _flushBlock(int sn, int blockStart, int blockEnd, bool last) {
    final t = this.t;
    final lf = lFreq;
    final df = dFreq;
    lf[256] = 1;

    // Bits dos dados com Huffman fixo e o custo dos bits extras (comum aos
    // dois modos).
    var extraBits = 0;
    var fixedBits = 0;
    final fll = t.fixedLLen;
    for (var i = 0; i < _lCodes; i++) {
      final f = lf[i];
      if (f == 0) continue;
      fixedBits += f * fll[i];
      if (i > 256) extraBits += f * t.lenExtra[i - 257];
    }
    for (var i = 0; i < _dCodes; i++) {
      final f = df[i];
      if (f == 0) continue;
      fixedBits += f * 5;
      extraBits += f * t.distExtra[i];
    }
    fixedBits += 3 + extraBits;

    // Árvores dinâmicas.
    _huffLengths(lf, _lCodes, 15, lLen);
    _huffLengths(df, _dCodes, 15, dLen);
    var hlit = _lCodes;
    while (hlit > 257 && lLen[hlit - 1] == 0) {
      hlit--;
    }
    var hdist = _dCodes;
    while (hdist > 1 && dLen[hdist - 1] == 0) {
      hdist--;
    }
    var dynBits = 3 + 14 + extraBits;
    for (var i = 0; i < hlit; i++) {
      dynBits += lf[i] * lLen[i];
    }
    for (var i = 0; i < hdist; i++) {
      dynBits += df[i] * dLen[i];
    }
    // Comprimentos concatenados e compressão RLE (símbolos 16, 17 e 18).
    final all = allLens;
    all.setRange(0, hlit, lLen);
    all.setRange(hlit, hlit + hdist, dLen);
    final nRle = _scanLens(all, hlit + hdist);
    _huffLengths(blFreq, _blCodes, 7, blLen);
    var hclen = _blCodes;
    while (hclen > 4 && blLen[_clOrder[hclen - 1]] == 0) {
      hclen--;
    }
    dynBits += hclen * 3;
    for (var i = 0; i < _blCodes; i++) {
      dynBits += blFreq[i] * blLen[i];
    }
    dynBits += blFreq[16] * 2 + blFreq[17] * 3 + blFreq[18] * 7;

    // Stored: 3 bits + alinhamento + 4 bytes por fragmento de 64 KiB.
    final blockLen = blockEnd - blockStart;
    final chunks = blockLen == 0 ? 1 : (blockLen + 0xfffe) ~/ 0xffff;
    final storedBits = chunks * 40 + blockLen * 8;

    if (storedBits <= fixedBits && storedBits <= dynBits) {
      _emitStored(blockStart, blockEnd, last);
    } else if (fixedBits <= dynBits) {
      _ensure((fixedBits >> 3) + 16);
      _put(last ? 3 : 2, 3);
      _compressBlock(sn, t.fixedLLen, t.fixedLCode, t.fixedDLen, t.fixedDCode);
    } else {
      _ensure((dynBits >> 3) + 16);
      _genCodes(lLen, _lCodes, lCode);
      _genCodes(dLen, _dCodes, dCode);
      _genCodes(blLen, _blCodes, blCode);
      _put(last ? 5 : 4, 3);
      _put(hlit - 257, 5);
      _put(hdist - 1, 5);
      _put(hclen - 4, 4);
      for (var i = 0; i < hclen; i++) {
        _put(blLen[_clOrder[i]], 3);
      }
      final r = rle;
      for (var i = 0; i < nRle; i++) {
        final v = r[i];
        final sym = v & 31;
        _put(blCode[sym], blLen[sym]);
        if (sym >= 16) {
          _put(v >>> 5, sym == 16 ? 2 : (sym == 17 ? 3 : 7));
        }
      }
      _compressBlock(sn, lLen, lCode, dLen, dCode);
    }
    lf.fillRange(0, _lCodes, 0);
    df.fillRange(0, _dCodes, 0);
  }

  /// Encodes the lengths with RLE (like zlib's `scan_tree`), writing to
  /// [rle] (symbol in the low 5 bits, extra bits above) and counting the
  /// frequencies in [blFreq]. Returns the number of items.
  int _scanLens(Uint8List lens, int len) {
    final bf = blFreq;
    bf.fillRange(0, _blCodes, 0);
    final r = rle;
    var k = 0;
    var prevLen = -1;
    var nextLen = lens[0];
    var count = 0;
    var maxCount = 7;
    var minCount = 4;
    if (nextLen == 0) {
      maxCount = 138;
      minCount = 3;
    }
    for (var i = 0; i < len; i++) {
      final curLen = nextLen;
      nextLen = i + 1 < len ? lens[i + 1] : -1;
      if (++count < maxCount && curLen == nextLen) continue;
      if (count < minCount) {
        bf[curLen] += count;
        while (count-- > 0) {
          r[k++] = curLen;
        }
      } else if (curLen != 0) {
        if (curLen != prevLen) {
          bf[curLen]++;
          r[k++] = curLen;
          count--;
        }
        bf[16]++;
        r[k++] = 16 | ((count - 3) << 5);
      } else if (count <= 10) {
        bf[17]++;
        r[k++] = 17 | ((count - 3) << 5);
      } else {
        bf[18]++;
        r[k++] = 18 | ((count - 11) << 5);
      }
      count = 0;
      prevLen = curLen;
      if (nextLen == 0) {
        maxCount = 138;
        minCount = 3;
      } else if (curLen == nextLen) {
        maxCount = 6;
        minCount = 3;
      } else {
        maxCount = 7;
        minCount = 4;
      }
    }
    return k;
  }

  /// Emits the block's symbols with the given trees (hot loop).
  void _compressBlock(
      int sn, Uint8List ll, Uint16List lc, Uint8List dl, Uint16List dc) {
    final t = this.t;
    final lenCode = t.lenCode;
    final distCode = t.distCode;
    final lenBase0 = t.lenBase0;
    final lenExtra = t.lenExtra;
    final distBase0 = t.distBase0;
    final distExtra = t.distExtra;
    final sLL = this.sLL;
    final sD = this.sD;
    final out = this.out;
    var o = this.o;
    var bb = this.bb;
    var bc = this.bc;
    for (var i = 0; i < sn; i++) {
      final dist = sD[i];
      final v = sLL[i];
      if (dist == 0) {
        bb |= lc[v] << bc;
        bc += ll[v];
        if (bc >= _flushBits) {
          out[o] = bb;
          out[o + 1] = bb >>> 8;
          if (!_web) {
            out[o + 2] = bb >>> 16;
            out[o + 3] = bb >>> 24;
          }
          o += _flushBits >> 3;
          bb >>>= _flushBits;
          bc -= _flushBits;
        }
      } else {
        final c = lenCode[v];
        bb |= lc[257 + c] << bc;
        bc += ll[257 + c];
        if (bc >= _flushBits) {
          out[o] = bb;
          out[o + 1] = bb >>> 8;
          if (!_web) {
            out[o + 2] = bb >>> 16;
            out[o + 3] = bb >>> 24;
          }
          o += _flushBits >> 3;
          bb >>>= _flushBits;
          bc -= _flushBits;
        }
        final lx = lenExtra[c];
        if (lx != 0) {
          bb |= (v - lenBase0[c]) << bc;
          bc += lx;
          if (bc >= _flushBits) {
            out[o] = bb;
            out[o + 1] = bb >>> 8;
            if (!_web) {
              out[o + 2] = bb >>> 16;
              out[o + 3] = bb >>> 24;
            }
            o += _flushBits >> 3;
            bb >>>= _flushBits;
            bc -= _flushBits;
          }
        }
        final dd = dist - 1;
        final dcd = distCode[dd < 256 ? dd : 256 + (dd >>> 7)];
        bb |= dc[dcd] << bc;
        bc += dl[dcd];
        if (bc >= _flushBits) {
          out[o] = bb;
          out[o + 1] = bb >>> 8;
          if (!_web) {
            out[o + 2] = bb >>> 16;
            out[o + 3] = bb >>> 24;
          }
          o += _flushBits >> 3;
          bb >>>= _flushBits;
          bc -= _flushBits;
        }
        final dx = distExtra[dcd];
        if (dx != 0) {
          bb |= (dd - distBase0[dcd]) << bc;
          bc += dx;
          if (bc >= _flushBits) {
            out[o] = bb;
            out[o + 1] = bb >>> 8;
            if (!_web) {
              out[o + 2] = bb >>> 16;
              out[o + 3] = bb >>> 24;
            }
            o += _flushBits >> 3;
            bb >>>= _flushBits;
            bc -= _flushBits;
          }
        }
      }
    }
    // Fim de bloco.
    bb |= lc[256] << bc;
    bc += ll[256];
    if (bc >= _flushBits) {
      out[o] = bb;
      out[o + 1] = bb >>> 8;
      if (!_web) {
        out[o + 2] = bb >>> 16;
        out[o + 3] = bb >>> 24;
      }
      o += _flushBits >> 3;
      bb >>>= _flushBits;
      bc -= _flushBits;
    }
    this.o = o;
    this.bb = bb;
    this.bc = bc;
  }

  /// Searches for the longest previous occurrence of the string at [s],
  /// walking the hash chain from [cur]. Returns the length (> [prevLen] if
  /// something better was found, with its position in [matchStart]).
  int _longest(int s, int cur, int prevLen) {
    final d = this.d;
    final bd = this.bd;
    final prev = this.prev;
    var chain = maxChain;
    if (prevLen >= good) chain >>= 2;
    var maxLen = n - s;
    if (maxLen > _maxMatch) maxLen = _maxMatch;
    var best = prevLen;
    if (best >= maxLen) return maxLen;
    var niceLen = nice;
    if (niceLen > maxLen) niceLen = maxLen;
    final limit = s > _maxDist ? s - _maxDist : -1;
    // Filtro rápido (como o zlib com UNALIGNED_OK): os 2 bytes que
    // terminariam uma ocorrência melhor e os 2 primeiros.
    var scanEnd = bd.getUint16(s + best - 1, Endian.little);
    final scanStart = bd.getUint16(s, Endian.little);
    do {
      if (bd.getUint16(cur + best - 1, Endian.little) != scanEnd ||
          bd.getUint16(cur, Endian.little) != scanStart) {
        continue;
      }
      var len = 2;
      final delta = s - cur;
      var p = cur + 2;
      final pEnd = cur + maxLen;
      // Compara 4 bytes por vez e termina byte a byte.
      final pEnd4 = pEnd - 4;
      while (p <= pEnd4 &&
          bd.getUint32(p, Endian.little) ==
              bd.getUint32(p + delta, Endian.little)) {
        p += 4;
      }
      while (p < pEnd && d[p] == d[p + delta]) {
        p++;
      }
      len = p - cur;
      if (len > best) {
        matchStart = cur;
        best = len;
        if (len >= niceLen) break;
        scanEnd = bd.getUint16(s + best - 1, Endian.little);
      }
    } while ((cur = prev[cur & _wMask]) > limit && --chain != 0);
    return best;
  }

  /// Levels 4..9: lazy matching (zlib's deflate_slow).
  void _slow() {
    final d = this.d;
    final bd = this.bd;
    final n = this.n;
    final head = this.head;
    final prev = this.prev;
    final sLL = this.sLL;
    final sD = this.sD;
    final lf = lFreq;
    final df = dFreq;
    final lenCode = t.lenCode;
    final distCode = t.distCode;
    final maxLazy = lazy;
    final maxInsert = n - 4; // última posição com 4 bytes à frente
    var sn = 0;
    var blockStart = 0;
    var s = 0;
    var matchLen = _minMatch - 1;
    var matchAvailable = false;
    var mStart = 0;
    while (s < n) {
      var hashHead = -1;
      if (s <= maxInsert) {
        final h = _hash(bd.getUint32(s, Endian.little));
        hashHead = head[h];
        prev[s & _wMask] = hashHead;
        head[h] = s;
      }
      final prevLen = matchLen;
      final prevMatch = mStart;
      matchLen = _minMatch - 1;
      if (hashHead >= 0 && prevLen < maxLazy && s - hashHead <= _maxDist) {
        final l = _longest(s, hashHead, prevLen);
        if (l > prevLen) {
          matchLen = l;
          mStart = matchStart;
          if (l == _minMatch && s - mStart > _tooFar) matchLen = _minMatch - 1;
        }
      }
      if (prevLen >= _minMatch && matchLen <= prevLen) {
        // Emite a ocorrência que começou na posição anterior.
        final dist = s - 1 - prevMatch;
        final lv = prevLen - _minMatch;
        sLL[sn] = lv;
        sD[sn] = dist;
        sn++;
        lf[257 + lenCode[lv]]++;
        final dd = dist - 1;
        df[distCode[dd < 256 ? dd : 256 + (dd >>> 7)]]++;
        // Insere no hash as posições cobertas pela ocorrência.
        final stop = s - 1 + prevLen;
        while (++s < stop) {
          if (s <= maxInsert) {
            final h = _hash(bd.getUint32(s, Endian.little));
            prev[s & _wMask] = head[h];
            head[h] = s;
          }
        }
        matchAvailable = false;
        matchLen = _minMatch - 1;
        if (sn == _symBufSize) {
          _flushBlock(sn, blockStart, s, false);
          blockStart = s;
          sn = 0;
        }
      } else if (matchAvailable) {
        final c = d[s - 1];
        sLL[sn] = c;
        sD[sn] = 0;
        sn++;
        lf[c]++;
        if (sn == _symBufSize) {
          _flushBlock(sn, blockStart, s, false);
          blockStart = s;
          sn = 0;
        }
        s++;
      } else {
        matchAvailable = true;
        s++;
      }
    }
    if (matchAvailable) {
      final c = d[s - 1];
      sLL[sn] = c;
      sD[sn] = 0;
      sn++;
      lf[c]++;
    }
    _flushBlock(sn, blockStart, n, true);
  }

  /// Levels 1..3: greedy search (zlib's deflate_fast).
  void _fast() {
    final d = this.d;
    final bd = this.bd;
    final n = this.n;
    final head = this.head;
    final prev = this.prev;
    final sLL = this.sLL;
    final sD = this.sD;
    final lf = lFreq;
    final df = dFreq;
    final lenCode = t.lenCode;
    final distCode = t.distCode;
    final maxInsertLen = lazy;
    final maxInsert = n - 4;
    var sn = 0;
    var blockStart = 0;
    var s = 0;
    while (s < n) {
      var hashHead = -1;
      if (s <= maxInsert) {
        final h = _hash(bd.getUint32(s, Endian.little));
        hashHead = head[h];
        prev[s & _wMask] = hashHead;
        head[h] = s;
      }
      var matchLen = 0;
      if (hashHead >= 0 && s - hashHead <= _maxDist) {
        final l = _longest(s, hashHead, _minMatch - 1);
        if (l >= _minMatch) matchLen = l;
      }
      if (matchLen >= _minMatch) {
        final dist = s - matchStart;
        final lv = matchLen - _minMatch;
        sLL[sn] = lv;
        sD[sn] = dist;
        sn++;
        lf[257 + lenCode[lv]]++;
        final dd = dist - 1;
        df[distCode[dd < 256 ? dd : 256 + (dd >>> 7)]]++;
        final stop = s + matchLen;
        if (matchLen <= maxInsertLen) {
          while (++s < stop) {
            if (s <= maxInsert) {
              final h = _hash(bd.getUint32(s, Endian.little));
              prev[s & _wMask] = head[h];
              head[h] = s;
            }
          }
        } else {
          s = stop;
        }
      } else {
        final c = d[s];
        sLL[sn] = c;
        sD[sn] = 0;
        sn++;
        lf[c]++;
        s++;
      }
      if (sn == _symBufSize) {
        _flushBlock(sn, blockStart, s, false);
        blockStart = s;
        sn = 0;
      }
    }
    _flushBlock(sn, blockStart, n, true);
  }
}

/// Compresses [data] as raw DEFLATE.
///
/// [level] follows the zlib scale: 0 = no compression (stored blocks),
/// 1 = fastest, 9 = best compression; the default 6 is equivalent to
/// `Z_DEFAULT_COMPRESSION`.
Uint8List deflateRaw(Uint8List data, {int level = 6}) {
  if (level < 0 || level > 9) {
    throw RangeError.range(level, 0, 9, 'level');
  }
  return _Deflater(data).run(level);
}
