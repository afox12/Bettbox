import 'package:bett_box/common/common.dart';
import 'package:bett_box/l10n/l10n.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/config/policy_editor.dart';
import 'package:bett_box/views/config/policy_editor_dialogs.dart';
import 'package:bett_box/views/config/policy_provider_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Finder field(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextFormField));

Future<void> openDialog(
  WidgetTester tester,
  Widget dialog,
  ValueChanged<dynamic> onResult,
) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        navigatorKey: globalState.navigatorKey,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => onResult(
                await showDialog<dynamic>(
                  context: context,
                  builder: (_) => dialog,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String text) async {
  await tester.ensureVisible(field(label));
  await tester.enterText(field(label), text);
  await tester.pump();
}

Future<void> confirm(WidgetTester tester) async {
  await tester.tap(
    find.widgetWithText(FilledButton, AppLocalizations.current.confirm).last,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => AppLocalizations.load(const Locale('en')));
  setUp(() {
    globalState.isAndroidTV = false;
    globalState.appState = AppState(
      brightness: Brightness.light,
      version: 0,
      viewSize: const Size(800, 600),
      requests: FixedList(maxLength),
      logs: FixedList(maxLogLength),
      traffics: FixedList(30),
      totalTraffic: Traffic(),
      systemUiOverlayStyle: const SystemUiOverlayStyle(),
    );
  });

  testWidgets('group requires a unique name and at least one member', (
    tester,
  ) async {
    dynamic result;
    await openDialog(
      tester,
      const PolicyNamedDialog(
        isGroup: true,
        existingNames: {'Existing'},
        targets: ['DIRECT'],
        providers: [],
      ),
      (value) => result = value,
    );
    await enter(tester, 'Name', 'Existing');
    await confirm(tester);
    expect(
      find.text('Name already exists or contains a comma'),
      findsOneWidget,
    );
    expect(result, isNull);
    await enter(tester, 'Name', 'Work');
    await confirm(tester);
    expect(find.text('Choose at least one member or provider'), findsOneWidget);
    expect(result, isNull);
    final includeAll = find.widgetWithText(
      SwitchListTile,
      'Include all proxies and providers',
    );
    await tester.ensureVisible(includeAll);
    await tester.tap(includeAll);
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(result['name'], 'Work');
    expect(result['include-all'], isTrue);
  });

  testWidgets(
    'editing group can remove a member and preserves additional options',
    (tester) async {
      dynamic result;
      await openDialog(
        tester,
        const PolicyNamedDialog(
          isGroup: true,
          value: {
            'name': 'Work',
            'type': 'select',
            'proxies': ['Node A', 'DIRECT'],
            'hidden': true,
            'icon': 'custom-icon',
          },
          existingNames: {},
          targets: ['Node A', 'DIRECT'],
          providers: [],
        ),
        (value) => result = value,
      );
      await enter(tester, 'Name', 'Renamed');
      await tester.ensureVisible(find.byIcon(Icons.close).first);
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(result['name'], 'Renamed');
      expect(result['proxies'], ['DIRECT']);
      expect(result['hidden'], isTrue);
      expect(result['icon'], 'custom-icon');
    },
  );

  testWidgets(
    'proxy port validation blocks invalid values without losing imported options',
    (tester) async {
      dynamic result;
      await openDialog(
        tester,
        const PolicyNamedDialog(
          isGroup: false,
          value: {
            'name': 'Node',
            'type': 'ss',
            'server': 'example.com',
            'port': 443,
            'password': 'secret',
            'cipher': 'aes-128-gcm',
            'plugin': 'obfs',
            'plugin-opts': {'mode': 'tls', 'host': 'cdn.example.com'},
          },
          existingNames: {},
          targets: ['DIRECT'],
          providers: [],
        ),
        (value) => result = value,
      );
      await enter(tester, 'Port', '70000');
      await confirm(tester);
      expect(find.text('Enter a valid integer'), findsOneWidget);
      expect(result, isNull);
      await enter(tester, 'Port', '8443');
      await confirm(tester);
      expect(result['port'], 8443);
      expect(result['plugin-opts'], {'mode': 'tls', 'host': 'cdn.example.com'});
    },
  );

  testWidgets(
    'rule editor preserves nested logical expressions and changes their target',
    (tester) async {
      dynamic result;
      await openDialog(
        tester,
        const PolicyRuleDialog(
          value: 'AND,((DOMAIN,example.com),(NETWORK,TCP)),DIRECT',
          targets: ['DIRECT', 'Work'],
          providers: [],
          subRules: [],
        ),
        (value) => result = value,
      );
      final target = find.byWidgetPredicate(
        (widget) =>
            widget is DropdownButtonFormField<String> &&
            widget.decoration.labelText == AppLocalizations.current.ruleTarget,
      );
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work').last);
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(result, 'AND,((DOMAIN,example.com),(NETWORK,TCP)),Work');
    },
  );

  testWidgets('new rule cannot save an empty match value', (tester) async {
    dynamic result;
    await openDialog(
      tester,
      const PolicyRuleDialog(targets: ['DIRECT'], providers: [], subRules: []),
      (value) => result = value,
    );
    await confirm(tester);
    expect(result, isNull);
    await enter(tester, AppLocalizations.current.content, 'example.com');
    await confirm(tester);
    expect(result, 'DOMAIN-SUFFIX,example.com,DIRECT');
  });

  testWidgets('rule provider validates URL and preserves custom HTTP headers', (
    tester,
  ) async {
    dynamic result;
    await openDialog(
      tester,
      const PolicyProviderDialog(
        isRuleProvider: true,
        value: {
          'name': 'Domains',
          'type': 'http',
          'url': 'https://example.com/rules.yaml',
          'behavior': 'domain',
          'headers': {
            'X-Custom': ['value'],
          },
        },
        existingNames: {},
        targets: ['DIRECT'],
      ),
      (value) => result = value,
    );
    await enter(tester, 'URL', 'invalid');
    await confirm(tester);
    expect(find.text('Enter an HTTP(S) URL'), findsOneWidget);
    expect(result, isNull);
    await enter(tester, 'URL', 'https://example.com/new.yaml');
    await confirm(tester);
    expect(result['url'], 'https://example.com/new.yaml');
    expect(result['headers'], {
      'X-Custom': ['value'],
    });
  });

  Future<void> openEditor(
    WidgetTester tester,
    Future<void> Function(String, LocalConfigOverrides) save,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    globalState.appState = globalState.appState.copyWith(
      viewSize: const Size(390, 844),
    );
    globalState.config = const Config(
      themeProps: defaultThemeProps,
      currentProfileId: 'first',
      profiles: [
        Profile(
          id: 'first',
          label: 'First profile',
          autoUpdateDuration: Duration(hours: 12),
        ),
        Profile(
          id: 'second',
          label: 'Second profile',
          autoUpdateDuration: Duration(hours: 12),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: globalState.navigatorKey,
          home: PolicyEditorView(
            loadConfig: (_) async => {
              'proxy-groups': [
                {
                  'name': 'Base',
                  'type': 'select',
                  'proxies': ['DIRECT'],
                },
              ],
              'rules': ['MATCH,DIRECT'],
            },
            saveConfig: save,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> addGroup(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(FloatingActionButton, AppLocalizations.current.add),
    );
    await tester.pumpAndSettle();
    await enter(tester, 'Name', 'Local group');
    final includeAll = find.widgetWithText(
      SwitchListTile,
      'Include all proxies and providers',
    );
    await tester.ensureVisible(includeAll);
    await tester.tap(includeAll);
    await tester.pumpAndSettle();
    await confirm(tester);
  }

  testWidgets(
    'mobile editor adds and deletes policies through persistent draft saves',
    (tester) async {
      final saves = <LocalConfigOverrides>[];
      await openEditor(tester, (_, changes) async {
        saves.add(changes);
      });
      expect(tester.takeException(), isNull);
      await addGroup(tester);
      expect(find.text('Local group'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, AppLocalizations.current.save),
      );
      await tester.pumpAndSettle();
      expect(
        saves.single.apply({})['proxy-groups'],
        contains(containsPair('name', 'Local group')),
      );
      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppLocalizations.current.delete).last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.confirm).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Local group'), findsNothing);
      await tester.tap(
        find.widgetWithText(FilledButton, AppLocalizations.current.save),
      );
      await tester.pumpAndSettle();
      expect(saves.last.removed['proxy-groups'], contains('Local group'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'canceling profile switch preserves both selected profile and unsaved draft',
    (tester) async {
      await openEditor(tester, (_, _) async {});
      await addGroup(tester);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second profile').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(TextButton, AppLocalizations.current.cancel).last,
      );
      await tester.pumpAndSettle();
      expect(find.text('First profile'), findsOneWidget);
      expect(find.text('Local group'), findsOneWidget);
      expect(find.textContaining('Unsaved'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
