import 'dart:convert';
import 'dart:math';

/// 快手网页端 Kww 请求头生成器。
///
/// 网页端没有 kwfv1 Cookie 时会走兜底签名：把 `${毫秒时间戳}|${8位随机}` 用
/// AES-128-CBC（key/iv 同为固定串）加密后 Base64，再拼接 `###ssrd`。
/// 扫码登录拿到的 Cookie 不含浏览器指纹 kwfv1，这里按同算法实时生成。
class KuaishouKwwSigner {
  static const _key = "K8wm5PvY9nX7qJc2";
  static const _chars =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

  static final Random _random = Random.secure();

  static String generate() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final rand = String.fromCharCodes(
      List.generate(8, (_) => _chars.codeUnitAt(_random.nextInt(62))),
    );
    return "${encryptToBase64("$ts|$rand")}###ssrd";
  }

  static String encryptToBase64(String plainText) {
    final keyBytes = utf8.encode(_key);
    final inputs = utf8.encode(plainText);
    final padLength = 16 - (inputs.length % 16);
    final padded = <int>[...inputs, ...List.filled(padLength, padLength)];
    final roundKeys = _expandKey(keyBytes);
    final out = <int>[];
    var prev = List<int>.from(keyBytes);
    for (var offset = 0; offset < padded.length; offset += 16) {
      final block = List<int>.generate(
        16,
        (i) => padded[offset + i] ^ prev[i],
      );
      final encrypted = _encryptBlock(block, roundKeys);
      out.addAll(encrypted);
      prev = encrypted;
    }
    return base64Encode(out);
  }

  static List<int> _expandKey(List<int> key) {
    final w = List<int>.filled(176, 0);
    for (var i = 0; i < 16; i++) {
      w[i] = key[i];
    }
    const rcon = [0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36];
    for (var i = 16; i < 176; i += 4) {
      var temp = [w[i - 4], w[i - 3], w[i - 2], w[i - 1]];
      if (i % 16 == 0) {
        temp = [
          _sbox[temp[1]] ^ rcon[i ~/ 16 - 1],
          _sbox[temp[2]],
          _sbox[temp[3]],
          _sbox[temp[0]],
        ];
      }
      for (var j = 0; j < 4; j++) {
        w[i + j] = w[i - 16 + j] ^ temp[j];
      }
    }
    return w;
  }

  static List<int> _encryptBlock(List<int> input, List<int> roundKeys) {
    var state = List<int>.from(input);
    _addRoundKey(state, roundKeys, 0);
    for (var round = 1; round < 10; round++) {
      _subBytes(state);
      _shiftRows(state);
      _mixColumns(state);
      _addRoundKey(state, roundKeys, round);
    }
    _subBytes(state);
    _shiftRows(state);
    _addRoundKey(state, roundKeys, 10);
    return state;
  }

  static void _addRoundKey(List<int> state, List<int> keys, int round) {
    final base = round * 16;
    for (var i = 0; i < 16; i++) {
      state[i] ^= keys[base + i];
    }
  }

  static void _subBytes(List<int> state) {
    for (var i = 0; i < 16; i++) {
      state[i] = _sbox[state[i]];
    }
  }

  static void _shiftRows(List<int> state) {
    final next = List<int>.filled(16, 0);
    for (var row = 0; row < 4; row++) {
      for (var col = 0; col < 4; col++) {
        next[row + col * 4] = state[row + ((col + row) % 4) * 4];
      }
    }
    for (var i = 0; i < 16; i++) {
      state[i] = next[i];
    }
  }

  static void _mixColumns(List<int> state) {
    for (var col = 0; col < 4; col++) {
      final i = col * 4;
      final a0 = state[i];
      final a1 = state[i + 1];
      final a2 = state[i + 2];
      final a3 = state[i + 3];
      state[i] = _mul2(a0) ^ _mul3(a1) ^ a2 ^ a3;
      state[i + 1] = a0 ^ _mul2(a1) ^ _mul3(a2) ^ a3;
      state[i + 2] = a0 ^ a1 ^ _mul2(a2) ^ _mul3(a3);
      state[i + 3] = _mul3(a0) ^ a1 ^ a2 ^ _mul2(a3);
    }
  }

  static int _mul2(int value) {
    final shifted = (value << 1) & 0xff;
    return (value & 0x80) != 0 ? shifted ^ 0x1b : shifted;
  }

  static int _mul3(int value) => _mul2(value) ^ value;

  static const List<int> _sbox = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b,
    0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf,
    0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1,
    0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2,
    0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3,
    0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39,
    0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f,
    0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21,
    0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d,
    0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14,
    0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62,
    0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea,
    0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f,
    0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9,
    0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9,
    0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f,
    0xb0, 0x54, 0xbb, 0x16,
  ];
}