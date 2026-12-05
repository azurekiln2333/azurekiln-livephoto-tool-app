import 'dart:typed_data';

/// 低层字节工具。
///
/// 动态照片容器的读写全部建立在原始字节之上，这里集中放一些无副作用的
/// 查找 / 定长字段 / 整数读写工具，方便单测覆盖。
class ByteUtils {
  const ByteUtils._();

  static const int _space = 0x20;

  /// 正向查找 [pattern]，找不到返回 -1。
  static int indexOf(Uint8List data, List<int> pattern, [int start = 0]) {
    if (pattern.isEmpty) return -1;
    final int limit = data.length - pattern.length;
    for (int i = start < 0 ? 0 : start; i <= limit; i++) {
      bool hit = true;
      for (int j = 0; j < pattern.length; j++) {
        if (data[i + j] != pattern[j]) {
          hit = false;
          break;
        }
      }
      if (hit) return i;
    }
    return -1;
  }

  /// 反向查找 [pattern]，[from] 为搜索起点（含），默认从末尾开始。
  static int lastIndexOf(Uint8List data, List<int> pattern, [int? from]) {
    if (pattern.isEmpty) return -1;
    final int limit = data.length - pattern.length;
    int start = from == null ? limit : (from > limit ? limit : from);
    for (int i = start; i >= 0; i--) {
      bool hit = true;
      for (int j = 0; j < pattern.length; j++) {
        if (data[i + j] != pattern[j]) {
          hit = false;
          break;
        }
      }
      if (hit) return i;
    }
    return -1;
  }

  /// 把 [value] 编码为定长 ASCII 字段：右侧空格补齐，超长则从左截断。
  static Uint8List fixedAscii(String value, int length) {
    final Uint8List out = Uint8List(length)..fillRange(0, length, _space);
    final int n = value.length < length ? value.length : length;
    for (int i = 0; i < n; i++) {
      final int code = value.codeUnitAt(i);
      out[i] = code > 0x7F ? _space : code;
    }
    return out;
  }

  /// 读取定长 ASCII 字段，去掉首尾空白与 NUL。
  static String readFixedAscii(Uint8List data, int offset, int length) {
    final int end = (offset + length).clamp(0, data.length);
    final StringBuffer sb = StringBuffer();
    for (int i = offset; i < end; i++) {
      final int b = data[i];
      if (b == 0) break;
      sb.writeCharCode(b);
    }
    return sb.toString().trim();
  }

  static int readUint16BE(Uint8List d, int o) => (d[o] << 8) | d[o + 1];

  static int readUint32BE(Uint8List d, int o) =>
      (d[o] << 24) | (d[o + 1] << 16) | (d[o + 2] << 8) | d[o + 3];

  static int readUint16LE(Uint8List d, int o) => d[o] | (d[o + 1] << 8);

  static int readUint32LE(Uint8List d, int o) =>
      d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24);

  static void writeUint16BE(Uint8List d, int o, int v) {
    d[o] = (v >> 8) & 0xFF;
    d[o + 1] = v & 0xFF;
  }

  static void writeUint32BE(Uint8List d, int o, int v) {
    d[o] = (v >> 24) & 0xFF;
    d[o + 1] = (v >> 16) & 0xFF;
    d[o + 2] = (v >> 8) & 0xFF;
    d[o + 3] = v & 0xFF;
  }

  static void writeUint16LE(Uint8List d, int o, int v) {
    d[o] = v & 0xFF;
    d[o + 1] = (v >> 8) & 0xFF;
  }

  static void writeUint32LE(Uint8List d, int o, int v) {
    d[o] = v & 0xFF;
    d[o + 1] = (v >> 8) & 0xFF;
    d[o + 2] = (v >> 16) & 0xFF;
    d[o + 3] = (v >> 24) & 0xFF;
  }

  /// 依次拼接多段字节，返回新的连续缓冲。
  static Uint8List concat(List<List<int>> parts) {
    int total = 0;
    for (final List<int> p in parts) {
      total += p.length;
    }
    final Uint8List out = Uint8List(total);
    int offset = 0;
    for (final List<int> p in parts) {
      out.setRange(offset, offset + p.length, p);
      offset += p.length;
    }
    return out;
  }

  /// 取 [start, end) 的视图，不复制数据。
  static Uint8List view(Uint8List data, int start, [int? end]) =>
      Uint8List.sublistView(data, start, end);

  /// ASCII 字符串 → 字节。
  static Uint8List ascii(String s) => Uint8List.fromList(s.codeUnits);

  /// UTF-8 编码（仅用到 ASCII 与中文注释文本，保持无依赖）。
  static Uint8List utf8Encode(String s) {
    final List<int> out = <int>[];
    for (final int rune in s.runes) {
      if (rune < 0x80) {
        out.add(rune);
      } else if (rune < 0x800) {
        out.add(0xC0 | (rune >> 6));
        out.add(0x80 | (rune & 0x3F));
      } else if (rune < 0x10000) {
        out.add(0xE0 | (rune >> 12));
        out.add(0x80 | ((rune >> 6) & 0x3F));
        out.add(0x80 | (rune & 0x3F));
      } else {
        out.add(0xF0 | (rune >> 18));
        out.add(0x80 | ((rune >> 12) & 0x3F));
        out.add(0x80 | ((rune >> 6) & 0x3F));
        out.add(0x80 | (rune & 0x3F));
      }
    }
    return Uint8List.fromList(out);
  }

  /// UTF-8 解码（容错）。
  static String utf8Decode(Uint8List d, [int start = 0, int? end]) {
    final int stop = end ?? d.length;
    final StringBuffer sb = StringBuffer();
    int i = start;
    while (i < stop) {
      final int b = d[i];
      if (b < 0x80) {
        sb.writeCharCode(b);
        i++;
      } else if (b >= 0xC0 && b < 0xE0 && i + 1 < stop) {
        sb.writeCharCode(((b & 0x1F) << 6) | (d[i + 1] & 0x3F));
        i += 2;
      } else if (b >= 0xE0 && b < 0xF0 && i + 2 < stop) {
        sb.writeCharCode(
            ((b & 0x0F) << 12) | ((d[i + 1] & 0x3F) << 6) | (d[i + 2] & 0x3F));
        i += 3;
      } else if (b >= 0xF0 && i + 3 < stop) {
        sb.writeCharCode(((b & 0x07) << 18) |
            ((d[i + 1] & 0x3F) << 12) |
            ((d[i + 2] & 0x3F) << 6) |
            (d[i + 3] & 0x3F));
        i += 4;
      } else {
        i++;
      }
    }
    return sb.toString();
  }

  /// 人类可读的字节数。
  static String humanSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const List<String> units = <String>['KB', 'MB', 'GB', 'TB'];
    double value = bytes / 1024;
    int unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unit]}';
  }

  /// 十六进制摘要，用于「容器结构」调试面板。
  static String hexPreview(Uint8List d, int maxBytes) {
    final int n = d.length < maxBytes ? d.length : maxBytes;
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < n; i++) {
      if (i > 0) sb.write(' ');
      sb.write(d[i].toRadixString(16).padLeft(2, '0'));
    }
    if (d.length > n) sb.write(' …');
    return sb.toString();
  }
}
