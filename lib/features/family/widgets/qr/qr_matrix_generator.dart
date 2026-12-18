import 'dart:typed_data';

/// Pure-Dart standard QR code matrix generator for Version 3 & 4.
/// Self-contained, zero external dependencies, robust and test-friendly.
class QrMatrixGenerator {
  static const int _poly = 0x11d;
  static final List<int> _exp = List<int>.filled(512, 0);
  static final List<int> _log = List<int>.filled(256, 0);
  static bool _tablesInitialized = false;

  static void _initTables() {
    if (_tablesInitialized) return;
    int x = 1;
    for (int i = 0; i < 255; i++) {
      _exp[i] = x;
      _exp[i + 255] = x;
      _log[x] = i;
      x <<= 1;
      if ((x & 256) != 0) {
        x ^= _poly;
      }
    }
    _tablesInitialized = true;
  }

  static int _gfMul(int a, int b) {
    if (a == 0 || b == 0) return 0;
    return _exp[_log[a] + _log[b]];
  }

  static List<int> _rsPoly(int n) {
    List<int> g = [1];
    for (int i = 0; i < n; i++) {
      final factor = [1, _exp[i]];
      final newG = List<int>.filled(g.length + 1, 0);
      for (int j = 0; j < g.length; j++) {
        newG[j] ^= _gfMul(g[j], factor[0]);
        newG[j + 1] ^= _gfMul(g[j], factor[1]);
      }
      g = newG;
    }
    return g;
  }

  static List<int> _rsEncode(List<int> data, int ecCount) {
    _initTables();
    final gen = _rsPoly(ecCount);
    final msg = List<int>.from(data)..addAll(List<int>.filled(ecCount, 0));
    for (int i = 0; i < data.length; i++) {
      final lead = msg[i];
      if (lead != 0) {
        for (int j = 0; j < gen.length; j++) {
          msg[i + j] ^= _gfMul(gen[j], lead);
        }
      }
    }
    return msg.sublist(data.length);
  }

  /// Encodes [text] into a 2D boolean matrix where true = dark module.
  /// Uses QR Version 4 (33x33) with Error Correction Level M.
  static List<List<bool>> generate(String text) {
    _initTables();
    final rawBytes = Uint8List.fromList(text.codeUnits);
    const int totalDataBytes = 44;
    const int totalEcBytes = 26;
    const int size = 33; // Version 4 size

    final List<int> bits = [];
    void pushBits(int value, int count) {
      for (int i = count - 1; i >= 0; i--) {
        bits.add((value >> i) & 1);
      }
    }

    pushBits(0x4, 4); // Byte mode indicator
    final dataLen = rawBytes.length > totalDataBytes ? totalDataBytes : rawBytes.length;
    pushBits(dataLen, 8); // 8-bit character count

    for (int i = 0; i < dataLen; i++) {
      pushBits(rawBytes[i], 8);
    }

    // Terminator
    final termLen = (totalDataBytes * 8 - bits.length).clamp(0, 4);
    pushBits(0, termLen);

    // Byte align
    while (bits.length % 8 != 0) {
      bits.add(0);
    }

    // Pad bytes
    final padBytes = [0xEC, 0x11];
    int padIdx = 0;
    while (bits.length < totalDataBytes * 8) {
      pushBits(padBytes[padIdx % 2], 8);
      padIdx++;
    }

    final dataCodewords = <int>[];
    for (int i = 0; i < bits.length; i += 8) {
      int b = 0;
      for (int j = 0; j < 8; j++) {
        b = (b << 1) | bits[i + j];
      }
      dataCodewords.add(b);
    }

    final ecCodewords = _rsEncode(dataCodewords, totalEcBytes);
    final allCodewords = <int>[...dataCodewords, ...ecCodewords];
    final allBits = <int>[];
    for (final cw in allCodewords) {
      for (int i = 7; i >= 0; i--) {
        allBits.add((cw >> i) & 1);
      }
    }

    final matrix = List.generate(size, (_) => List.filled(size, false));
    final reserved = List.generate(size, (_) => List.filled(size, false));

    // Place finder patterns
    void placeFinder(int r, int c) {
      for (int i = -1; i <= 7; i++) {
        for (int j = -1; j <= 7; j++) {
          final nr = r + i;
          final nc = c + j;
          if (nr >= 0 && nr < size && nc >= 0 && nc < size) {
            reserved[nr][nc] = true;
            if (i >= 0 && i <= 6 && j >= 0 && j <= 6) {
              final isBorder = (i == 0 || i == 6 || j == 0 || j == 6);
              final isCore = (i >= 2 && i <= 4 && j >= 2 && j <= 4);
              matrix[nr][nc] = isBorder || isCore;
            } else {
              matrix[nr][nc] = false;
            }
          }
        }
      }
    }

    placeFinder(0, 0);
    placeFinder(size - 7, 0);
    placeFinder(0, size - 7);

    // Alignment pattern
    for (int i = -2; i <= 2; i++) {
      for (int j = -2; j <= 2; j++) {
        reserved[24 + i][24 + j] = true;
        final isBorder = (i.abs() == 2 || j.abs() == 2);
        final isCenter = (i == 0 && j == 0);
        matrix[24 + i][24 + j] = isBorder || isCenter;
      }
    }

    // Timing patterns
    for (int i = 8; i < size - 8; i++) {
      reserved[6][i] = true;
      matrix[6][i] = (i % 2 == 0);
      reserved[i][6] = true;
      matrix[i][6] = (i % 2 == 0);
    }

    // Dark module
    reserved[size - 8][8] = true;
    matrix[size - 8][8] = true;

    // Reserve format information areas
    for (int i = 0; i < 9; i++) {
      reserved[8][i] = true;
      reserved[i][8] = true;
    }
    for (int i = 0; i < 8; i++) {
      reserved[8][size - 1 - i] = true;
      reserved[size - 1 - i][8] = true;
    }

    // Place data bits with mask 0
    int bitIndex = 0;
    int col = size - 1;
    bool upward = true;

    while (col > 0) {
      if (col == 6) col--;

      for (int i = 0; i < size; i++) {
        final row = upward ? (size - 1 - i) : i;
        for (int c = 0; c < 2; c++) {
          final currCol = col - c;
          if (!reserved[row][currCol]) {
            int bit = 0;
            if (bitIndex < allBits.length) {
              bit = allBits[bitIndex++];
            }
            final mask = ((row + currCol) % 2 == 0);
            matrix[row][currCol] = mask ? (bit == 0) : (bit == 1);
          }
        }
      }
      upward = !upward;
      col -= 2;
    }

    // Format info bits
    const formatBits = [1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0];
    final topCoords = [
      [8, 0], [8, 1], [8, 2], [8, 3], [8, 4], [8, 5],
      [8, 7], [8, 8], [7, 8], [5, 8], [4, 8], [3, 8],
      [2, 8], [1, 8], [0, 8]
    ];
    for (int i = 0; i < 15; i++) {
      matrix[topCoords[i][0]][topCoords[i][1]] = (formatBits[i] == 1);
    }
    for (int i = 0; i < 7; i++) {
      matrix[size - 1 - i][8] = (formatBits[i] == 1);
    }
    for (int i = 0; i < 8; i++) {
      matrix[8][size - 8 + i] = (formatBits[7 + i] == 1);
    }

    return matrix;
  }
}
