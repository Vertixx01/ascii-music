import 'dart:convert';
import 'dart:typed_data';

/// Repackages the Opus audio in a WebM file as an Ogg Opus file, with tags and a cover, without
/// decoding a sample. Phones have no ffmpeg; this is all online fetching needs there, since
/// YouTube's best audio is already Opus.
Uint8List webmToOggOpus(Uint8List webm, {Map<String, String> tags = const {}, Uint8List? cover, String coverMime = 'image/jpeg'}) {
  final parsed = _readWebm(webm);
  final out = _OggWriter(serial: 0x41534349);
  // The Opus header and the tags each finish a page of their own, as the format requires.
  out.packet(parsed.head, first: true);
  out.flush();
  out.packet(_opusTags(tags, cover, coverMime));
  out.flush();
  var granule = 0;
  for (var n = 0; n < parsed.frames.length; n++) {
    final frame = parsed.frames[n];
    granule += _samples(frame);
    out.packet(frame, granule: granule, last: n == parsed.frames.length - 1);
  }
  out.flush();
  return out.bytes();
}

class _Webm {
  _Webm(this.head, this.frames);
  final Uint8List head;
  final List<Uint8List> frames;
}

const _masters = {
  0x18538067, // Segment
  0x1654AE6B, // Tracks
  0xAE, // TrackEntry
  0x1F43B675, // Cluster
  0xA0, // BlockGroup
};

_Webm _readWebm(Uint8List data) {
  Uint8List? head;
  var codec = '';
  var audioTrack = -1;
  var trackNumber = -1;
  final frames = <Uint8List>[];
  var pos = 0;

  int vint({required bool keepMarker}) {
    if (pos >= data.length) throw const FormatException('WebM ends early');
    final first = data[pos];
    var length = 1;
    while (length <= 8 && (first & (0x80 >> (length - 1))) == 0) {
      length++;
    }
    if (length > 8) throw const FormatException('bad WebM number');
    var value = keepMarker ? first : first & (0xFF >> length);
    var allOnes = value == (0xFF >> length);
    for (var n = 1; n < length; n++) {
      final byte = data[pos + n];
      if (byte != 0xFF) allOnes = false;
      value = (value << 8) | byte;
    }
    pos += length;
    // An all-ones size means "unknown": the element runs to the end of its parent.
    return !keepMarker && allOnes ? -1 : value;
  }

  int uint(int start, int size) {
    var value = 0;
    for (var n = 0; n < size; n++) {
      value = (value << 8) | data[start + n];
    }
    return value;
  }

  void block(int start, int end) {
    final saved = pos;
    pos = start;
    final track = vint(keepMarker: false);
    pos += 2; // timecode
    final flags = data[pos++];
    if (track != audioTrack && audioTrack >= 0) {
      pos = saved;
      return;
    }
    final lacing = (flags >> 1) & 3;
    if (lacing == 0) {
      frames.add(Uint8List.sublistView(data, pos, end));
    } else {
      final count = data[pos++] + 1;
      final sizes = <int>[];
      if (lacing == 1) {
        // Xiph lacing: runs of 255.
        for (var n = 0; n < count - 1; n++) {
          var size = 0;
          int byte;
          do {
            byte = data[pos++];
            size += byte;
          } while (byte == 255);
          sizes.add(size);
        }
      } else if (lacing == 3) {
        // EBML lacing: a size, then signed differences.
        var size = vint(keepMarker: false);
        sizes.add(size);
        for (var n = 1; n < count - 1; n++) {
          final before = pos;
          final raw = vint(keepMarker: false);
          final bits = 7 * (pos - before);
          size += raw - ((1 << (bits - 1)) - 1);
          sizes.add(size);
        }
      } else {
        final each = (end - pos) ~/ count;
        for (var n = 0; n < count - 1; n++) {
          sizes.add(each);
        }
      }
      for (final size in sizes) {
        frames.add(Uint8List.sublistView(data, pos, pos + size));
        pos += size;
      }
      frames.add(Uint8List.sublistView(data, pos, end));
    }
    pos = saved;
  }

  while (pos < data.length) {
    final id = vint(keepMarker: true);
    final size = vint(keepMarker: false);
    if (_masters.contains(id)) {
      if (id == 0xAE) {
        codec = '';
        trackNumber = -1;
      }
      continue; // step inside
    }
    if (size < 0) throw const FormatException('WebM element of unknown size');
    final start = pos;
    final end = start + size;
    if (end > data.length) break; // a cut-off last element: keep what came before it
    switch (id) {
      case 0xD7: // TrackNumber
        trackNumber = uint(start, size);
      case 0x86: // CodecID
        codec = ascii.decode(data.sublist(start, end), allowInvalid: true);
      case 0x63A2: // CodecPrivate: the OpusHead packet itself
        if (codec == 'A_OPUS' || codec.isEmpty) head = Uint8List.fromList(data.sublist(start, end));
      case 0xA3 || 0xA1: // SimpleBlock, Block
        block(start, end);
    }
    if (codec == 'A_OPUS' && trackNumber >= 0 && audioTrack < 0) audioTrack = trackNumber;
    pos = end;
  }
  if (head == null || !ascii.decode(head.sublist(0, 8), allowInvalid: true).startsWith('OpusHead')) {
    throw const FormatException('no Opus audio in this WebM');
  }
  if (frames.isEmpty) throw const FormatException('no audio frames in this WebM');
  return _Webm(head, frames);
}

/// Samples at 48 kHz in one Opus packet, read from its table-of-contents byte.
int _samples(Uint8List packet) {
  if (packet.isEmpty) return 0;
  final toc = packet[0];
  final config = toc >> 3;
  final int tenthsMs;
  if (config < 12) {
    tenthsMs = const [100, 200, 400, 600][config % 4];
  } else if (config < 16) {
    tenthsMs = const [100, 200][config % 2];
  } else {
    tenthsMs = const [25, 50, 100, 200][config % 4];
  }
  final code = toc & 3;
  final frames = code == 0 ? 1 : (code < 3 ? 2 : (packet.length > 1 ? packet[1] & 0x3F : 1));
  return frames * tenthsMs * 48 ~/ 10;
}

Uint8List _opusTags(Map<String, String> tags, Uint8List? cover, String coverMime) {
  final out = BytesBuilder();
  void u32(int value) => out.add((ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List());
  void text(String value) {
    final bytes = utf8.encode(value);
    u32(bytes.length);
    out.add(bytes);
  }

  final comments = [
    for (final MapEntry(:key, :value) in tags.entries)
      if (value.isNotEmpty) '${key.toUpperCase()}=$value',
    if (cover != null) 'METADATA_BLOCK_PICTURE=${base64.encode(_flacPicture(cover, coverMime))}',
  ];
  out.add(ascii.encode('OpusTags'));
  text('ascii-music');
  u32(comments.length);
  comments.forEach(text);
  return out.toBytes();
}

Uint8List _flacPicture(Uint8List image, String mime) {
  final out = BytesBuilder();
  void u32(int value) => out.add((ByteData(4)..setUint32(0, value)).buffer.asUint8List());
  u32(3); // front cover
  u32(mime.length);
  out.add(ascii.encode(mime));
  u32(0); // no description
  u32(0);
  u32(0);
  u32(0);
  u32(0);
  u32(image.length);
  out.add(image);
  return out.toBytes();
}

/// Lays packets out in Ogg pages of up to 255 segments.
class _OggWriter {
  _OggWriter({required this.serial});
  final int serial;
  final _out = BytesBuilder(copy: false);
  final _segments = <int>[];
  final _body = BytesBuilder(copy: false);
  var _sequence = 0;
  var _granule = 0;
  var _first = false;
  var _continued = false;

  void packet(Uint8List data, {int granule = 0, bool first = false, bool last = false}) {
    if (first) _first = true;
    var offset = 0;
    while (true) {
      final left = data.length - offset;
      final take = left >= 255 ? 255 : left;
      _segments.add(take);
      _body.add(Uint8List.sublistView(data, offset, offset + take));
      offset += take;
      if (take < 255) break;
      if (_segments.length == 255) {
        // The packet carries on in the next page; this page completes no packet.
        _page(granule: -1, last: false);
        _continued = true;
      }
    }
    _granule = granule;
    if (last) {
      _page(granule: _granule, last: true);
    } else if (_segments.length >= 240) {
      _page(granule: _granule, last: false);
    }
  }

  void flush() {
    if (_segments.isNotEmpty) _page(granule: _granule, last: false);
  }

  void _page({required int granule, required bool last}) {
    final body = _body.takeBytes();
    final header = ByteData(27 + _segments.length);
    header.setUint8(0, 0x4F);
    header.setUint8(1, 0x67);
    header.setUint8(2, 0x67);
    header.setUint8(3, 0x53);
    header.setUint8(4, 0);
    header.setUint8(5, (_continued ? 1 : 0) | (_first ? 2 : 0) | (last ? 4 : 0));
    header.setInt64(6, granule, Endian.little);
    header.setUint32(14, serial, Endian.little);
    header.setUint32(18, _sequence++, Endian.little);
    header.setUint32(22, 0, Endian.little);
    header.setUint8(26, _segments.length);
    for (var n = 0; n < _segments.length; n++) {
      header.setUint8(27 + n, _segments[n]);
    }
    final headerBytes = header.buffer.asUint8List();
    var crc = _crc(0, headerBytes);
    crc = _crc(crc, body);
    header.setUint32(22, crc, Endian.little);
    _out.add(headerBytes);
    _out.add(body);
    _segments.clear();
    _first = false;
    _continued = false;
  }

  Uint8List bytes() => _out.takeBytes();
}

final _crcTable = List<int>.generate(256, (n) {
  var r = n << 24;
  for (var bit = 0; bit < 8; bit++) {
    r = (r & 0x80000000) != 0 ? ((r << 1) ^ 0x04C11DB7) & 0xFFFFFFFF : (r << 1) & 0xFFFFFFFF;
  }
  return r;
});

int _crc(int crc, Uint8List data) {
  for (final byte in data) {
    crc = ((crc << 8) & 0xFFFFFFFF) ^ _crcTable[((crc >> 24) & 0xFF) ^ byte];
  }
  return crc;
}
