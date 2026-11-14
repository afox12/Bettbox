import 'dart:convert';

import 'package:collection/collection.dart';

/// Core RawConfig exports use `rule`, while YAML and script output use `rules`.
/// Keep the canonical key authoritative when both are present, including an
/// intentionally empty rule list produced by a script.
Map<String, dynamic> normalizeEditableProfileConfig(
  Map<String, dynamic> source,
) {
  final result = <String, dynamic>{...source};
  final hasLegacyRules = result.containsKey('rule');
  final legacyRules = result.remove('rule');
  if (hasLegacyRules && result['rules'] == null) {
    result['rules'] = legacyRules ?? <String>[];
  }
  for (final key in ['proxies', 'proxy-groups', 'rules']) {
    if (result.containsKey(key) && result[key] == null) {
      result[key] = <dynamic>[];
    }
  }
  for (final key in ['proxy-providers', 'rule-providers']) {
    if (result.containsKey(key) && result[key] == null) {
      result[key] = <String, dynamic>{};
    }
  }
  return result;
}

Map<String, dynamic> decodeEditableProfileConfig(String content) {
  final decoded = jsonDecode(content);
  if (decoded is! Map) throw const FormatException('配置内容不是有效对象');
  return normalizeEditableProfileConfig(<String, dynamic>{...decoded});
}

/// Edits are stored with the profile, separately from the downloaded YAML.
/// Each refresh is merged with these edits instead of replacing them.
class LocalConfigOverrides {
  const LocalConfigOverrides({
    this.entries = const {},
    this.removed = const {},
    this.addedRules = const [],
    this.replacedRules = const {},
    this.removedRules = const {},
    this.targetRenames = const {},
    this.proxyProviderRenames = const {},
    this.ruleProviderRenames = const {},
    this.ruleOrder = const [],
  });

  static const namedSections = {
    'proxies',
    'proxy-groups',
    'proxy-providers',
    'rule-providers',
  };
  final Map<String, Map<String, Map<String, dynamic>>> entries;
  final Map<String, Set<String>> removed;
  final List<String> addedRules;
  final Map<String, String> replacedRules;
  final Set<String> removedRules;
  final Map<String, String> targetRenames;
  final Map<String, String> proxyProviderRenames;
  final Map<String, String> ruleProviderRenames;
  final List<String> ruleOrder;

  int get changeCount =>
      entries.values.fold<int>(0, (count, values) => count + values.length) +
      removed.values.fold<int>(0, (count, values) => count + values.length) +
      addedRules.length +
      replacedRules.length +
      removedRules.length +
      (ruleOrder.isEmpty ? 0 : 1);
  bool get isEmpty =>
      changeCount == 0 &&
      targetRenames.isEmpty &&
      proxyProviderRenames.isEmpty &&
      ruleProviderRenames.isEmpty;

  factory LocalConfigOverrides.fromJson(Map<String, dynamic> json) {
    Map<String, String> strings(dynamic value) => value is Map
        ? {for (final e in value.entries) e.key.toString(): e.value.toString()}
        : {};
    List<String> list(dynamic value) =>
        value is List ? value.whereType<String>().toList() : [];
    final rawEntries = json['entries'];
    final rawRemoved = json['removed'];
    return LocalConfigOverrides(
      entries: rawEntries is Map
          ? {
              for (final section in rawEntries.entries)
                if (namedSections.contains(section.key) && section.value is Map)
                  section.key.toString(): {
                    for (final entry in (section.value as Map).entries)
                      if (entry.value is Map)
                        entry.key.toString(): Map<String, dynamic>.from(
                          entry.value as Map,
                        ),
                  },
            }
          : {},
      removed: rawRemoved is Map
          ? {
              for (final section in rawRemoved.entries)
                if (namedSections.contains(section.key))
                  section.key.toString(): list(section.value).toSet(),
            }
          : {},
      addedRules: list(json['addedRules']),
      replacedRules: strings(json['replacedRules']),
      removedRules: list(json['removedRules']).toSet(),
      targetRenames: strings(json['targetRenames']),
      proxyProviderRenames: strings(json['proxyProviderRenames']),
      ruleProviderRenames: strings(json['ruleProviderRenames']),
      ruleOrder: list(json['ruleOrder']),
    );
  }

  Map<String, dynamic> toJson() => {
    'entries': entries,
    'removed': {for (final e in removed.entries) e.key: e.value.toList()},
    'addedRules': addedRules,
    'replacedRules': replacedRules,
    'removedRules': removedRules.toList(),
    'targetRenames': targetRenames,
    'proxyProviderRenames': proxyProviderRenames,
    'ruleProviderRenames': ruleProviderRenames,
    'ruleOrder': ruleOrder,
  };

  LocalConfigOverrides _copy({
    Map<String, Map<String, Map<String, dynamic>>>? entries,
    Map<String, Set<String>>? removed,
    List<String>? addedRules,
    Map<String, String>? replacedRules,
    Set<String>? removedRules,
    Map<String, String>? targetRenames,
    Map<String, String>? proxyProviderRenames,
    Map<String, String>? ruleProviderRenames,
    List<String>? ruleOrder,
  }) => LocalConfigOverrides(
    entries: entries ?? this.entries,
    removed: removed ?? this.removed,
    addedRules: addedRules ?? this.addedRules,
    replacedRules: replacedRules ?? this.replacedRules,
    removedRules: removedRules ?? this.removedRules,
    targetRenames: targetRenames ?? this.targetRenames,
    proxyProviderRenames: proxyProviderRenames ?? this.proxyProviderRenames,
    ruleProviderRenames: ruleProviderRenames ?? this.ruleProviderRenames,
    ruleOrder: ruleOrder ?? this.ruleOrder,
  );

  LocalConfigOverrides upsertNamed(
    String section,
    Map<String, dynamic> value, {
    String? previousName,
  }) {
    _checkSection(section);
    final name = value['name']?.toString().trim() ?? '';
    if (name.isEmpty) throw const FormatException('名称不能为空');
    var result = this;
    if (previousName != null && previousName != name) {
      result = result.removeNamed(section, previousName, replacement: name);
    }
    final sectionEntries = {...?result.entries[section]};
    sectionEntries[name] = _clone({...value, 'name': name});
    final sectionRemoved = {...?result.removed[section]}..remove(name);
    // Reusing a previously deleted name makes it a live target again.
    return result._copy(
      entries: {...result.entries, section: sectionEntries},
      removed: {...result.removed, section: sectionRemoved},
      targetRenames: section == 'proxies' || section == 'proxy-groups'
          ? ({...result.targetRenames}..remove(name))
          : null,
      proxyProviderRenames: section == 'proxy-providers'
          ? ({...result.proxyProviderRenames}..remove(name))
          : null,
      ruleProviderRenames: section == 'rule-providers'
          ? ({...result.ruleProviderRenames}..remove(name))
          : null,
    );
  }

  LocalConfigOverrides removeNamed(
    String section,
    String name, {
    String replacement = 'DIRECT',
  }) {
    _checkSection(section);
    final sectionEntries = {...?entries[section]}..remove(name);
    return _copy(
      entries: {...entries, section: sectionEntries},
      removed: {
        ...removed,
        section: {...?removed[section], name},
      },
      targetRenames: section == 'proxies' || section == 'proxy-groups'
          ? {...targetRenames, name: replacement}
          : null,
      proxyProviderRenames: section == 'proxy-providers'
          ? {
              ...proxyProviderRenames,
              name: replacement == 'DIRECT' ? '' : replacement,
            }
          : null,
      ruleProviderRenames: section == 'rule-providers'
          ? {
              ...ruleProviderRenames,
              name: replacement == 'DIRECT' ? '' : replacement,
            }
          : null,
    );
  }

  LocalConfigOverrides upsertRule(String rule, {String? previousRule}) {
    rule = rule.trim();
    if (rule.isEmpty) throw const FormatException('规则不能为空');
    final added = [...addedRules];
    final replaced = {...replacedRules};
    final deleted = {...removedRules}
      ..removeWhere((item) => _rewriteRule(item) == _rewriteRule(rule));
    final previousKey = previousRule == null
        ? null
        : _rewriteRule(previousRule);
    final addedIndex = previousKey == null
        ? -1
        : added.indexWhere((item) => _rewriteRule(item) == previousKey);
    if (previousRule == null) {
      if (!added.any((item) => _rewriteRule(item) == _rewriteRule(rule))) {
        added.insert(0, rule);
      }
    } else if (addedIndex >= 0) {
      added[addedIndex] = rule;
    } else {
      final original =
          replaced.entries
              .firstWhereOrNull((e) => _rewriteRule(e.value) == previousKey)
              ?.key ??
          previousRule;
      replaced[original] = rule;
      deleted.removeWhere(
        (item) => _rewriteRule(item) == _rewriteRule(original),
      );
    }
    return _copy(
      addedRules: added,
      replacedRules: replaced,
      removedRules: deleted,
      ruleOrder: [
        if (previousRule == null && ruleOrder.isNotEmpty) rule,
        for (final item in ruleOrder)
          if (previousRule != null || _rewriteRule(item) != _rewriteRule(rule))
            previousKey != null && _rewriteRule(item) == previousKey
                ? rule
                : item,
      ],
    );
  }

  LocalConfigOverrides removeRule(String rule) {
    final key = _rewriteRule(rule);
    final added = [...addedRules]
      ..removeWhere((item) => _rewriteRule(item) == key);
    final replaced = {...replacedRules};
    final originals = replaced.entries
        .where((e) => _rewriteRule(e.value) == key)
        .map((e) => e.key)
        .toList();
    for (final original in originals) {
      replaced.remove(original);
    }
    return _copy(
      addedRules: added,
      replacedRules: replaced,
      // Always record a tombstone: a subscription may later contain this rule.
      removedRules: {...removedRules, rule, ...originals},
      ruleOrder: ruleOrder.where((e) => _rewriteRule(e) != key).toList(),
    );
  }

  LocalConfigOverrides setRuleOrder(List<String> rules) =>
      _copy(ruleOrder: rules.toSet().toList());

  String resolveTarget(String name) => _resolve(name, targetRenames);

  /// Does not mutate [source]. Unedited upstream entries continue to update.
  Map<String, dynamic> apply(Map<String, dynamic> source) {
    final result = normalizeEditableProfileConfig(_clone(source));
    if (isEmpty) return result;
    for (final section in namedSections) {
      if (section.endsWith('-providers')) {
        final original = result[section];
        final merged = <String, dynamic>{
          if (original is Map) ...Map<String, dynamic>.from(original),
        };
        for (final name in removed[section] ?? const <String>{}) {
          merged.remove(name);
        }
        for (final entry
            in (entries[section] ?? const <String, Map<String, dynamic>>{})
                .entries) {
          merged[entry.key] = {...entry.value}..remove('name');
        }
        if (merged.isNotEmpty || result.containsKey(section)) {
          result[section] = merged;
        }
      } else {
        final original = result[section];
        final overrides =
            entries[section] ?? const <String, Map<String, dynamic>>{};
        final seen = <String>{};
        final merged = <dynamic>[];
        if (original is List) {
          for (final value in original) {
            if (value is! Map) {
              merged.add(value);
              continue;
            }
            final name = value['name']?.toString() ?? '';
            if (removed[section]?.contains(name) ?? false) continue;
            seen.add(name);
            merged.add(
              overrides[name] == null ? value : _clone(overrides[name]!),
            );
          }
        }
        for (final entry in overrides.entries) {
          if (!seen.contains(entry.key)) merged.add(_clone(entry.value));
        }
        if (merged.isNotEmpty || result.containsKey(section)) {
          result[section] = merged;
        }
      }
    }

    final groups = result['proxy-groups'];
    if (groups is List) {
      for (final group in groups.whereType<Map>()) {
        if (group['proxies'] is List) {
          group['proxies'] = (group['proxies'] as List)
              .map((value) => resolveTarget(value.toString()))
              .toSet()
              .toList();
        }
        if (group['use'] is List) {
          group['use'] = (group['use'] as List)
              .map((value) => _resolve(value.toString(), proxyProviderRenames))
              .where((name) => name.isNotEmpty)
              .toSet()
              .toList();
        }
        if ((group['proxies'] is! List || (group['proxies'] as List).isEmpty) &&
            (group['use'] is! List || (group['use'] as List).isEmpty) &&
            group['include-all'] != true &&
            group['include-all-proxies'] != true &&
            group['include-all-providers'] != true) {
          group['proxies'] = ['DIRECT'];
        }
      }
    }
    final proxies = result['proxies'];
    if (proxies is List) {
      for (final proxy in proxies.whereType<Map>()) {
        if (proxy['dialer-proxy'] is String) {
          proxy['dialer-proxy'] = resolveTarget(
            proxy['dialer-proxy'] as String,
          );
        }
      }
    }
    for (final section in ['proxy-providers', 'rule-providers']) {
      final providers = result[section];
      if (providers is Map) {
        for (final provider in providers.values.whereType<Map>()) {
          if (provider['proxy'] is String) {
            provider['proxy'] = resolveTarget(provider['proxy'] as String);
          }
        }
      }
    }

    final upstream = (result['rules'] as List? ?? const [])
        .whereType<String>()
        .toList();
    final upstreamKeys = upstream.map(_rewriteRule).whereType<String>().toSet();
    final deletedKeys = removedRules
        .map(_rewriteRule)
        .whereType<String>()
        .toSet();
    final replacements = <String, String>{};
    for (final entry in replacedRules.entries) {
      final key = _rewriteRule(entry.key);
      if (key != null) replacements[key] = entry.value;
    }
    final edited = <String>[
      ...addedRules,
      // Retain a modified rule even if its original disappears upstream.
      for (final entry in replacedRules.entries)
        if (!upstreamKeys.contains(_rewriteRule(entry.key)) &&
            !deletedKeys.contains(_rewriteRule(entry.key)))
          entry.value,
      for (final rule in upstream)
        if (!deletedKeys.contains(_rewriteRule(rule)))
          replacements[_rewriteRule(rule)] ?? rule,
    ];
    var rules = edited.map(_rewriteRule).whereType<String>().toSet().toList();
    if (ruleOrder.isNotEmpty) {
      final order = ruleOrder.map(_rewriteRule).whereType<String>().toSet();
      final available = rules.toSet();
      rules = [
        for (final rule in order)
          if (available.contains(rule)) rule,
        for (final rule in rules)
          if (!order.contains(rule)) rule,
      ];
    }
    final customFinal = addedRules
        .map(_rewriteRule)
        .whereType<String>()
        .firstWhereOrNull(_isFinal);
    final finals = rules.where(_isFinal).toList();
    rules = [
      ...rules.where((rule) => !_isFinal(rule)),
      if (customFinal != null) customFinal else ...finals,
    ];
    if (result.containsKey('rules') || rules.isNotEmpty) {
      result['rules'] = rules;
    }
    final subRules = result['sub-rules'];
    if (subRules is Map) {
      for (final name in subRules.keys.toList()) {
        if (subRules[name] is List) {
          subRules[name] = (subRules[name] as List)
              .whereType<String>()
              .map(_rewriteRule)
              .whereType<String>()
              .toList();
        }
      }
    }
    return result;
  }

  String? _rewriteRule(String rule) {
    var deletedProvider = false;
    if (ruleProviderRenames.isNotEmpty && rule.contains('RULE-SET')) {
      final names = ruleProviderRenames.keys.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      final pattern = RegExp(
        r'(^|[(,])(\s*RULE-SET\s*,\s*)('
        '${names.map(RegExp.escape).join('|')}'
        r')(?=\s*(?:,|\)))',
      );
      rule = rule.replaceAllMapped(pattern, (match) {
        final name = _resolve(match[3]!, ruleProviderRenames);
        if (name.isEmpty) deletedProvider = true;
        return '${match[1]}${match[2]}$name';
      });
    }
    if (deletedProvider) return null;
    final parts = _ruleParts(rule);
    if (parts.length < 2 || parts.first.trim() == 'SUB-RULE') return rule;
    var index = parts.length - 1;
    while (index > 1 &&
        const {'no-resolve', 'src'}.contains(parts[index].trim())) {
      index--;
    }
    parts[index] = resolveTarget(parts[index].trim());
    return parts.join(',');
  }

  static List<String> _ruleParts(String rule) {
    final parts = <String>[];
    var depth = 0;
    var start = 0;
    for (var i = 0; i < rule.length; i++) {
      if (rule[i] == '(') depth++;
      if (rule[i] == ')') depth--;
      if (rule[i] == ',' && depth == 0) {
        parts.add(rule.substring(start, i));
        start = i + 1;
      }
    }
    parts.add(rule.substring(start));
    return parts;
  }

  static bool _isFinal(String rule) =>
      rule.startsWith('MATCH,') || rule.startsWith('FINAL,');
  static String _resolve(String name, Map<String, String> renames) {
    final visited = <String>{};
    while (renames.containsKey(name) && visited.add(name)) {
      name = renames[name]!;
    }
    return name;
  }

  static Map<String, dynamic> _clone(Map<String, dynamic> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
  static void _checkSection(String section) {
    if (!namedSections.contains(section)) {
      throw FormatException('不支持的配置类型：$section');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LocalConfigOverrides &&
      const DeepCollectionEquality().equals(toJson(), other.toJson());
  @override
  int get hashCode => const DeepCollectionEquality().hash(toJson());
}
