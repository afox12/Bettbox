import 'package:bett_box/common/common.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/config/policy_editor_dialogs.dart';
import 'package:bett_box/views/config/policy_editor_strings.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';

class PolicyProviderDialog extends StatefulWidget {
  final bool isRuleProvider;
  final Map<String, dynamic>? value;
  final Set<String> existingNames;
  final List<String> targets;
  const PolicyProviderDialog({
    super.key,
    required this.isRuleProvider,
    this.value,
    required this.existingNames,
    required this.targets,
  });
  @override
  State<PolicyProviderDialog> createState() => _PolicyProviderDialogState();
}

class _PolicyProviderDialogState extends State<PolicyProviderDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(
    text: widget.value?['name']?.toString(),
  );
  late final _url = TextEditingController(
    text: widget.value?['url']?.toString(),
  );
  late final _path = TextEditingController(
    text: widget.value?['path']?.toString(),
  );
  late final _interval = TextEditingController(
    text: widget.value?['interval']?.toString() ?? '86400',
  );
  late final _payload = TextEditingController(
    text: (widget.value?['payload'] as List? ?? []).join('\n'),
  );
  late final _healthUrl = TextEditingController(
    text:
        (widget.value?['health-check'] as Map?)?['url']?.toString() ??
        'https://www.gstatic.com/generate_204',
  );
  late String _type = widget.value?['type']?.toString() ?? 'http';
  late String _behavior = widget.value?['behavior']?.toString() ?? 'domain';
  late String _format = widget.value?['format']?.toString() ?? 'yaml';
  late String _proxy = widget.value?['proxy']?.toString() ?? 'DIRECT';
  late bool _healthCheck =
      (widget.value?['health-check'] as Map?)?['enable'] == true;
  late final _extra = Map<String, dynamic>.from(widget.value ?? {});
  static const _reserved = {
    'name',
    'type',
    'url',
    'path',
    'interval',
    'payload',
    'behavior',
    'format',
    'proxy',
    'health-check',
  };

  @override
  void dispose() {
    for (final controller in [
      _name,
      _url,
      _path,
      _interval,
      _payload,
      _healthUrl,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _required(String? value) => value?.trim().isNotEmpty == true
      ? null
      : policyText(context, '此项必填', 'This field is required');

  Widget _select(
    String label,
    String value,
    Iterable<String> options,
    ValueChanged<String> onChanged,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: {...options, value}
        .map(
          (option) => DropdownMenuItem(
            value: option,
            child: Text(option, overflow: TextOverflow.ellipsis),
          ),
        )
        .toList(),
    onChanged: (value) {
      if (value != null) setState(() => onChanged(value));
    },
  );

  Future<void> _editExtra() async {
    final result = await globalState.showCommonDialog<Map<String, dynamic>>(
      child: PolicyExtraFieldsDialog(
        value: {..._extra}..removeWhere((key, _) => _reserved.contains(key)),
        reserved: _reserved,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _extra.removeWhere((key, _) => !_reserved.contains(key));
      _extra.addAll(result);
    });
  }

  void _save() {
    if (_formKey.currentState?.validate() != true) return;
    final value = {..._extra, 'name': _name.text.trim(), 'type': _type};
    if (_type == 'http') {
      value['url'] = _url.text.trim();
      value['interval'] = int.parse(_interval.text.trim());
      value['proxy'] = _proxy;
    } else {
      value.remove('url');
      value.remove('interval');
      value.remove('proxy');
    }
    if (_type != 'inline' && _path.text.trim().isNotEmpty) {
      value['path'] = _path.text.trim();
    } else {
      value.remove('path');
    }
    if (_type == 'inline' && widget.isRuleProvider) {
      value['payload'] = _payload.text
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList();
    } else if (_type != 'inline') {
      value.remove('payload');
    }
    if (widget.isRuleProvider) {
      value['behavior'] = _behavior;
      value['format'] = _format;
    } else {
      final health = Map<String, dynamic>.from(
        value['health-check'] as Map? ?? {},
      );
      health['enable'] = _healthCheck;
      if (_healthCheck) {
        health['url'] = _healthUrl.text.trim();
        health.putIfAbsent('interval', () => 300);
      }
      value['health-check'] = health;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) => CommonDialog(
    title: widget.isRuleProvider
        ? policyText(context, '规则集', 'Rule provider')
        : policyText(context, '策略提供者', 'Proxy provider'),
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
          TextFormField(
            controller: _name,
            decoration: InputDecoration(labelText: appLocalizations.name),
            validator: (value) =>
                _required(value) ??
                (widget.existingNames.contains(value!.trim()) ||
                        value.contains(',')
                    ? policyText(
                        context,
                        '名称已存在或包含逗号',
                        'Name already exists or contains a comma',
                      )
                    : null),
          ),
          _select(policyText(context, '来源', 'Source'), _type, [
            'http',
            'file',
            if (widget.isRuleProvider) 'inline',
          ], (value) => _type = value),
          if (_type == 'http') ...[
            TextFormField(
              controller: _url,
              decoration: const InputDecoration(labelText: 'URL'),
              validator: (value) {
                final uri = Uri.tryParse(value?.trim() ?? '');
                return uri != null &&
                        ['http', 'https'].contains(uri.scheme) &&
                        uri.host.isNotEmpty
                    ? null
                    : policyText(
                        context,
                        '请输入 HTTP(S) 地址',
                        'Enter an HTTP(S) URL',
                      );
              },
            ),
            TextFormField(
              controller: _interval,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: policyText(
                  context,
                  '更新间隔（秒）',
                  'Update interval (seconds)',
                ),
              ),
              validator: (value) => (int.tryParse(value ?? '') ?? 0) > 0
                  ? null
                  : policyText(context, '请输入正整数', 'Enter a positive integer'),
            ),
            _select(
              policyText(context, '下载策略', 'Download proxy'),
              _proxy,
              widget.targets,
              (value) => _proxy = value,
            ),
          ],
          if (_type != 'inline')
            TextFormField(
              controller: _path,
              decoration: InputDecoration(
                labelText: policyText(context, '文件路径', 'File path'),
                hintText: widget.isRuleProvider
                    ? './rules/custom.yaml'
                    : './providers/custom.yaml',
              ),
              validator: _type == 'file' ? _required : null,
            ),
          if (widget.isRuleProvider) ...[
            _select('Behavior', _behavior, [
              'domain',
              'ipcidr',
              'classical',
            ], (value) => _behavior = value),
            if (_type != 'inline')
              _select('Format', _format, [
                'yaml',
                'text',
                'mrs',
              ], (value) => _format = value),
            if (_type == 'inline')
              TextFormField(
                controller: _payload,
                minLines: 3,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: policyText(
                    context,
                    '规则内容（每行一条）',
                    'Rules (one per line)',
                  ),
                ),
                validator: _required,
              ),
          ] else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(policyText(context, '节点健康检查', 'Proxy health check')),
              value: _healthCheck,
              onChanged: (value) => setState(() => _healthCheck = value),
            ),
            if (_healthCheck)
              TextFormField(
                controller: _healthUrl,
                decoration: InputDecoration(
                  labelText: policyText(context, '测速地址', 'Test URL'),
                ),
                validator: _required,
              ),
          ],
          TextButton.icon(
            onPressed: _editExtra,
            icon: const Icon(Icons.tune),
            label: Text(policyText(context, '高级字段', 'Additional fields')),
          ),
        ],
      ),
    ),
  );
}
