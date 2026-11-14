import 'dart:convert';

import 'package:bett_box/models/local_config.dart';
import 'package:bett_box/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> subscription({String server = 'old.example'}) => {
  'proxies': [
    {'name': 'Node A', 'type': 'ss', 'server': server, 'port': 443},
    {'name': 'Node B', 'type': 'ss', 'server': 'b.example', 'port': 443},
  ],
  'proxy-groups': [
    {
      'name': 'Main',
      'type': 'select',
      'proxies': ['Node A', 'Node B'],
    },
    {
      'name': 'Auto',
      'type': 'url-test',
      'use': ['Airport'],
      'url': 'https://example.com',
      'interval': 300,
    },
  ],
  'proxy-providers': {
    'Airport': {
      'type': 'http',
      'url': 'https://example.com/sub',
      'proxy': 'Main',
    },
  },
  'rule-providers': {
    'Sites': {
      'type': 'http',
      'behavior': 'domain',
      'url': 'https://example.com/rules',
      'proxy': 'Main',
    },
  },
  'rules': ['DOMAIN,one.example,Main', 'RULE-SET,Sites,Main', 'MATCH,Main'],
  'dns': {
    'nameserver': ['1.1.1.1'],
  },
};

void main() {
  test(
    'provider renames match full parenthesized names and preserve similar names',
    () {
      const edits = LocalConfigOverrides(
        ruleProviderRenames: {
          'Sites': 'Short',
          'Sites (work)': 'Work',
          'Work': 'Final work',
        },
      );
      final base = {
        'rules': [
          'RULE-SET,Sites (work),DIRECT',
          'AND,((RULE-SET,Sites (work)),(NETWORK,UDP)),DIRECT',
          'RULE-SET,Sites,DIRECT',
          'RULE-SET,Sites (work) extra,DIRECT',
          'RULE-SET,Sites (home),DIRECT',
          'RULE-SET,Other Sites (work),DIRECT',
        ],
      };
      expect(edits.apply(base)['rules'], [
        'RULE-SET,Final work,DIRECT',
        'AND,((RULE-SET,Final work),(NETWORK,UDP)),DIRECT',
        'RULE-SET,Short,DIRECT',
        'RULE-SET,Sites (work) extra,DIRECT',
        'RULE-SET,Sites (home),DIRECT',
        'RULE-SET,Other Sites (work),DIRECT',
      ]);
    },
  );

  test(
    'deleting a parenthesized provider removes only its complete references',
    () {
      final edits = const LocalConfigOverrides().removeNamed(
        'rule-providers',
        'Sites (work)',
      );
      final base = {
        'rules': [
          'RULE-SET,Sites (work),DIRECT',
          'AND,((RULE-SET,Sites (work)),(NETWORK,UDP)),DIRECT',
          'RULE-SET,Sites (work) extra,DIRECT',
          'RULE-SET,Sites (home),DIRECT',
          'MATCH,DIRECT',
        ],
      };
      expect(edits.apply(base)['rules'], [
        'RULE-SET,Sites (work) extra,DIRECT',
        'RULE-SET,Sites (home),DIRECT',
        'MATCH,DIRECT',
      ]);
    },
  );

  test(
    'raw core export rules survive adding a local rule without a script',
    () {
      // RawConfig has json:"rule" despite yaml:"rules". Its nil collections
      // also marshal as null; use the exported shape at the decoding boundary.
      const exported = '''{
      "mode":"rule",
      "rule":["DOMAIN,subscription.example,DIRECT","MATCH,REJECT"],
      "proxies":null,"proxy-groups":null,
      "proxy-providers":null,"rule-providers":null,
      "dns":{"nameserver":["1.1.1.1"]}
    }''';
      final baseline = decodeEditableProfileConfig(exported);
      expect(baseline.containsKey('rule'), isFalse);
      expect(baseline['rules'], [
        'DOMAIN,subscription.example,DIRECT',
        'MATCH,REJECT',
      ]);
      expect(baseline['proxy-providers'], isEmpty);
      final edits = const LocalConfigOverrides().upsertRule(
        'DOMAIN,local.example,DIRECT',
      );
      final applied = edits.apply(baseline);
      expect(applied['rules'], [
        'DOMAIN,local.example,DIRECT',
        'DOMAIN,subscription.example,DIRECT',
        'MATCH,REJECT',
      ]);
      expect(applied.containsKey('rule'), isFalse);
      expect(applied['dns'], {
        'nameserver': ['1.1.1.1'],
      });
      // Defensive normalization also protects direct merge callers.
      expect(edits.apply(jsonDecode(exported))['rules'], applied['rules']);
    },
  );

  test(
    'canonical script rules win over a stale raw alias, even when empty',
    () {
      final normalized = decodeEditableProfileConfig(
        '{"rule":["MATCH,REJECT"],"rules":[],"unknown":{"flag":true}}',
      );
      expect(normalized['rules'], isEmpty);
      expect(normalized.containsKey('rule'), isFalse);
      expect(normalized['unknown'], {'flag': true});
      expect(() => decodeEditableProfileConfig('[]'), throwsFormatException);
    },
  );

  test(
    'a queued refresh carrying an old snapshot cannot erase local policies',
    () {
      const old = Profile(id: 'queued', autoUpdateDuration: Duration(hours: 1));
      final current = old.copyWith(
        localConfig: const LocalConfigOverrides().upsertRule(
          'DOMAIN,local.example,DIRECT',
        ),
      );
      final downloaded = old.copyWith(lastUpdateDate: DateTime(2026, 11, 14));
      final merged = current.mergeSubscriptionUpdate(
        before: current,
        downloaded: downloaded,
      );
      expect(merged.localConfig, current.localConfig);
    },
  );

  test(
    'repeated local rule edits and removal follow renamed group targets',
    () {
      var edits = const LocalConfigOverrides()
          .upsertRule('DOMAIN,custom.example,Main')
          .upsertRule(
            'DOMAIN,edited.example,Main',
            previousRule: 'DOMAIN,one.example,Main',
          )
          .upsertNamed('proxy-groups', {
            'name': 'Renamed',
            'type': 'select',
            'proxies': ['Node A'],
          }, previousName: 'Main');
      edits = edits.upsertRule(
        'DOMAIN,custom.example,DIRECT',
        previousRule: 'DOMAIN,custom.example,Renamed',
      );
      edits = edits.upsertRule(
        'DOMAIN,changed.example,Renamed',
        previousRule: 'DOMAIN,edited.example,Renamed',
      );
      expect(edits.apply(subscription())['rules'], [
        'DOMAIN,custom.example,DIRECT',
        'DOMAIN,changed.example,Renamed',
        'RULE-SET,Sites,Renamed',
        'MATCH,Renamed',
      ]);
      edits = edits
          .removeRule('DOMAIN,changed.example,Renamed')
          .removeRule('DOMAIN,custom.example,DIRECT');
      expect(edits.apply(subscription())['rules'], [
        'RULE-SET,Sites,Renamed',
        'MATCH,Renamed',
      ]);
    },
  );

  test('a rule added after ordering still takes priority', () {
    final edits = const LocalConfigOverrides()
        .setRuleOrder([
          'DOMAIN,one.example,Main',
          'RULE-SET,Sites,Main',
          'MATCH,Main',
        ])
        .upsertRule('DOMAIN,new.example,DIRECT');
    expect(
      (edits.apply(subscription())['rules'] as List).first,
      'DOMAIN,new.example,DIRECT',
    );
  });

  test('multiple trailing rule flags keep target rewrites correct', () {
    final edits = const LocalConfigOverrides().upsertNamed('proxy-groups', {
      'name': 'Renamed',
      'type': 'select',
      'proxies': ['Node A'],
    }, previousName: 'Main');
    final base = subscription();
    base['rules'] = [
      'IP-CIDR,192.0.2.0/24,Main,no-resolve,src',
      'IP-CIDR6,2001:db8::/32,Main,src,no-resolve',
      'MATCH,Main',
    ];
    expect(edits.apply(base)['rules'], [
      'IP-CIDR,192.0.2.0/24,Renamed,no-resolve,src',
      'IP-CIDR6,2001:db8::/32,Renamed,src,no-resolve',
      'MATCH,Renamed',
    ]);
  });

  test(
    'a renamed group can be renamed back without retaining a redirect cycle',
    () {
      var edits = const LocalConfigOverrides().upsertNamed('proxy-groups', {
        'name': 'Renamed',
        'type': 'select',
        'proxies': ['Node A'],
      }, previousName: 'Main');
      edits = edits.upsertNamed('proxy-groups', {
        'name': 'Main',
        'type': 'select',
        'proxies': ['Node A'],
      }, previousName: 'Renamed');
      expect(
        (edits.apply(subscription())['proxy-groups'] as List)
            .where((group) => group['name'] == 'Main')
            .length,
        1,
      );
      expect((edits.apply(subscription())['rules'] as List).last, 'MATCH,Main');
    },
  );

  test(
    'download merge keeps concurrent local edits and explicitly edited URL',
    () {
      const before = Profile(
        id: 'refresh',
        url: 'https://old.example/sub',
        autoUpdateDuration: Duration(hours: 1),
      );
      final downloaded = before.copyWith(
        url: 'https://new.example/sub',
        lastUpdateDate: DateTime(2026, 11, 14),
        subscriptionInfo: const SubscriptionInfo(total: 1000),
      );
      final latest = before.copyWith(
        label: 'Edited during download',
        localConfig: const LocalConfigOverrides().upsertRule(
          'DOMAIN,local.example,DIRECT',
        ),
        providerSubscriptions: {'Airport': const SubscriptionInfo(total: 3000)},
      );
      final merged = latest.mergeSubscriptionUpdate(
        before: before,
        downloaded: downloaded,
      );
      expect(merged.url, 'https://new.example/sub');
      expect(merged.label, 'Edited during download');
      expect(merged.localConfig, latest.localConfig);
      expect(merged.providerSubscriptions, latest.providerSubscriptions);
      expect(merged.subscriptionInfo, downloaded.subscriptionInfo);
      expect(merged.lastUpdateDate, downloaded.lastUpdateDate);
      expect(merged.isUpdating, isFalse);
    },
  );

  test('an empty layer leaves every subscription field unchanged', () {
    final original = subscription();
    expect(const LocalConfigOverrides().apply(original), original);
  });

  test(
    'refresh preserves additions and deletions while untouched nodes update',
    () {
      final edits = const LocalConfigOverrides()
          .upsertNamed('proxy-groups', {
            'name': 'Local',
            'type': 'select',
            'proxies': ['Node A', 'DIRECT'],
          })
          .upsertNamed('proxies', {
            'name': 'Custom',
            'type': 'socks5',
            'server': '127.0.0.1',
            'port': 1080,
          })
          .removeNamed('proxies', 'Node B')
          .upsertRule('DOMAIN,local.example,Local');
      final saved = LocalConfigOverrides.fromJson(
        jsonDecode(jsonEncode(edits.toJson())),
      );
      final refreshed = subscription(server: 'new.example');
      (refreshed['proxies'] as List).add({
        'name': 'New upstream',
        'type': 'http',
        'server': 'new.example',
        'port': 80,
      });
      final applied = saved.apply(refreshed);
      final nodes = (applied['proxies'] as List).cast<Map>();
      expect(
        nodes.firstWhere((node) => node['name'] == 'Node A')['server'],
        'new.example',
      );
      expect(nodes.map((node) => node['name']), [
        'Node A',
        'New upstream',
        'Custom',
      ]);
      expect((applied['proxy-groups'] as List).first['proxies'], [
        'Node A',
        'DIRECT',
      ]);
      expect((applied['rules'] as List).first, 'DOMAIN,local.example,Local');
      expect(applied['dns'], refreshed['dns']);
      expect((refreshed['proxy-groups'] as List).first['proxies'], [
        'Node A',
        'Node B',
      ]);
      expect(saved, edits);
    },
  );

  test(
    'renaming a group rewrites rules, nested logical targets and provider routes',
    () {
      final original = subscription();
      (original['rules'] as List).insert(
        0,
        'AND,((NETWORK,UDP),(DST-PORT,443)),Main',
      );
      (original['rules'] as List).insert(
        1,
        'IP-CIDR,192.0.2.0/24,Main,no-resolve',
      );
      original['sub-rules'] = {
        'Child': ['DOMAIN,child.example,Main'],
      };
      final edits = const LocalConfigOverrides().upsertNamed('proxy-groups', {
        'name': 'Renamed',
        'type': 'select',
        'proxies': ['Node A'],
      }, previousName: 'Main');
      final applied = edits.apply(original);
      expect((applied['proxy-groups'] as List).map((group) => group['name']), [
        'Auto',
        'Renamed',
      ]);
      expect(applied['rules'], [
        'AND,((NETWORK,UDP),(DST-PORT,443)),Renamed',
        'IP-CIDR,192.0.2.0/24,Renamed,no-resolve',
        'DOMAIN,one.example,Renamed',
        'RULE-SET,Sites,Renamed',
        'MATCH,Renamed',
      ]);
      expect(applied['proxy-providers']['Airport']['proxy'], 'Renamed');
      expect(applied['sub-rules']['Child'], ['DOMAIN,child.example,Renamed']);
    },
  );

  test('edits and deletions match effective rules after a group rename', () {
    var edits = const LocalConfigOverrides().upsertNamed('proxy-groups', {
      'name': 'Renamed',
      'type': 'select',
      'proxies': ['Node A'],
    }, previousName: 'Main');
    edits = edits.upsertRule(
      'DOMAIN,one.example,DIRECT',
      previousRule: 'DOMAIN,one.example,Renamed',
    );
    edits = edits.removeRule('RULE-SET,Sites,Renamed');
    expect(edits.apply(subscription())['rules'], [
      'DOMAIN,one.example,DIRECT',
      'MATCH,Renamed',
    ]);
  });

  test(
    'modified rules survive upstream removal and remain in place when present',
    () {
      final edits = const LocalConfigOverrides().upsertRule(
        'DOMAIN,one.example,DIRECT',
        previousRule: 'DOMAIN,one.example,Main',
      );
      expect(edits.apply(subscription())['rules'], [
        'DOMAIN,one.example,DIRECT',
        'RULE-SET,Sites,Main',
        'MATCH,Main',
      ]);
      final refreshed = subscription();
      (refreshed['rules'] as List).removeAt(0);
      expect(edits.apply(refreshed)['rules'], [
        'DOMAIN,one.example,DIRECT',
        'RULE-SET,Sites,Main',
        'MATCH,Main',
      ]);
    },
  );

  test(
    'deleting providers removes dangling references and keeps groups usable',
    () {
      final edits = const LocalConfigOverrides()
          .removeNamed('proxy-providers', 'Airport')
          .removeNamed('rule-providers', 'Sites');
      final base = subscription();
      (base['rules'] as List).insert(
        0,
        'AND,((RULE-SET,Sites),(NETWORK,UDP)),Main',
      );
      final applied = edits.apply(base);
      expect(applied['proxy-providers'], isEmpty);
      expect(applied['rule-providers'], isEmpty);
      expect((applied['proxy-groups'] as List)[1]['proxies'], ['DIRECT']);
      expect(applied['rules'], ['DOMAIN,one.example,Main', 'MATCH,Main']);
    },
  );

  test(
    'rule priority survives refresh and new subscription rules precede MATCH',
    () {
      final edits = const LocalConfigOverrides()
          .upsertRule('DOMAIN,local.example,DIRECT')
          .setRuleOrder([
            'RULE-SET,Sites,Main',
            'DOMAIN,local.example,DIRECT',
            'DOMAIN,one.example,Main',
            'MATCH,Main',
          ]);
      final refreshed = subscription();
      (refreshed['rules'] as List).insert(0, 'DOMAIN,new.example,Main');
      expect(edits.apply(refreshed)['rules'], [
        'RULE-SET,Sites,Main',
        'DOMAIN,local.example,DIRECT',
        'DOMAIN,one.example,Main',
        'DOMAIN,new.example,Main',
        'MATCH,Main',
      ]);
      final finalEdit = edits.upsertRule('MATCH,DIRECT');
      expect(
        (finalEdit.apply(refreshed)['rules'] as List).last,
        'MATCH,DIRECT',
      );
      expect(
        finalEdit.apply(refreshed)['rules'],
        isNot(contains('MATCH,Main')),
      );
    },
  );

  test('unknown node fields survive visual modifications', () {
    final node = {
      'name': 'Advanced',
      'type': 'vless',
      'server': 'example.com',
      'reality-opts': {'public-key': 'key', 'short-id': '0011'},
      'ws-opts': {
        'headers': {'Host': 'example.com'},
      },
    };
    final edits = const LocalConfigOverrides().upsertNamed('proxies', node);
    final applied = edits.apply(subscription());
    expect((applied['proxies'] as List).last, node);
  });

  test(
    'Profile JSON roundtrip retains local edits and old profiles migrate empty',
    () {
      final profile = Profile(
        id: 'test',
        autoUpdateDuration: const Duration(hours: 1),
        localConfig: const LocalConfigOverrides().upsertRule(
          'DOMAIN,local.example,DIRECT',
        ),
      );
      final json = jsonDecode(jsonEncode(profile)) as Map<String, dynamic>;
      expect(Profile.fromJson(json).localConfig, profile.localConfig);
      json.remove('localConfig');
      expect(Profile.fromJson(json).localConfig.isEmpty, isTrue);
      expect(
        profile.copyWith(lastUpdateDate: DateTime(2026, 11, 14)).localConfig,
        profile.localConfig,
      );
    },
  );
}
