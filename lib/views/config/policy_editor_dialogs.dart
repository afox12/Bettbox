import 'dart:convert';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/config/policy_editor_strings.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';

const _groupTypes = ['select', 'url-test', 'fallback', 'load-balance'];
const _proxyTypes = [
  'ss',
  'vmess',
  'vless',
  'trojan',
  'socks5',
  'http',
  'hysteria2',
  'tuic',
  'anytls',
];

class PolicyNamedDialog extends StatefulWidget {
  final bool isGroup;
  final Map<String, dynamic>? value;
  final Set<String> existingNames;
  final List<String> targets;
  final List<String> providers;

  const PolicyNamedDialog({
    super.key,
    required this.isGroup,
    this.value,
    required this.existingNames,
    required this.targets,
    required this.providers,
  });

  @override
  State<PolicyNamedDialog> createState() => _PolicyNamedDialogState();
}

class _PolicyNamedDialogState extends State<PolicyNamedDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controllers = <String, TextEditingController>{};
  final _activeFields = <String>{};
  final _numberFields = <String>{};
  late String _type =
      widget.value?['type']?.toString() ?? (widget.isGroup ? 'select' : 'ss');
  late List<String> _members = List<String>.from(
    widget.value?['proxies'] as List? ?? [],
  );
  late List<String> _providers = List<String>.from(
    widget.value?['use'] as List? ?? [],
  );
  late bool _includeAll = widget.value?['include-all'] == true;
  late bool _tls = widget.value?['tls'] == true;
  late bool _udp = widget.value?['udp'] != false;
  late bool _skipVerify = widget.value?['skip-cert-verify'] == true;
  late String _network = widget.value?['network']?.toString() ?? 'tcp';
  String? _membersError;
  late final Map<String, dynamic> _extra = Map<String, dynamic>.from(
    widget.value ?? {},
  );

  TextEditingController _controller(String key, [String? fallback]) =>
      _controllers.putIfAbsent(
        key,
        () => TextEditingController(
          text: widget.value?[key]?.toString() ?? fallback ?? '',
        ),
      );

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _field(
    String key,
    String label, {
    bool required = false,
    bool number = false,
    bool secret = false,
    int? minimum,
    int? maximum,
    String? hint,
    String? fallback,
  }) {
    _activeFields.add(key);
    if (number) _numberFields.add(key);
    return TextFormField(
      controller: _controller(key, fallback),
      obscureText: secret,
      autocorrect: !secret,
      enableSuggestions: !secret,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label, hintText: hint),
      validator: (raw) {
        final value = raw?.trim() ?? '';
        if (required && value.isEmpty) return appLocalizations.emptyTip(label);
        if (key == 'name' &&
            (widget.existingNames.contains(value) || value.contains(','))) {
          return policyText(
            context,
            '名称已存在或包含逗号',
            'Name already exists or contains a comma',
          );
        }
        if (number && value.isNotEmpty) {
          final parsed = int.tryParse(value);
          if (parsed == null ||
              (minimum != null && parsed < minimum) ||
              (maximum != null && parsed > maximum)) {
            return policyText(context, '请输入有效整数', 'Enter a valid integer');
          }
        }
        return null;
      },
    );
  }

  Widget _switch(String label, bool value, ValueChanged<bool> change) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value,
        onChanged: change,
      );

  void _submit() {
    if (_formKey.currentState?.validate() != true) return;
    if (widget.isGroup &&
        _members.isEmpty &&
        _providers.isEmpty &&
        !_includeAll &&
        _extra['include-all-proxies'] != true &&
        _extra['include-all-providers'] != true) {
      setState(
        () => _membersError = policyText(
          context,
          '请至少选择一个成员或策略提供者',
          'Choose at least one member or provider',
        ),
      );
      return;
    }
    final result = Map<String, dynamic>.from(_extra);
    // Fields outside this form are deliberately kept, including nested transport
    // settings for imported protocols and future Mihomo options.
    if (widget.value != null && widget.value!['type'] != _type) {
      for (final key in [
        'uuid',
        'password',
        'username',
        'cipher',
        'alterId',
        'flow',
        'obfs',
        'obfs-password',
        'congestion-controller',
      ]) {
        result.remove(key);
      }
    }
    for (final key in _activeFields) {
      final raw = _controllers[key]!.text;
      final value = ['password', 'obfs-password'].contains(key)
          ? raw
          : raw.trim();
      if (value.isEmpty) {
        result.remove(key);
      } else {
        result[key] = _numberFields.contains(key) ? int.parse(value) : value;
      }
    }
    result['type'] = _type;
    if (widget.isGroup) {
      result['proxies'] = _members;
      if (_providers.isEmpty) {
        result.remove('use');
      } else {
        result['use'] = _providers;
      }
      if (_includeAll) {
        result['include-all'] = true;
      } else {
        result.remove('include-all');
      }
    } else {
      result['udp'] = _udp;
      if (['vmess', 'vless', 'http', 'socks5'].contains(_type)) {
        result['tls'] = _tls;
      }
      if (_tls || ['trojan', 'hysteria2', 'tuic', 'anytls'].contains(_type)) {
        result['skip-cert-verify'] = _skipVerify;
      }
      if (['vmess', 'vless', 'trojan'].contains(_type)) {
        result['network'] = _network;
        if (_network == 'ws') {
          final opts = Map<String, dynamic>.from(
            result['ws-opts'] as Map? ?? {},
          );
          opts['path'] = _controllers['ws-path']?.text.trim().isNotEmpty == true
              ? _controllers['ws-path']!.text.trim()
              : '/';
          final host = _controllers['ws-host']?.text.trim() ?? '';
          final headers = Map<String, dynamic>.from(
            opts['headers'] as Map? ?? {},
          );
          headers.remove('Host');
          if (host.isNotEmpty) headers['Host'] = host;
          if (headers.isEmpty) {
            opts.remove('headers');
          } else {
            opts['headers'] = headers;
          }
          result['ws-opts'] = opts;
        } else if (_network == 'grpc') {
          final opts = Map<String, dynamic>.from(
            result['grpc-opts'] as Map? ?? {},
          );
          opts['grpc-service-name'] =
              _controllers['grpc-service']?.text.trim() ?? '';
          result['grpc-opts'] = opts;
        }
      }
      result.remove('ws-path');
      result.remove('ws-host');
      result.remove('grpc-service');
    }
    Navigator.of(context).pop(result);
  }

  List<Widget> _groupFields() => [
    PolicyMembersField(
      label: policyText(context, '策略组成员（按顺序）', 'Group members (in order)'),
      values: _members,
      options: widget.targets,
      onChanged: (value) => setState(() {
        _members = value;
        _membersError = null;
      }),
    ),
    if (widget.providers.isNotEmpty || _providers.isNotEmpty)
      PolicyMembersField(
        label: policyText(context, '策略提供者', 'Proxy providers'),
        values: _providers,
        options: widget.providers,
        onChanged: (value) => setState(() {
          _providers = value;
          _membersError = null;
        }),
      ),
    _switch(
      policyText(context, '包含全部节点和提供者', 'Include all proxies and providers'),
      _includeAll,
      (value) => setState(() => _includeAll = value),
    ),
    if (_membersError != null)
      Text(_membersError!, style: TextStyle(color: context.colorScheme.error)),
    if (_type != 'select') ...[
      _field(
        'url',
        policyText(context, '测速地址', 'Test URL'),
        required: true,
        fallback: 'https://www.gstatic.com/generate_204',
      ),
      _field(
        'interval',
        policyText(context, '测速间隔（秒）', 'Test interval (seconds)'),
        number: true,
        required: true,
        minimum: 1,
        fallback: '300',
      ),
    ],
    _field(
      'filter',
      policyText(context, '节点筛选正则（可选）', 'Proxy filter regex (optional)'),
    ),
    _field(
      'exclude-filter',
      policyText(context, '排除正则（可选）', 'Exclude filter regex (optional)'),
    ),
  ];

  List<Widget> _proxyFields() {
    final needsServer = !['direct', 'reject', 'dns'].contains(_type);
    final credentials = [
      'ss',
      'trojan',
      'hysteria2',
      'tuic',
      'anytls',
    ].contains(_type);
    final usesUuid = ['vmess', 'vless', 'tuic'].contains(_type);
    final usesTransport = ['vmess', 'vless', 'trojan'].contains(_type);
    final hasOptionalTls = ['vmess', 'vless', 'http', 'socks5'].contains(_type);
    if (_network == 'ws') {
      final opts = widget.value?['ws-opts'] as Map? ?? {};
      _controllers.putIfAbsent(
        'ws-path',
        () => TextEditingController(text: opts['path']?.toString() ?? '/'),
      );
      _controllers.putIfAbsent(
        'ws-host',
        () => TextEditingController(
          text: (opts['headers'] as Map?)?['Host']?.toString() ?? '',
        ),
      );
    }
    if (_network == 'grpc') {
      _controllers.putIfAbsent(
        'grpc-service',
        () => TextEditingController(
          text:
              (widget.value?['grpc-opts'] as Map?)?['grpc-service-name']
                  ?.toString() ??
              '',
        ),
      );
    }
    return [
      _field(
        'server',
        policyText(context, '服务器', 'Server'),
        required: needsServer,
      ),
      _field(
        'port',
        appLocalizations.port,
        required: needsServer,
        number: true,
        minimum: 1,
        maximum: 65535,
      ),
      if (usesUuid) _field('uuid', 'UUID', required: true),
      if (['socks5', 'http'].contains(_type))
        _field(
          'username',
          policyText(context, '用户名（可选）', 'Username (optional)'),
        ),
      if (credentials || ['socks5', 'http'].contains(_type))
        _field(
          'password',
          appLocalizations.password,
          required: credentials,
          secret: true,
        ),
      if (['ss', 'vmess'].contains(_type))
        _field(
          'cipher',
          policyText(context, '加密方式', 'Cipher'),
          required: true,
          fallback: _type == 'ss' ? 'aes-128-gcm' : 'auto',
        ),
      if (_type == 'vmess')
        _field('alterId', 'Alter ID', number: true, minimum: 0, fallback: '0'),
      if (_type == 'vless') _field('flow', 'Flow', hint: 'xtls-rprx-vision'),
      if (_type == 'hysteria2') ...[
        _field(
          'obfs',
          policyText(context, '混淆方式（可选）', 'Obfuscation (optional)'),
          hint: 'salamander',
        ),
        _field(
          'obfs-password',
          policyText(context, '混淆密码（可选）', 'Obfuscation password (optional)'),
          secret: true,
        ),
      ],
      if (hasOptionalTls)
        _switch('TLS', _tls, (value) => setState(() => _tls = value)),
      if (_tls ||
          ['trojan', 'hysteria2', 'tuic', 'anytls'].contains(_type)) ...[
        _field(_type == 'vmess' ? 'servername' : 'sni', 'SNI'),
        _switch(
          policyText(context, '跳过证书验证', 'Skip certificate verification'),
          _skipVerify,
          (value) => setState(() => _skipVerify = value),
        ),
      ],
      _switch('UDP', _udp, (value) => setState(() => _udp = value)),
      if (usesTransport) ...[
        DropdownButtonFormField<String>(
          initialValue: _network,
          decoration: InputDecoration(
            labelText: policyText(context, '传输方式', 'Transport'),
          ),
          items: {'tcp', 'ws', 'grpc', _network}
              .map(
                (value) => DropdownMenuItem(value: value, child: Text(value)),
              )
              .toList(),
          onChanged: (value) {
            if (value != null) setState(() => _network = value);
          },
        ),
        if (_network == 'ws') ...[
          _field('ws-path', 'WebSocket Path', fallback: '/'),
          _field('ws-host', 'WebSocket Host'),
        ],
        if (_network == 'grpc') _field('grpc-service', 'gRPC Service Name'),
      ],
    ];
  }

  Future<void> _editExtra() async {
    final hiddenKeys = {
      ..._activeFields,
      'type',
      if (widget.isGroup) ...[
        'proxies',
        'use',
        'include-all',
      ] else ...[
        'tls',
        'udp',
        'skip-cert-verify',
        if (['vmess', 'vless', 'trojan'].contains(_type)) 'network',
        if (_network == 'ws') 'ws-opts',
        if (_network == 'grpc') 'grpc-opts',
      ],
    };
    final extra = Map<String, dynamic>.from(_extra)
      ..removeWhere((key, _) => hiddenKeys.contains(key));
    final result = await globalState.showCommonDialog<Map<String, dynamic>>(
      child: PolicyExtraFieldsDialog(value: extra, reserved: hiddenKeys),
    );
    if (result == null || !mounted) return;
    setState(() {
      _extra.removeWhere((key, _) => !hiddenKeys.contains(key));
      _extra.addAll(result);
    });
  }

  @override
  Widget build(BuildContext context) {
    _activeFields.clear();
    final fields = [
      _field('name', appLocalizations.name, required: true),
      DropdownButtonFormField<String>(
        initialValue: _type,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: policyText(context, '类型', 'Type'),
        ),
        items: {...(widget.isGroup ? _groupTypes : _proxyTypes), _type}
            .map((value) => DropdownMenuItem(value: value, child: Text(value)))
            .toList(),
        onChanged: (value) {
          if (value != null) setState(() => _type = value);
        },
      ),
      ...(widget.isGroup ? _groupFields() : _proxyFields()),
      TextButton.icon(
        onPressed: _editExtra,
        icon: const Icon(Icons.tune),
        label: Text(policyText(context, '高级字段', 'Additional fields')),
      ),
      Text(
        policyText(
          context,
          '未修改的已有字段会保留。保存时会检查完整配置。',
          'Existing unedited fields are preserved. The full configuration is checked when saved.',
        ),
        style: context.textTheme.bodySmall,
      ),
    ];
    return CommonDialog(
      title:
          '${widget.value == null ? appLocalizations.add : appLocalizations.edit} '
          '${widget.isGroup ? policyText(context, '策略组', 'group') : policyText(context, '策略 / 节点', 'proxy')}',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(appLocalizations.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(appLocalizations.confirm)),
      ],
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: fields,
        ),
      ),
    );
  }
}

class PolicyMembersField extends StatelessWidget {
  final String label;
  final List<String> values;
  final List<String> options;
  final ValueChanged<List<String>> onChanged;

  const PolicyMembersField({
    super.key,
    required this.label,
    required this.values,
    required this.options,
    required this.onChanged,
  });

  Future<void> _pick() async {
    final result = await globalState.showCommonDialog<List<String>>(
      child: _MembersPicker(label: label, values: values, options: options),
    );
    if (result != null) onChanged(result);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(label, style: context.textTheme.titleSmall)),
          IconButton(
            onPressed: _pick,
            tooltip: appLocalizations.add,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      for (var index = 0; index < values.length; index++)
        Row(
          children: [
            Expanded(
              child: Text(
                values[index],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              iconSize: 18,
              tooltip: policyText(context, '上移', 'Move up'),
              onPressed: index == 0
                  ? null
                  : () {
                      final updated = [...values];
                      final value = updated.removeAt(index);
                      updated.insert(index - 1, value);
                      onChanged(updated);
                    },
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              iconSize: 18,
              tooltip: appLocalizations.delete,
              onPressed: () => onChanged([...values]..removeAt(index)),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      if (values.isEmpty)
        TextButton(
          onPressed: _pick,
          child: Text(policyText(context, '选择成员', 'Select members')),
        ),
    ],
  );
}

class _MembersPicker extends StatefulWidget {
  final String label;
  final List<String> values;
  final List<String> options;
  const _MembersPicker({
    required this.label,
    required this.values,
    required this.options,
  });
  @override
  State<_MembersPicker> createState() => _MembersPickerState();
}

class _MembersPickerState extends State<_MembersPicker> {
  late final _selected = [...widget.values];
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final options = {...widget.options, ...widget.values}
        .where((name) => name.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return CommonDialog(
      title: widget.label,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(appLocalizations.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected),
          child: Text(appLocalizations.confirm),
        ),
      ],
      overrideScroll: true,
      child: SizedBox(
        height: 360,
        child: Column(
          children: [
            TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: appLocalizations.search,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final name = options[index];
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(name),
                    value: _selected.contains(name),
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        _selected.add(name);
                      } else {
                        _selected.remove(name);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PolicyRuleDialog extends StatefulWidget {
  final String? value;
  final List<String> targets;
  final List<String> providers;
  final List<String> subRules;
  const PolicyRuleDialog({
    super.key,
    this.value,
    required this.targets,
    required this.providers,
    required this.subRules,
  });
  @override
  State<PolicyRuleDialog> createState() => _PolicyRuleDialogState();
}

class _PolicyRuleDialogState extends State<PolicyRuleDialog> {
  final _formKey = GlobalKey<FormState>();
  final _content = TextEditingController();
  String _type = 'DOMAIN-SUFFIX';
  String _target = 'DIRECT';
  bool _noResolve = false;
  bool _src = false;

  @override
  void initState() {
    super.initState();
    var value = widget.value;
    if (value == null) return;
    while (value!.endsWith(',no-resolve') || value.endsWith(',src')) {
      final end = value.lastIndexOf(',');
      if (value.substring(end + 1) == 'no-resolve') _noResolve = true;
      if (value.substring(end + 1) == 'src') _src = true;
      value = value.substring(0, end);
    }
    final first = value.indexOf(',');
    final last = value.lastIndexOf(',');
    if (first < 0) {
      _type = value;
      return;
    }
    _type = value.substring(0, first);
    _target = value.substring(last + 1);
    if (first != last) _content.text = value.substring(first + 1, last);
  }

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  void _save() {
    if (_formKey.currentState?.validate() != true) return;
    Navigator.of(context).pop(
      [
        _type,
        if (!['MATCH', 'FINAL'].contains(_type)) _content.text.trim(),
        _target,
        if (_noResolve) 'no-resolve',
        if (_src) 'src',
      ].join(','),
    );
  }

  @override
  Widget build(BuildContext context) {
    final targets = _type == 'SUB-RULE' ? widget.subRules : widget.targets;
    final canUseFlags = RuleAction.values.any(
      (action) => action.value == _type && action.hasParams,
    );
    return CommonDialog(
      title: widget.value == null
          ? appLocalizations.addRule
          : appLocalizations.edit,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(appLocalizations.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(appLocalizations.confirm)),
      ],
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _type,
              isExpanded: true,
              decoration: InputDecoration(labelText: appLocalizations.ruleName),
              items: {...RuleAction.values.map((action) => action.value), _type}
                  .map(
                    (type) => DropdownMenuItem(value: type, child: Text(type)),
                  )
                  .toList(),
              onChanged: (type) {
                if (type == null) return;
                setState(() {
                  _type = type;
                  _noResolve = false;
                  _src = false;
                  if (type == 'SUB-RULE') {
                    _target = widget.subRules.firstOrNull ?? '';
                  } else if (!widget.targets.contains(_target)) {
                    _target = 'DIRECT';
                  }
                  if (type == 'RULE-SET') {
                    _content.text = widget.providers.firstOrNull ?? '';
                  }
                });
              },
            ),
            if (_type == 'RULE-SET')
              DropdownButtonFormField<String>(
                key: ValueKey('provider-${_content.text}'),
                initialValue: _content.text.isEmpty ? null : _content.text,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: appLocalizations.ruleProviders,
                ),
                items:
                    {
                          ...widget.providers,
                          if (_content.text.isNotEmpty) _content.text,
                        }
                        .map(
                          (name) =>
                              DropdownMenuItem(value: name, child: Text(name)),
                        )
                        .toList(),
                onChanged: (value) => _content.text = value ?? '',
                validator: (value) => value?.isNotEmpty == true
                    ? null
                    : appLocalizations.emptyTip(appLocalizations.ruleProviders),
              )
            else if (!['MATCH', 'FINAL'].contains(_type))
              TextFormField(
                controller: _content,
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(
                  labelText: appLocalizations.content,
                  hintText: _type == 'DOMAIN-SUFFIX' ? 'example.com' : null,
                ),
                validator: (value) => value?.trim().isNotEmpty == true
                    ? null
                    : appLocalizations.emptyTip(appLocalizations.content),
              ),
            DropdownButtonFormField<String>(
              key: ValueKey('$_type-$_target'),
              initialValue: _target.isEmpty ? null : _target,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: _type == 'SUB-RULE'
                    ? appLocalizations.subRule
                    : appLocalizations.ruleTarget,
              ),
              items: {...targets, if (_target.isNotEmpty) _target}
                  .map(
                    (name) => DropdownMenuItem(
                      value: name,
                      child: Text(name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _target = value);
              },
              validator: (value) => value?.isNotEmpty == true
                  ? null
                  : appLocalizations.emptyTip(appLocalizations.ruleTarget),
            ),
            if (canUseFlags || _noResolve || _src) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(appLocalizations.noResolve),
                value: _noResolve,
                onChanged: (value) => setState(() => _noResolve = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(appLocalizations.sourceIp),
                value: _src,
                onChanged: (value) => setState(() => _src = value),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class PolicyExtraFieldsDialog extends StatefulWidget {
  final Map<String, dynamic> value;
  final Set<String> reserved;
  const PolicyExtraFieldsDialog({
    super.key,
    required this.value,
    required this.reserved,
  });
  @override
  State<PolicyExtraFieldsDialog> createState() =>
      _PolicyExtraFieldsDialogState();
}

class _PolicyExtraFieldsDialogState extends State<PolicyExtraFieldsDialog> {
  late final _fields = Map<String, dynamic>.from(widget.value);

  Future<void> _edit([String? key]) async {
    final result = await globalState
        .showCommonDialog<MapEntry<String, dynamic>>(
          child: _ExtraFieldDialog(
            name: key,
            value: key == null ? null : _fields[key],
            existing: {...widget.reserved, ..._fields.keys}..remove(key),
          ),
        );
    if (result == null || !mounted) return;
    setState(() {
      _fields.remove(key);
      _fields[result.key] = result.value;
    });
  }

  @override
  Widget build(BuildContext context) => CommonDialog(
    title: policyText(context, '高级字段', 'Additional fields'),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(appLocalizations.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_fields),
        child: Text(appLocalizations.confirm),
      ),
    ],
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final entry in _fields.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(entry.key),
            subtitle: Text(
              entry.value is String ? entry.value : jsonEncode(entry.value),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => _edit(entry.key),
            trailing: IconButton(
              icon: const Icon(Icons.close),
              tooltip: appLocalizations.delete,
              onPressed: () => setState(() => _fields.remove(entry.key)),
            ),
          ),
        TextButton.icon(
          onPressed: () => _edit(),
          icon: const Icon(Icons.add),
          label: Text(appLocalizations.add),
        ),
      ],
    ),
  );
}

class _ExtraFieldDialog extends StatefulWidget {
  final String? name;
  final dynamic value;
  final Set<String> existing;
  const _ExtraFieldDialog({this.name, this.value, required this.existing});
  @override
  State<_ExtraFieldDialog> createState() => _ExtraFieldDialogState();
}

class _ExtraFieldDialogState extends State<_ExtraFieldDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.name);
  late final _value = TextEditingController(
    text: widget.value == null
        ? ''
        : widget.value is String
        ? widget.value
        : jsonEncode(widget.value),
  );
  late String _type = widget.value == null || widget.value is String
      ? 'String'
      : 'JSON';

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CommonDialog(
    title: appLocalizations.edit,
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(appLocalizations.cancel),
      ),
      FilledButton(
        onPressed: () {
          if (_formKey.currentState?.validate() != true) return;
          Navigator.of(context).pop(
            MapEntry<String, dynamic>(
              _name.text.trim(),
              _type == 'String' ? _value.text : jsonDecode(_value.text),
            ),
          );
        },
        child: Text(appLocalizations.confirm),
      ),
    ],
    child: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          TextFormField(
            controller: _name,
            decoration: InputDecoration(labelText: appLocalizations.name),
            validator: (value) => value?.trim().isNotEmpty != true
                ? appLocalizations.emptyTip(appLocalizations.name)
                : widget.existing.contains(value!.trim())
                ? policyText(context, '字段已存在', 'Field already exists')
                : null,
          ),
          DropdownButtonFormField<String>(
            initialValue: _type,
            items: ['String', 'JSON']
                .map((type) => DropdownMenuItem(value: type, child: Text(type)))
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => _type = value);
            },
          ),
          TextFormField(
            controller: _value,
            minLines: 2,
            maxLines: 8,
            decoration: InputDecoration(
              labelText: appLocalizations.content,
              helperText: _type == 'JSON'
                  ? policyText(
                      context,
                      '数字、布尔值、数组或对象，例如 true 或 ["h2"]',
                      'Number, boolean, list or object; e.g. true or ["h2"]',
                    )
                  : null,
            ),
            validator: (value) {
              if (_type == 'JSON') {
                try {
                  jsonDecode(value ?? '');
                } catch (_) {
                  return policyText(
                    context,
                    '请输入有效 JSON 值',
                    'Enter a valid JSON value',
                  );
                }
              }
              return null;
            },
          ),
        ],
      ),
    ),
  );
}
