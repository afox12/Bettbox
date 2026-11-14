import 'dart:convert';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/config/policy_editor_dialogs.dart';
import 'package:bett_box/views/config/policy_provider_dialog.dart';
import 'package:bett_box/views/config/policy_editor_strings.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

export 'policy_editor_strings.dart';

class PolicyEditorView extends ConsumerStatefulWidget {
  final Future<Map<String, dynamic>> Function(Profile profile)? loadConfig;
  final Future<void> Function(String profileId, LocalConfigOverrides changes)?
  saveConfig;

  const PolicyEditorView({super.key, this.loadConfig, this.saveConfig});

  @override
  ConsumerState<PolicyEditorView> createState() => _PolicyEditorViewState();
}

class _PolicyEditorViewState extends ConsumerState<PolicyEditorView> {
  String? _profileId;
  Map<String, dynamic>? _base;
  LocalConfigOverrides _draft = const LocalConfigOverrides();
  String _saved = '';
  String? _error;
  bool _busy = false;
  int _tab = 0;
  int _loadToken = 0;
  int _profileSelectorRevision = 0;
  String _query = '';
  final _searchController = TextEditingController();

  bool get _dirty => _base != null && jsonEncode(_draft.toJson()) != _saved;
  Map<String, dynamic> get _effective => _draft.apply(_base ?? {});
  String get _section => const [
    'proxy-groups',
    'proxies',
    'rules',
    'proxy-providers',
    'rule-providers',
  ][_tab];

  @override
  void initState() {
    super.initState();
    final profiles = ref.read(profilesProvider);
    _profileId = ref.read(currentProfileIdProvider) ?? profiles.firstOrNull?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final profile = ref.read(profilesProvider).getProfile(_profileId);
    if (profile == null) return;
    final token = ++_loadToken;
    setState(() {
      _busy = true;
      _error = null;
      _base = null;
    });
    try {
      final base =
          await (widget.loadConfig ?? globalState.getEditableProfileConfig)(
            profile,
          );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _base = base;
        _draft = profile.localConfig;
        _saved = jsonEncode(_draft.toJson());
      });
    } catch (error) {
      if (mounted && token == _loadToken) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && token == _loadToken) setState(() => _busy = false);
    }
  }

  Future<bool> _save() async {
    if (_profileId == null || _busy) return false;
    setState(() => _busy = true);
    try {
      await (widget.saveConfig ?? globalState.appController.saveLocalConfig)(
        _profileId!,
        _draft,
      );
      if (!mounted) return true;
      setState(() => _saved = jsonEncode(_draft.toJson()));
      context.showNotifier(
        policyText(
          context,
          '已保存，订阅更新后仍会保留',
          'Saved. Changes are retained when the subscription updates.',
        ),
      );
      return true;
    } catch (error) {
      if (mounted) {
        await globalState.showMessage(
          title: policyText(context, '保存失败', 'Unable to save'),
          message: TextSpan(text: error.toString()),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _leave() async {
    if (_busy) return false;
    if (!_dirty) return true;
    final result = await globalState.showCommonDialog<bool>(
      child: Builder(
        builder: (dialogContext) => CommonDialog(
          title: appLocalizations.saveChanges,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(appLocalizations.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(policyText(context, '放弃修改', 'Discard')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(appLocalizations.save),
            ),
          ],
          child: Text(
            policyText(
              context,
              '保存当前修改后再离开？',
              'Save your changes before leaving?',
            ),
          ),
        ),
      ),
    );
    if (result == null) return false;
    return result ? _save() : true;
  }

  Future<void> _selectProfile(String? id) async {
    if (id == null || id == _profileId) return;
    final leave = await _leave();
    if (!mounted) return;
    if (!leave) {
      setState(() => _profileSelectorRevision++);
      return;
    }
    setState(() => _profileId = id);
    await _load();
  }

  Future<void> _refresh() async {
    if (await _leave() && mounted) await _load();
  }

  List<Map<String, dynamic>> _named(String section) {
    final value = _effective[section];
    if (value is Map) {
      return [
        for (final entry in value.entries)
          if (entry.value is Map)
            {
              ...Map<String, dynamic>.from(entry.value as Map),
              'name': entry.key.toString(),
            },
      ];
    }
    return (value as List? ?? [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  List<String> get _targets => {
    'DIRECT',
    'REJECT',
    'REJECT-DROP',
    'PASS',
    'COMPATIBLE',
    for (final section in ['proxy-groups', 'proxies'])
      for (final item in _named(section)) item['name'].toString(),
  }.toList();

  Future<void> _editNamed([Map<String, dynamic>? item]) async {
    final section = _section;
    final effective = _effective;
    if (section.endsWith('-providers')) {
      final result = await globalState.showCommonDialog<Map<String, dynamic>>(
        child: PolicyProviderDialog(
          isRuleProvider: section == 'rule-providers',
          value: item,
          existingNames:
              _named(section).map((entry) => entry['name'].toString()).toSet()
                ..remove(item?['name']),
          targets: _targets,
        ),
      );
      if (result != null && mounted) {
        setState(
          () => _draft = _draft.upsertNamed(
            section,
            result,
            previousName: item?['name']?.toString(),
          ),
        );
      }
      return;
    }
    final names = <String>{
      for (final type in ['proxy-groups', 'proxies'])
        for (final entry in _named(type)) entry['name'].toString(),
      'DIRECT',
      'REJECT',
      'REJECT-DROP',
      'PASS',
      'COMPATIBLE',
      'GLOBAL',
    }..remove(item?['name']);
    final result = await globalState.showCommonDialog<Map<String, dynamic>>(
      child: PolicyNamedDialog(
        isGroup: section == 'proxy-groups',
        value: item,
        existingNames: names,
        targets: _targets.where((name) => name != item?['name']).toList(),
        providers: (effective['proxy-providers'] as Map? ?? {}).keys
            .map((key) => key.toString())
            .toList(),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _draft = _draft.upsertNamed(
        section,
        result,
        previousName: item?['name']?.toString(),
      );
    });
  }

  Future<void> _editRule([String? rule]) async {
    final effective = _effective;
    final result = await globalState.showCommonDialog<String>(
      child: PolicyRuleDialog(
        value: rule,
        targets: _targets,
        providers: (effective['rule-providers'] as Map? ?? {}).keys
            .map((key) => key.toString())
            .toList(),
        subRules: (effective['sub-rules'] as Map? ?? {}).keys
            .map((key) => key.toString())
            .toList(),
      ),
    );
    if (result == null || !mounted || result == rule) return;
    final rules = (effective['rules'] as List? ?? []).cast<String>();
    if (rules.contains(result)) {
      context.showNotifier(
        policyText(context, '规则已存在', 'This rule already exists'),
      );
      return;
    }
    setState(() => _draft = _draft.upsertRule(result, previousRule: rule));
  }

  Future<void> _delete(dynamic item) async {
    final section = _section;
    final name = item is Map ? item['name'].toString() : item.toString();
    final message = section == 'rule-providers'
        ? policyText(
            context,
            '删除规则集“$name”？引用它的规则也会删除，订阅更新后保持此改动。',
            'Delete rule provider "$name" and rules that reference it? This change is retained after updates.',
          )
        : section == 'proxy-providers'
        ? policyText(
            context,
            '删除策略提供者“$name”？将从策略组中移除对应引用，空组回退到 DIRECT。',
            'Delete proxy provider "$name"? Group references will be removed and empty groups will use DIRECT.',
          )
        : section == 'rules'
        ? policyText(
            context,
            '删除这条规则？订阅更新后也会保持删除。',
            'Delete this rule? It will stay deleted after subscription updates.',
          )
        : policyText(
            context,
            '删除“$name”？引用此名称的策略组和规则将改为 DIRECT，订阅更新后也会保持删除。',
            'Delete "$name"? References will use DIRECT. This deletion is retained after subscription updates.',
          );
    final result = await globalState.showMessage(
      title: appLocalizations.delete,
      message: TextSpan(text: message),
    );
    if (result != true || !mounted) return;
    setState(() {
      _draft = section == 'rules'
          ? _draft.removeRule(name)
          : _draft.removeNamed(section, name);
    });
  }

  Future<void> _reset() async {
    final result = await globalState.showMessage(
      title: appLocalizations.reset,
      message: TextSpan(
        text: policyText(
          context,
          '清除当前订阅的全部本地策略和规则改动，恢复订阅原始内容？点击保存后生效。',
          'Clear all local policy and rule changes for this subscription? Save to apply.',
        ),
      ),
    );
    if (result == true && mounted) {
      setState(() => _draft = const LocalConfigOverrides());
    }
  }

  void _moveRule(int index, int offset) {
    final rules = List<String>.from(_effective['rules'] as List? ?? []);
    final next = index + offset;
    if (next < 0 || next >= rules.length) return;
    final rule = rules.removeAt(index);
    rules.insert(next, rule);
    setState(() => _draft = _draft.setRuleOrder(rules));
  }

  Widget _entries() {
    final List<dynamic> entries = _section == 'rules'
        ? (_effective['rules'] as List? ?? [])
        : _named(_section);
    final visible = entries.asMap().entries.where((entry) {
      final value = entry.value;
      final text = value is Map
          ? '${value['name']} ${value['type']}'
          : value.toString();
      return text.toLowerCase().contains(_query.toLowerCase());
    }).toList();
    if (visible.isEmpty) {
      return Center(child: Text(appLocalizations.noData));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      itemCount: visible.length,
      itemBuilder: (context, index) {
        final entry = visible[index];
        final item = entry.value;
        final isRule = item is String;
        final title = isRule ? item : item['name'].toString();
        final subtitle = isRule
            ? null
            : _section == 'proxy-groups'
            ? '${item['type']} · ${(item['proxies'] as List? ?? []).join(' / ')}'
            : _section.endsWith('-providers')
            ? '${item['type']} · ${item['url'] ?? item['path'] ?? item['behavior'] ?? ''}'
            : '${item['type']} · ${item['server'] ?? ''}:${item['port'] ?? ''}';
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: CommonCard(
            child: Column(
              children: [
                ListTile(
                  title: Text(
                    title,
                    maxLines: isRule ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: subtitle == null
                      ? null
                      : Text(
                          subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                  leading: isRule
                      ? Text('${entry.key + 1}')
                      : Icon(
                          _section == 'proxy-groups'
                              ? Icons.account_tree_outlined
                              : Icons.dns_outlined,
                        ),
                  onTap: _busy
                      ? null
                      : () => isRule
                            ? _editRule(item)
                            : _editNamed(Map<String, dynamic>.from(item)),
                  trailing: PopupMenuButton<String>(
                    enabled: !_busy,
                    tooltip: appLocalizations.edit,
                    onSelected: (action) {
                      switch (action) {
                        case 'edit':
                          isRule
                              ? _editRule(item)
                              : _editNamed(Map<String, dynamic>.from(item));
                        case 'delete':
                          _delete(item);
                        case 'up':
                          _moveRule(entry.key, -1);
                        case 'down':
                          _moveRule(entry.key, 1);
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(appLocalizations.edit),
                      ),
                      if (isRule && entry.key > 0)
                        PopupMenuItem(
                          value: 'up',
                          child: Text(policyText(context, '上移', 'Move up')),
                        ),
                      if (isRule && entry.key + 1 < entries.length)
                        PopupMenuItem(
                          value: 'down',
                          child: Text(policyText(context, '下移', 'Move down')),
                        ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(appLocalizations.delete),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    if (profiles.isEmpty) {
      return Center(
        child: Text(
          policyText(
            context,
            '请先添加订阅或导入配置',
            'Add a subscription or import a profile first.',
          ),
        ),
      );
    }
    final profileExists = profiles.any((profile) => profile.id == _profileId);
    return CommonPopScope(
      onPop: _leave,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: DropdownButtonFormField<String>(
                key: ValueKey('$_profileId-$_profileSelectorRevision'),
                initialValue: profileExists ? _profileId : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: appLocalizations.profile,
                ),
                items: [
                  for (final profile in profiles)
                    DropdownMenuItem(
                      value: profile.id,
                      child: Text(
                        profile.label ?? profile.id,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy ? null : _selectProfile,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                policyText(
                  context,
                  '本地修改按订阅独立保存，拉取订阅后自动合并。规则从上往下匹配，新规则优先。',
                  'Local changes are saved per subscription and reapplied after updates. Rules match from top to bottom; new rules take priority.',
                ),
                style: context.textTheme.bodySmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      policyText(
                        context,
                        '本地改动：${_draft.changeCount}${_dirty ? ' · 未保存' : ''}',
                        '${_draft.changeCount} local changes${_dirty ? ' · Unsaved' : ''}',
                      ),
                      style: context.textTheme.bodySmall,
                    ),
                  ),
                  IconButton(
                    onPressed: _busy ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                    tooltip: policyText(
                      context,
                      '重新读取配置',
                      'Reload configuration',
                    ),
                  ),
                  IconButton(
                    onPressed: _busy || _draft.isEmpty ? null : _reset,
                    icon: const Icon(Icons.restore),
                    tooltip: appLocalizations.reset,
                  ),
                  FilledButton.icon(
                    onPressed: _busy || !_dirty || !profileExists
                        ? null
                        : _save,
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: Text(appLocalizations.save),
                  ),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentButtonGroup<int>(
                  expand: false,
                  options: [
                    SegmentOption(
                      value: 0,
                      label: policyText(context, '策略组', 'Groups'),
                    ),
                    SegmentOption(
                      value: 1,
                      label: policyText(context, '策略 / 节点', 'Proxies'),
                    ),
                    SegmentOption(
                      value: 2,
                      label: policyText(context, '规则', 'Rules'),
                    ),
                    SegmentOption(
                      value: 3,
                      label: policyText(context, '策略提供者', 'Proxy providers'),
                    ),
                    SegmentOption(
                      value: 4,
                      label: policyText(context, '规则集', 'Rule providers'),
                    ),
                  ],
                  selected: _tab,
                  onSelected: (value) => setState(() {
                    _tab = value;
                  }),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: appLocalizations.search,
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            Expanded(
              child: _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: _load,
                              child: Text(policyText(context, '重试', 'Retry')),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _base == null
                  ? const SizedBox()
                  : _entries(),
            ),
          ],
        ),
        floatingActionButton: _base == null || _busy || !profileExists
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _tab == 2 ? _editRule() : _editNamed(),
                icon: const Icon(Icons.add),
                label: Text(appLocalizations.add),
              ),
      ),
    );
  }
}
