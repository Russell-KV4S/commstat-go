import 'dart:typed_data';

class DirectedSource {
  const DirectedSource(
    this.token,
    this.name,
    this.offset,
    this.anchor,
    this.caughtUp,
  );
  DirectedSource.selected(this.token, this.name)
    : offset = 0,
      anchor = Uint8List(0),
      caughtUp = false;

  final String token, name;
  final int offset;
  final Uint8List anchor;
  final bool caughtUp;

  DirectedSource atEnd() => DirectedSource(token, name, offset, anchor, true);

  factory DirectedSource.fromRow(Map<String, Object?> row) => DirectedSource(
    row['token'] as String,
    row['name'] as String,
    row['byte_offset'] as int,
    row['anchor'] as Uint8List,
    row['caught_up'] == 1,
  );

  Map<String, Object?> toRow() => {
    'id': 1,
    'token': token,
    'name': name,
    'byte_offset': offset,
    'anchor': anchor,
    'caught_up': caughtUp ? 1 : 0,
  };
}
