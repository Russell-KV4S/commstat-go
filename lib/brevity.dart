import 'dart:convert';

import 'package:flutter/services.dart';

import 'brevity_summary.dart';

/// The eight-character Brevity code from the desktop app:
/// list, event, phase, severity, impact, official response, source, station.
final brevityCodePattern = RegExp(r'(?<![^\s])[0-9][A-Z]{7}(?![^\s])');

const brevityLists = {
  '1': 'Natural Events',
  '2': 'Health Events',
  '3': 'Incidents / Attacks',
  '4': 'Civil Unrest',
  '5': 'Resource Availability',
  '9': 'Community Discussion',
};

/// One choice, or a heading when [code] is empty.
class BrevityOption {
  const BrevityOption.heading(this.name) : code = '', _record = const {};
  const BrevityOption(this.code, this.name, this._record);
  final String code, name;
  final Map<String, dynamic> _record;
  bool get isHeading => code.isEmpty;
  String? default_(String key) => _record[key] as String?;

  /// The list's own wording for this choice; for a Bible verse, the verse text.
  String get narrative => ((_record['narrative'] as String?) ?? '').trim();
}

/// The seven fields chosen after the list.
enum BrevityField { event, phase, severity, impact, response, source, station }

class BrevityData {
  BrevityData(this.id, this._json);

  final String id;
  final Map<String, dynamic> _json;

  static final _letter = RegExp(r'^[A-Z]$');
  static final _cache = <String, Future<BrevityData>>{};

  static Future<BrevityData> load(String id) =>
      _cache.putIfAbsent(id, () async {
        try {
          return BrevityData(
            id,
            jsonDecode(await rootBundle.loadString('assets/brevity/$id.json'))
                as Map<String, dynamic>,
          );
        } catch (_) {
          _cache.remove(id);
          rethrow;
        }
      });

  String get title => brevityLists[id] ?? 'List $id';

  /// The desktop's summary for a complete selection.
  String summaryOf(BrevitySelection selection) =>
      brevitySummary(_json, selection.code!.substring(1));
  bool get social => _json['summary_style'] == 'social';
  bool get _hideReserved => _json['hide_reserved'] != false;

  Map<String, dynamic> _section(String key) =>
      (_json[key] as Map?)?.cast<String, dynamic>() ?? const {};

  Map<String, dynamic> _impactSection(String? event) {
    final overrides = _section('impact_overrides');
    final block = event == null ? null : overrides[event];
    if (block is Map) {
      final inner = block['impacts'];
      return ((inner is Map ? inner : block)).cast<String, dynamic>();
    }
    return _section('shared_impacts');
  }

  Map<String, dynamic> _sectionFor(BrevityField field, String? event) =>
      switch (field) {
        BrevityField.event => _section('emergency_type'),
        BrevityField.phase => _section('status_codes'),
        BrevityField.severity =>
          _json['severity'] != null
              ? _section('severity')
              : _section('public_reaction'),
        BrevityField.impact => _impactSection(event),
        BrevityField.response =>
          _json['official_response'] != null
              ? _section('official_response')
              : _section('shared_impacts'),
        BrevityField.source => _section('information_codes'),
        BrevityField.station => _section('station_response'),
      };

  /// The caption for a field, from the list's own titles.
  String label(BrevityField field) {
    final titles = {..._section('gui_titles'), ..._section('gui_titles_v3')};
    final key = switch (field) {
      BrevityField.event => 'emergency',
      BrevityField.phase => 'status',
      BrevityField.severity => 'severity',
      BrevityField.impact => 'primary',
      BrevityField.response => 'secondary_impact',
      BrevityField.source => 'source',
      BrevityField.station => 'station',
    };
    final text = (titles[key] as String?) ?? field.name;
    return text
        .replaceFirst(RegExp(r'^\d+\.\s*'), '')
        .replaceFirst(RegExp(r':$'), '');
  }

  Map<String, Map<String, dynamic>> _entries(Map<String, dynamic> section) {
    final out = <String, Map<String, dynamic>>{};
    section.forEach((key, value) {
      if (value is! Map) return;
      if (_letter.hasMatch(key) && value.containsKey('name')) {
        out[key] = value.cast<String, dynamic>();
      } else if (key.startsWith('***')) {
        value.forEach((k, v) {
          if (k is String &&
              _letter.hasMatch(k) &&
              v is Map &&
              v.containsKey('name')) {
            out[k] = v.cast<String, dynamic>();
          }
        });
      }
    });
    return out;
  }

  bool _reserved(Map<String, dynamic> e) =>
      (e['name'] as String? ?? '').trim().toLowerCase() == 'reserved';

  /// Choices in the desktop order: Unknown first, then each group.
  List<BrevityOption> options(BrevityField field, {String? event}) {
    final section = _sectionFor(field, event);
    var entries = _entries(section);
    final hide = field == BrevityField.station ? false : _hideReserved;
    if (hide) {
      entries = {
        for (final e in entries.entries)
          if (!_reserved(e.value)) e.key: e.value,
      };
    }
    if (entries.isEmpty) return const [];
    final out = <BrevityOption>[];
    final used = <String>{};
    if (entries.containsKey('A')) {
      out.add(
        BrevityOption(
          'A',
          entries['A']!['name'] as String? ?? 'Unknown',
          entries['A']!,
        ),
      );
      used.add('A');
    }
    final groups = [
      for (final k in section.keys)
        if (k.startsWith('***')) k,
    ];
    final preferred = switch (field) {
      BrevityField.event => _json['emergency_group_order'],
      BrevityField.impact =>
        groups.isNotEmpty ? groups : _json['impact_group_order'],
      BrevityField.response => _json['official_response_group_order'],
      _ => null,
    };
    List<String> ordered;
    if (preferred is List) {
      final order = preferred.cast<String>();
      ordered = [
        ...order.where(section.containsKey),
        ...groups.where((g) => !order.contains(g)),
      ];
    } else {
      ordered = [...groups]
        ..sort((a, b) {
          int rank(String g) {
            final v = section[g];
            return v is Map && v['order'] is num
                ? (v['order'] as num).toInt()
                : 99;
          }

          return rank(a).compareTo(rank(b));
        });
    }
    for (final group in ordered) {
      if (hide && group.toLowerCase().contains('reserved')) continue;
      final data = section[group];
      if (data is! Map) continue;
      final codes = data['items'] is List
          ? [
              for (final c in data['items'] as List)
                if (entries.containsKey(c)) c as String,
            ]
          : (data.keys
                .whereType<String>()
                .where((c) => _letter.hasMatch(c) && entries.containsKey(c))
                .toList()
              ..sort());
      if (codes.isEmpty) continue;
      out.add(BrevityOption.heading(group.replaceAll('***', '').trim()));
      for (final c in codes) {
        out.add(
          BrevityOption(
            c,
            entries[c]!['name'] as String? ?? 'Unknown',
            entries[c]!,
          ),
        );
        used.add(c);
      }
    }
    for (final c in (entries.keys.toList()..sort())) {
      if (!used.contains(c)) {
        out.add(
          BrevityOption(
            c,
            entries[c]!['name'] as String? ?? 'Unknown',
            entries[c]!,
          ),
        );
      }
    }
    return out;
  }

  /// The name of a choice, or '' when it is not in this list.
  String nameOf(BrevityField field, String code, {String? event}) =>
      optionFor(field, code, event: event)?.name ?? '';

  BrevityOption? optionFor(BrevityField field, String code, {String? event}) {
    for (final o in options(field, event: event)) {
      if (o.code == code) return o;
    }
    return null;
  }

  /// The defaults the desktop applies when an event is picked.
  Map<BrevityField, String> defaultsFor(String event) {
    final record = _entries(_section('emergency_type'))[event];
    if (record == null) return const {};
    final out = <BrevityField, String>{};
    void take(String key, BrevityField field) {
      final v = record[key];
      if (v is String && v.isNotEmpty) out[field] = v;
    }

    take('default_phase', BrevityField.phase);
    take('default_response', BrevityField.response);
    take('default_severity', BrevityField.severity);
    take('default_source', BrevityField.source);
    take('default_impact', BrevityField.impact);
    take('default_station', BrevityField.station);
    return out;
  }
}

/// A code being built.
class BrevitySelection {
  BrevitySelection(this.list);

  final String list;
  final Map<BrevityField, String> codes = {};

  bool get complete => BrevityField.values.every(codes.containsKey);

  /// List, event, phase, severity, impact, response, source, station.
  String? get code => complete
      ? list +
            [
              BrevityField.event,
              BrevityField.phase,
              BrevityField.severity,
              BrevityField.impact,
              BrevityField.response,
              BrevityField.source,
              BrevityField.station,
            ].map((f) => codes[f]).join()
      : null;

  static BrevitySelection? parse(String raw) {
    final text = raw.trim().toUpperCase();
    if (!RegExp(r'^[0-9][A-Z]{7}$').hasMatch(text)) return null;
    if (!brevityLists.containsKey(text[0])) return null;
    final s = BrevitySelection(text[0]);
    final order = [
      BrevityField.event,
      BrevityField.phase,
      BrevityField.severity,
      BrevityField.impact,
      BrevityField.response,
      BrevityField.source,
      BrevityField.station,
    ];
    for (var i = 0; i < order.length; i++) {
      s.codes[order[i]] = text[i + 1];
    }
    return s;
  }
}

final _anyCase = RegExp(r'(?<![^\s])[0-9][A-Za-z]{7}(?![^\s])');

/// Puts [code] in the remarks, replacing any code already there.
String insertBrevityCode(String remarks, String code) {
  final text = remarks.trim();
  if (_anyCase.hasMatch(text)) return text.replaceFirst(_anyCase, code);
  return text.isEmpty ? code : '$text $code';
}

/// One decoded code: the list title and a "Caption: choice" line per field.
class BrevityDecoded {
  const BrevityDecoded(this.code, this.title, this.lines, this.summary);
  final String code, title;

  /// The desktop's plain-language text for the whole code.
  final String summary;

  /// Caption, choice name, and a longer description when the list has one.
  final List<(String, String, String)> lines;
}

/// Every Brevity code found in [text], decoded with the bundled lists.
/// A code whose list is not bundled, or that is not a known list, is skipped.
Future<List<BrevityDecoded>> decodeBrevity(String text) async {
  final found = <BrevityDecoded>[];
  for (final match in brevityCodePattern.allMatches(text.toUpperCase())) {
    final selection = BrevitySelection.parse(match[0]!);
    if (selection == null) continue;
    final BrevityData data;
    try {
      data = await BrevityData.load(selection.list);
    } catch (_) {
      continue;
    }
    final event = selection.codes[BrevityField.event];
    final lines = <(String, String, String)>[];
    for (final field in BrevityField.values) {
      final code = selection.codes[field]!;
      final option = data.optionFor(field, code, event: event);
      final name = option?.name ?? '';
      // Short narratives only restate the name; long ones are full text such
      // as a Bible verse.
      final narrative = option?.narrative ?? '';
      final detail =
          narrative.length > 60 && narrative.toLowerCase() != name.toLowerCase()
          ? narrative
          : '';
      lines.add((data.label(field), name.isEmpty ? '($code)' : name, detail));
    }
    found.add(
      BrevityDecoded(
        match[0]!,
        data.title,
        lines,
        data.summaryOf(selection),
      ),
    );
  }
  return found;
}
