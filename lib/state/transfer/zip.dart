import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show Deflate, Inflate, getCrc32;

/// The bytes of a file from one place to another, so a zip of any size is never read whole.
typedef ReadBytes = Future<Uint8List> Function(int from, int to);

/// Why a zip was not read, in words for the person.
class ZipProblem implements Exception {
  final String message;
  const ZipProblem(this.message);

  static const damaged = ZipProblem('This file is damaged, or it did not download whole. Download it again.');

  @override
  String toString() => message;
}

/// A file inside a zip.
class ZipEntry {
  final String name;
  final int size;
  final int _packed;
  final int _method;
  final int _crc;
  final int _at;
  final int _nameLength;
  final ZipReader _zip;

  const ZipEntry._(this._zip, this.name, this.size, this._packed, this._method, this._crc, this._at, this._nameLength);

  /// Throws [ZipProblem] when it is damaged.
  Future<Uint8List> read() => _zip._readEntry(this);

  /// Whether [o], in another part of the same download, is this file again.
  bool same(ZipEntry o) => o._crc == _crc && o.size == size;
}

/// Reads a zip a piece at a time: its list of files first, then each file when it is asked for.
class ZipReader {
  final ReadBytes _read;
  final int _length;
  final entries = <ZipEntry>[];

  ZipReader._(this._read, this._length);

  static const _end = 0x06054b50;
  static const _end64 = 0x06064b50;
  static const _locator64 = 0x07064b50;
  static const _central = 0x02014b50;
  static const _local = 0x04034b50;
  static const _full = 0xffffffff;

  /// The first bytes of a zip.
  static bool isZip(Uint8List start) =>
      start.length >= 4 && start[0] == 0x50 && start[1] == 0x4b && (start[2] == 3 || start[2] == 5);

  static ByteData _data(Uint8List b) => ByteData.sublistView(b);

  static int _long(ByteData d, int at) =>
      d.getUint32(at, Endian.little) + d.getUint32(at + 4, Endian.little) * 0x100000000;

  static Future<ZipReader> open(int length, ReadBytes read) async {
    final zip = ZipReader._(read, length);
    try {
      await zip._list();
    } on RangeError {
      throw ZipProblem.damaged;
    }
    return zip;
  }

  Future<void> _list() async {
    final from = math.max(0, _length - 65557);
    final tail = await _read(from, _length);
    final t = _data(tail);
    var at = tail.length - 22;
    while (at >= 0 && t.getUint32(at, Endian.little) != _end) {
      at--;
    }
    if (at < 0) throw ZipProblem.damaged;
    var size = t.getUint32(at + 12, Endian.little);
    var start = t.getUint32(at + 16, Endian.little);
    if (at >= 20 && t.getUint32(at - 20, Endian.little) == _locator64) {
      final where = _long(t, at - 12);
      final e = _data(await _read(where, where + 56));
      if (e.getUint32(0, Endian.little) != _end64) throw ZipProblem.damaged;
      size = _long(e, 40);
      start = _long(e, 48);
    }
    if (start + size > _length) throw ZipProblem.damaged;
    final list = await _read(start, start + size);
    final d = _data(list);
    var p = 0;
    while (p + 46 <= list.length && d.getUint32(p, Endian.little) == _central) {
      final flags = d.getUint16(p + 8, Endian.little);
      final nameLength = d.getUint16(p + 28, Endian.little);
      final extraLength = d.getUint16(p + 30, Endian.little);
      final commentLength = d.getUint16(p + 32, Endian.little);
      var packed = d.getUint32(p + 20, Endian.little);
      var plain = d.getUint32(p + 24, Endian.little);
      var local = d.getUint32(p + 42, Endian.little);
      var x = p + 46 + nameLength;
      final extraEnd = x + extraLength;
      while (x + 4 <= extraEnd) {
        final id = d.getUint16(x, Endian.little);
        final n = d.getUint16(x + 2, Endian.little);
        if (id == 1) {
          var v = x + 4;
          int next(int now) {
            if (now != _full) return now;
            v += 8;
            return _long(d, v - 8);
          }

          plain = next(plain);
          packed = next(packed);
          local = next(local);
        }
        x += 4 + n;
      }
      final name = _name(Uint8List.sublistView(list, p + 46, p + 46 + nameLength));
      if (!name.endsWith('/')) {
        // The first bit says that it is behind a password: it reads as damaged.
        final method = flags & 1 == 1 ? -1 : d.getUint16(p + 10, Endian.little);
        entries.add(
          ZipEntry._(this, name, plain, packed, method, d.getUint32(p + 16, Endian.little), local, nameLength),
        );
      }
      p = extraEnd + commentLength;
    }
  }

  static String _name(Uint8List bytes) {
    try {
      return utf8.decode(bytes).replaceAll(r'\', '/');
    } on FormatException {
      return latin1.decode(bytes).replaceAll(r'\', '/');
    }
  }

  Future<Uint8List> _readEntry(ZipEntry e) async {
    // The local header has notes of its own, whose length only it tells: room for them is read along.
    const spare = 512;
    final head = 30 + e._nameLength;
    var got = await _read(e._at, math.min(_length, e._at + head + spare + e._packed));
    if (got.length < 30 || _data(got).getUint32(0, Endian.little) != _local) throw ZipProblem.damaged;
    final start = 30 + _data(got).getUint16(26, Endian.little) + _data(got).getUint16(28, Endian.little);
    if (got.length < start + e._packed) got = await _read(e._at, math.min(_length, e._at + start + e._packed));
    if (got.length < start + e._packed) throw ZipProblem.damaged;
    final packed = Uint8List.sublistView(got, start, start + e._packed);
    final Uint8List plain;
    try {
      plain = switch (e._method) {
        0 => packed,
        8 => Inflate(packed, uncompressedSize: e.size).getBytes(),
        _ => throw ZipProblem.damaged,
      };
    } on ZipProblem {
      rethrow;
    } on Object {
      throw ZipProblem.damaged;
    }
    if (plain.length != e.size || getCrc32(plain) != e._crc) throw ZipProblem.damaged;
    return plain;
  }
}

/// Writes a zip from front to back, a file at a time: nothing but the list of names is held.
class ZipWriter {
  final Future<void> Function(Uint8List bytes) _write;
  final _directory = BytesBuilder(copy: false);
  final _held = BytesBuilder(copy: false);
  int _at = 0;
  int _count = 0;

  ZipWriter(this._write);

  static const _some = 1 << 20;

  /// How far it is.
  int get length => _at;

  Future<void> _put(Uint8List bytes) async {
    _at += bytes.length;
    _held.add(bytes);
    if (_held.length >= _some) await _flush();
  }

  Future<void> _flush() async {
    if (_held.isNotEmpty) await _write(_held.takeBytes());
  }

  /// [pack] for words; pictures and most files are packed already. A [name] that ends in "/" is a folder.
  Future<void> add(String name, List<Uint8List> parts, {bool pack = false, DateTime? at}) async {
    final called = utf8.encode(name);
    var size = 0;
    var crc = 0;
    for (final p in parts) {
      size += p.length;
      crc = getCrc32(p, crc);
    }
    var body = parts;
    if (pack && parts.length == 1 && size > 0) {
      final small = Deflate(parts.single, inputSize: size).getBytes();
      if (small.length < size) body = [small];
    }
    final method = identical(body, parts) ? 0 : 8;
    final packed = method == 0 ? size : body.single.length;
    final t = (at ?? DateTime.now()).toLocal();
    final year = t.year.clamp(1980, 2107);
    final (time, date) = (t.hour << 11 | t.minute << 5 | t.second ~/ 2, (year - 1980) << 9 | t.month << 5 | t.day);
    final where = _at;

    final local = ByteData(30)
      ..setUint32(0, ZipReader._local, Endian.little)
      ..setUint16(4, 20, Endian.little)
      // Names are UTF-8.
      ..setUint16(6, 0x0800, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint16(10, time, Endian.little)
      ..setUint16(12, date, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, packed, Endian.little)
      ..setUint32(22, size, Endian.little)
      ..setUint16(26, called.length, Endian.little);
    await _put(local.buffer.asUint8List());
    await _put(called);
    for (final b in body) {
      await _put(b);
    }

    final far = where >= ZipReader._full;
    final central = ByteData(46)
      ..setUint32(0, ZipReader._central, Endian.little)
      ..setUint16(4, far ? 45 : 20, Endian.little)
      ..setUint16(6, far ? 45 : 20, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint16(12, time, Endian.little)
      ..setUint16(14, date, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, packed, Endian.little)
      ..setUint32(24, size, Endian.little)
      ..setUint16(28, called.length, Endian.little)
      ..setUint16(30, far ? 12 : 0, Endian.little)
      ..setUint32(38, name.endsWith('/') ? 0x10 : 0, Endian.little)
      ..setUint32(42, far ? ZipReader._full : where, Endian.little);
    _directory
      ..add(central.buffer.asUint8List())
      ..add(called);
    if (far) {
      final extra = ByteData(12)
        ..setUint16(0, 1, Endian.little)
        ..setUint16(2, 8, Endian.little);
      _putLong(extra, 4, where);
      _directory.add(extra.buffer.asUint8List());
    }
    _count++;
  }

  static void _putLong(ByteData d, int at, int v) {
    d
      ..setUint32(at, v % 0x100000000, Endian.little)
      ..setUint32(at + 4, v ~/ 0x100000000, Endian.little);
  }

  Future<void> finish() async {
    final start = _at;
    final list = _directory.takeBytes();
    await _put(list);
    final big = start >= ZipReader._full || _count >= 0xffff;
    if (big) {
      final where = _at;
      final e = ByteData(76)
        ..setUint32(0, ZipReader._end64, Endian.little)
        ..setUint32(4, 44, Endian.little)
        ..setUint16(12, 45, Endian.little)
        ..setUint16(14, 45, Endian.little);
      _putLong(e, 24, _count);
      _putLong(e, 32, _count);
      _putLong(e, 40, list.length);
      _putLong(e, 48, start);
      e.setUint32(56, ZipReader._locator64, Endian.little);
      _putLong(e, 64, where);
      e.setUint32(72, 1, Endian.little);
      await _put(e.buffer.asUint8List());
    }
    final count = big ? 0xffff : _count;
    final end = ByteData(22)
      ..setUint32(0, ZipReader._end, Endian.little)
      ..setUint16(8, count, Endian.little)
      ..setUint16(10, count, Endian.little)
      ..setUint32(12, list.length, Endian.little)
      ..setUint32(16, big ? ZipReader._full : start, Endian.little);
    await _put(end.buffer.asUint8List());
    await _flush();
  }
}
