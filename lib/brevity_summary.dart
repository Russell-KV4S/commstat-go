/// The plain-language summary the desktop app writes under a Brevity code,
/// ported from `brevity.py` (`generate_summary` and
/// `generate_social_summary`). [json] is one bundled list.
library;

/// [codes] are the seven letters after the list number, in wire order:
/// event, phase, severity, impact, response, source, station.
String brevitySummary(Map<String, dynamic> json, String codes) {
  assert(codes.length == 7);
  final w = _Writer(
    json,
    event: codes[0],
    phase: codes[1],
    severity: codes[2],
    impact: codes[3],
    response: codes[4],
    source: codes[5],
    station: codes[6],
  );
  return json['summary_style'] == 'social' ? w.social() : w.report();
}

typedef _Map = Map<String, dynamic>;

final _letter = RegExp(r'^[A-Z]$');

String _str(Object? value) => value is String ? value : '';

/// The first of [values] that is a non-empty string.
String _first(List<Object?> values) {
  for (final v in values) {
    if (v is String && v.isNotEmpty) return v;
  }
  return '';
}

String _capFirst(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

String _period(String s) => s.endsWith('.') ? s : '$s.';

String _sentence(String s) {
  final t = s.trim();
  return t.isEmpty ? '' : _period(_capFirst(t));
}

String _stripArticle(String s) => s.trim().replaceFirst(
  RegExp(r'^(an|a)\s+', caseSensitive: false),
  '',
);

class _Writer {
  _Writer(
    this.json, {
    required this.event,
    required this.phase,
    required this.severity,
    required this.impact,
    required this.response,
    required this.source,
    required this.station,
  });

  final _Map json;
  final String event, phase, severity, impact, response, source, station;

  _Map _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
  _Map _section(String key) => _map(json[key]);

  _Map get _events => _section('emergency_type');
  _Map get _phases => _section('status_codes');
  _Map get _sources => _section('information_codes');
  _Map get _stations => _section('station_response');
  _Map get _severities => _section('severity').isNotEmpty
      ? _section('severity')
      : _section('public_reaction');
  _Map get _responses => _section('official_response').isNotEmpty
      ? _section('official_response')
      : _section('shared_impacts');
  _Map get _impacts {
    final block = _section('impact_overrides')[event];
    if (block is Map) return _map(block['impacts'] ?? block);
    return _section('shared_impacts');
  }

  /// The record for [code], whether listed directly or inside a `***` group.
  _Map _lookup(_Map section, String code) {
    _Map found = const {};
    section.forEach((key, value) {
      if (value is! Map) return;
      if (key == code && value.containsKey('name')) {
        found = _map(value);
      } else if (key.startsWith('***')) {
        final inner = value[code];
        if (inner is Map && inner.containsKey('name')) found = _map(inner);
      }
    });
    return found;
  }

  (String, _Map)? _group(_Map section, String code) {
    if (code.isEmpty) return null;
    for (final entry in section.entries) {
      final value = entry.value;
      if (!entry.key.startsWith('***') || value is! Map) continue;
      final items = value['items'];
      if ((items is List && items.contains(code)) ||
          (value.containsKey(code) && _letter.hasMatch(code))) {
        return (entry.key, _map(value));
      }
    }
    return null;
  }

  String _groupNarrative(_Map section, String code) =>
      _str(_group(section, code)?.$2['narrative']).trim();

  List<String> _groupDescriptions() {
    final catalog = _section('group_descriptions');
    final out = <String>[];
    final checks = [
      (_events, event),
      (_phases, phase),
      (_impacts, impact),
      (_responses, response),
      (_severities, severity),
      (_sources, source),
      (_stations, station),
    ];
    for (final (section, code) in checks) {
      final group = _group(section, code);
      if (group == null) continue;
      // Event group footers appear only when the event is "Other".
      if (identical(section, checks.first.$1) &&
          _str(_lookup(section, code)['name']).trim().toLowerCase() !=
              'other') {
        continue;
      }
      var text = _str(catalog[group.$1]).trim();
      if (text.isEmpty && group.$2['show_in_report'] == true) {
        text = _str(group.$2['description']).trim();
      }
      if (text.isNotEmpty && !out.contains(text)) out.add(text);
    }
    return out;
  }

  String _lead() {
    final ev = _lookup(_events, event);
    final ph = _lookup(_phases, phase);
    var noun = _first([ev['narrative'], ev['name'], 'an unknown hazard']);
    final groupPhrase = _groupNarrative(_events, event);
    final groupCore = _stripArticle(groupPhrase);
    final nounCore = _stripArticle(noun);
    if (groupCore.isNotEmpty &&
        !nounCore.toLowerCase().contains(groupCore.toLowerCase())) {
      final article = RegExp(r'^[aeiou]', caseSensitive: false)
          .hasMatch(groupCore)
          ? 'an'
          : 'a';
      final hasOne = RegExp(r'^(a|an) ', caseSensitive: false).hasMatch(noun);
      noun = hasOne ? '$article $groupCore $nounCore' : '$groupCore $noun';
    }
    final phaseBit = _str(ph['narrative']);
    final family = _first([ph['family'], 'state']);
    var adj = _str(_lookup(_severities, severity)['narrative']).trim();
    if (adj.toLowerCase() == 'reserved') adj = '';
    final core = _stripArticle(noun);
    final lower = core.toLowerCase();
    final mass =
        lower.startsWith('civil unrest') ||
        lower.startsWith('resource pressure') ||
        lower.startsWith('strain on');
    final hasArticle =
        !mass && RegExp(r'^(an|a) ', caseSensitive: false).hasMatch(noun);
    final article = core.isNotEmpty && 'aeiou'.contains(core[0].toLowerCase())
        ? 'An'
        : 'A';
    if (phase == 'A' || family == 'unknown') {
      const tail = 'is being reported. The phase is unknown.';
      if (adj.isNotEmpty && hasArticle) return 'A $adj $core $tail';
      if (adj.isNotEmpty) return '${_capFirst(adj)} $core $tail';
      if (hasArticle) return '${_capFirst(noun)} $tail';
      if (mass) return '${_capFirst(core)} $tail';
      return '$article $core $tail';
    }
    if (family == 'standalone') {
      final lead = _period(phaseBit);
      if (adj.isNotEmpty && hasArticle) {
        return 'A $adj $core. $lead'.replaceAll('..', '.');
      }
      if (adj.isNotEmpty) {
        return '${_capFirst(adj)} $core. $lead'.replaceAll('..', '.');
      }
      return lead;
    }
    if (adj.isNotEmpty && hasArticle) return 'A $adj $core $phaseBit.';
    if (adj.isNotEmpty) return '${_capFirst(adj)} $core $phaseBit.';
    if (family == 'issued') {
      if (mass) return '${_capFirst(core)} $phaseBit.';
      return '$article $core $phaseBit.';
    }
    if (hasArticle) return '${_capFirst(noun)} $phaseBit.';
    if (mass) return '${_capFirst(core)} $phaseBit.';
    return '$article $core $phaseBit.';
  }

  String report() {
    final sentences = <String>[];
    final lead = _lead();
    var impactText = _str(_lookup(_impacts, impact)['narrative']).trim();
    final expected = 'BCDEFG'.contains(phase);
    final past = 'NOPQRST'.contains(phase);
    var thing = '';
    var plural = false;
    if (impactText.toLowerCase().contains('main concern')) {
      plural = RegExp(
        r'\bare the main concern\b',
        caseSensitive: false,
      ).hasMatch(impactText);
      thing = impactText
          .replaceFirst(
            RegExp(r'\s+are the main concern\.?$', caseSensitive: false),
            '',
          )
          .replaceFirst(
            RegExp(r'\s+is the main concern\.?$', caseSensitive: false),
            '',
          )
          .trim();
    }
    final from = _groupNarrative(_impacts, impact);
    String withFrom(String base) =>
        base.isEmpty ||
            from.isEmpty ||
            base.toLowerCase().contains(from.toLowerCase())
        ? base
        : '$base from $from';
    if (thing.isNotEmpty) {
      thing = withFrom(thing);
    } else {
      impactText = withFrom(impactText);
    }
    if (thing.isNotEmpty) {
      sentences.add(_period(lead));
      final cap = _capFirst(thing);
      final be = plural ? 'are' : 'is';
      sentences.add(
        expected
            ? '$cap $be the potential impact.'
            : past
            ? '$cap ${plural ? 'were' : 'was'} reported.'
            : '$cap $be the main concern.',
      );
    } else {
      sentences.add(lead);
      if (impactText.isNotEmpty) sentences.add(_period(_capFirst(impactText)));
    }
    final reply = _str(_lookup(_responses, response)['narrative']).trim();
    if (reply.isNotEmpty) {
      sentences.add(_period(_capFirst(reply)));
    } else if (response == 'A') {
      sentences.add('Official response is unknown.');
    }
    if (source == 'A') {
      sentences.add('Source and credibility are unknown.');
    } else {
      final text = _str(_lookup(_sources, source)['narrative']).trim();
      if (text.isNotEmpty) sentences.add(_period(_capFirst(text)));
    }
    final own = _str(_lookup(_stations, station)['narrative']).trim();
    if (station == 'A') {
      sentences.add("This station's status is unknown.");
    } else if (own.isNotEmpty) {
      sentences.add(_period(_capFirst(own)));
    }
    final body = sentences
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll('..', '.')
        .trim();
    final extras = _groupDescriptions();
    return extras.isEmpty ? body : '$body\n\n${extras.join('\n\n')}';
  }

  /// List 9: focus, task and status, attitude, outlook, station; the
  /// inspiration last.
  String social() {
    final focus = _lookup(_events, event);
    final task = _lookup(_impacts, impact);
    final status = _lookup(_phases, phase);
    final insp = _lookup(_sources, source);
    bool chosen(String code) => code.isNotEmpty && code != 'A';
    String narrativeOf(_Map section, String code) =>
        _str(_lookup(section, code)['narrative']).trim();

    final fn = _stripArticle(_first([focus['narrative'], focus['name']]).trim());
    final tn = _stripArticle(_first([task['narrative'], task['name']]).trim());
    final sn = _str(status['narrative']).trim().toLowerCase();
    var thing = tn.isNotEmpty && chosen(impact) ? tn : fn;
    if (chosen(event) && fn.isNotEmpty && tn.isNotEmpty && chosen(impact)) {
      if (event == 'X' || event == 'Y') {
        thing = tn;
      } else if (!tn.toLowerCase().contains(fn.toLowerCase()) &&
          !fn.toLowerCase().contains(tn.toLowerCase())) {
        thing = '$tn ($fn)';
      } else {
        thing = tn;
      }
    }
    final parts = <String>[];
    if (thing.isNotEmpty) {
      final lead = sn.startsWith('planning')
          ? "I'm planning $thing"
          : sn.contains('underway')
          ? "I'm working on $thing"
          : sn.contains('finished')
          ? 'I finished $thing'
          : sn.startsWith('stuck')
          ? "I'm stuck on $thing"
          : sn.contains('asking')
          ? "I'm looking for ideas on $thing"
          : sn.contains('offering')
          ? "I'm offering help with $thing"
          : sn.contains('chatting')
          ? 'Just talking about $thing'
          : sn.startsWith('expecting')
          ? "I'm expecting $thing"
          : sn.contains('anticipating')
          ? "I'm anticipating $thing"
          : sn.contains('hoping')
          ? "I'm hoping for $thing"
          : sn.contains('not looking forward')
          ? "I'm not looking forward to $thing"
          : 'On my plate: $thing';
      parts.add(_sentence(lead));
    } else if (sn.isNotEmpty && chosen(phase)) {
      parts.add(_sentence(_str(status['narrative'])));
    }
    for (final (section, code) in [
      (_severities, severity),
      (_responses, response),
      (_stations, station),
    ]) {
      final text = narrativeOf(section, code);
      if (text.isNotEmpty && chosen(code)) parts.add(_sentence(text));
    }
    final body = parts.where((p) => p.isNotEmpty).join(' ');
    final name = _str(insp['name']).trim();
    final text = _str(insp['narrative']).trim();
    if (!chosen(source) ||
        name.toLowerCase() == 'none' ||
        name.toLowerCase() == 'reserved') {
      return body;
    }
    var block = text.toLowerCase() == name.toLowerCase()
        ? name
        : text.isNotEmpty
        ? '$name — $text'
        : name;
    if (block.isEmpty) return body;
    if (!block.endsWith('.')) block = '${block.trimRight()}.';
    final group = _groupNarrative(_sources, source);
    if (group.isNotEmpty) block = '${_period(group.trimRight())}\n$block';
    return body.isNotEmpty ? '$body\n\n$block' : block;
  }
}
