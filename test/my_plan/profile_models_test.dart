import 'dart:convert';

import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MyPlanRoutingProfile & Rules validation and JSON serialization', () {
    test('round-trips full profile and rules via toJson / fromJson and export / import', () {
      final profile = MyPlanRoutingProfile(
        id: 'prof_1',
        slug: 'work-dev',
        name: '公司研发分流',
        schemaVersion: 1,
        isDefault: true,
        rules: const [
          MyPlanRoutingProfileRule(
            id: 'r1',
            type: 'DOMAIN-SUFFIX',
            value: 'openai.com',
            action: 'AI-OpenAI',
            enabled: true,
            comment: 'OpenAI 走专用组',
          ),
          MyPlanRoutingProfileRule(
            id: 'r2',
            type: 'IP-CIDR',
            value: '10.20.0.0/16',
            action: 'DIRECT',
          ),
          MyPlanRoutingProfileRule(
            id: 'r3',
            type: 'PROCESS-NAME',
            value: 'ssh',
            action: 'node:node_jp',
          ),
        ],
        portSettings: const MyPlanProfilePortSettings(
          globalEnabled: true,
          globalPort: 18891,
          ruleEnabled: true,
          rulePort: 18892,
          directEnabled: false,
          directPort: 18893,
        ),
        createdAt: DateTime.utc(2026, 11, 24, 10),
        updatedAt: DateTime.utc(2026, 11, 24, 12),
      );

      final jsonMap = profile.toJson();
      final restored = MyPlanRoutingProfile.fromJson(jsonMap);
      expect(restored, profile);
      expect(restored.hashCode, profile.hashCode);

      final exported = profile.toExportJsonString();
      final imported = MyPlanRoutingProfile.fromImportJsonString(exported);
      expect(imported, profile);

      // 兼容 camelCase 与 {"profile": {...}} 包裹导入
      final wrappedCamel = jsonEncode({
        'profile': {
          'id': 'prof_2',
          'slug': 'camel_case',
          'name': 'CamelCase',
          'schemaVersion': 1,
          'isDefault': false,
          'rules': const [
            {
              'id': 'rc1',
              'type': 'DOMAIN',
              'value': 'api.anthropic.com',
              'action': 'AI-Anthropic',
            },
          ],
          'portSettings': {
            'globalEnabled': true,
            'globalPort': 19891,
            'ruleEnabled': false,
            'rulePort': 19892,
            'directEnabled': false,
            'directPort': 19893,
          },
        },
      });
      final camelRestored = MyPlanRoutingProfile.fromImportJsonString(
        wrappedCamel,
      );
      expect(camelRestored.slug, 'camel_case');
      expect(camelRestored.portSettings.globalEnabled, isTrue);
      expect(camelRestored.portSettings.globalPort, 19891);
      expect(camelRestored.rules.single.type, 'DOMAIN');

      // 验证 DOMAIN-SUFFIX 去除前导点并小写、IP-CIDR 裸 IP 自动补 /32 兼容后端 netip.ParsePrefix
      final normalized = MyPlanRoutingProfile.fromJson({
        'id': 'prof_norm',
        'slug': 'norm-test',
        'name': '归一化测试',
        'schema_version': 1,
        'rules': [
          {
            'id': 'n1',
            'type': 'DOMAIN-SUFFIX',
            'value': '.OpenAI.COM',
            'action': 'PROXY',
          },
          {
            'id': 'n2',
            'type': 'IP-CIDR',
            'value': '198.51.100.20',
            'action': 'DIRECT',
          },
        ],
      });
      expect(normalized.rules[0].value, 'openai.com');
      expect(normalized.rules[1].value, '198.51.100.20/32');
    });

    test('rejects invalid JSON, schema_version, slug, rules, ports with friendly Chinese errors', () {
      expect(
        () => MyPlanRoutingProfile.fromImportJsonString('   '),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('导入内容为空'),
          ),
        ),
      );
      expect(
        () => MyPlanRoutingProfile.fromImportJsonString('{bad json'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('JSON 语法格式错误'),
          ),
        ),
      );
      expect(
        () => MyPlanRoutingProfile.fromImportJsonString('[]'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('顶层必须是 JSON 对象'),
          ),
        ),
      );
      expect(
        () => MyPlanRoutingProfile.fromJson({
          'id': 'p1',
          'slug': 'valid-slug',
          'name': 'Test',
          'schema_version': 99,
          'rules': const [],
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('不支持的 Profile 协议版本'),
          ),
        ),
      );
      expect(
        () => MyPlanRoutingProfile.fromJson({
          'id': 'p1',
          'slug': 'Invalid/Slug',
          'name': 'Test',
          'schema_version': 1,
          'rules': const [],
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Profile 标识'),
          ),
        ),
      );
      expect(
        () => MyPlanRoutingProfile.fromJson({
          'id': 'p1',
          'slug': 'work',
          'name': 'Test',
          'schema_version': 1,
          'rules': const [],
          'port_settings': {
            'global_port': 18000,
            'rule_port': 18000,
            'direct_port': 18002,
          },
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('不能重复'),
          ),
        ),
      );
    });

    test('validates rule values against commas, newlines, invalid CIDR, ports, domains and packages', () {
      expect(validateMyPlanProfileRuleValue('DOMAIN', 'a.com,b.com'), contains('逗号'));
      expect(validateMyPlanProfileRuleValue('DOMAIN', 'a.com\nb.com'), contains('换行'));
      expect(validateMyPlanProfileRuleValue('DOMAIN', '.example.com'), contains('精确域名'));
      expect(validateMyPlanProfileRuleValue('DOMAIN', 'example.com'), isNull);
      expect(validateMyPlanProfileRuleValue('DOMAIN-SUFFIX', '.Example.COM'), isNull);
      expect(validateMyPlanProfileRuleValue('DOMAIN-KEYWORD', 'openai'), isNull);
      expect(validateMyPlanProfileRuleValue('DOMAIN-KEYWORD', 'bad keyword'), contains('空格'));
      expect(validateMyPlanProfileRuleValue('IP-CIDR', '10.0.0.1/33'), contains('合法的 IPv4/IPv6'));
      expect(validateMyPlanProfileRuleValue('IP-CIDR', '2001:db8::/32'), isNull);
      expect(validateMyPlanProfileRuleValue('IP-CIDR', '192.168.1.1'), isNull);
      expect(validateMyPlanProfileRuleValue('DST-PORT', '0'), contains('1～65535'));
      expect(validateMyPlanProfileRuleValue('DST-PORT', '9000-8000'), contains('不能大于'));
      expect(validateMyPlanProfileRuleValue('DST-PORT', '443'), isNull);
      expect(validateMyPlanProfileRuleValue('DST-PORT', '8000-9000'), isNull);
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', '/usr/bin/ssh'), contains('路径分隔符'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', 'Google Chrome'), contains('空格'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', 'curl -v'), contains('空格'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', 'ssh\t'), contains('制表符'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', 'ssh,curl'), contains('逗号'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', 'ssh\x00'), contains('控制字符'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', 'chrome.exe'), isNull);
      expect(validateMyPlanProfileRuleValue('ANDROID-PACKAGE', 'invalid'), contains('包名'));
      expect(validateMyPlanProfileRuleValue('ANDROID-PACKAGE', 'com.termux'), isNull);
      expect(validateMyPlanProfileAction('node: '), contains('不支持'));
      expect(validateMyPlanProfileAction('node:bad id'), contains('不支持'));
      expect(validateMyPlanProfileAction('node:node_jp'), isNull);
    });

    test('auto-generates fallback profile/rule ids on import and enforces 64-rune name & 253-byte value boundaries', () {
      // 1) 缺失 profile.id 与 rule.id 时按后端契约兜底生成
      const missingIdsJson = '''
{
  "slug": "no-ids-profile",
  "name": "无ID导入测试",
  "schema_version": 1,
  "rules": [
    {
      "type": "DOMAIN",
      "value": "example.com",
      "action": "PROXY"
    },
    {
      "id": "   ",
      "type": "PROCESS-NAME",
      "value": "ssh",
      "action": "DIRECT"
    }
  ]
}
''';
      final imported = MyPlanRoutingProfile.fromImportJsonString(missingIdsJson);
      expect(imported.id, 'local-no-ids-profile');
      expect(imported.rules[0].id, 'rule-1');
      expect(imported.rules[1].id, 'rule-2');

      // 2) name 64 个 Unicode rune 边界（emoji 🚀 为 1 rune / 2 UTF-16 码元）
      final exact64EmojiName = List.filled(64, '🚀').join();
      final over64EmojiName = List.filled(65, '🚀').join();
      final exact64AsciiName = List.filled(64, 'a').join();
      final over64AsciiName = List.filled(65, 'a').join();

      final okEmojiProfile = MyPlanRoutingProfile.fromJson({
        'slug': 'emoji-ok',
        'name': exact64EmojiName,
        'rules': const [],
      });
      expect(okEmojiProfile.name, exact64EmojiName);
      expect(
        MyPlanRoutingProfile.fromJson({
          'slug': 'ascii-ok',
          'name': exact64AsciiName,
          'rules': const [],
        }).name,
        exact64AsciiName,
      );

      for (final badName in [over64EmojiName, over64AsciiName, 'bad\x00name']) {
        expect(
          () => MyPlanRoutingProfile.fromJson({
            'slug': 'bad-name',
            'name': badName,
            'rules': const [],
          }),
          throwsA(isA<FormatException>()),
        );
      }

      // 3) value 253 UTF-8 bytes 边界与 rule id 64 bytes/禁用字符边界
      final exact253Ascii = List.filled(253, 'a').join();
      final over253Ascii = List.filled(254, 'a').join();
      final exact252Cjk = List.filled(84, '中').join(); // 84 * 3 = 252 UTF-8 bytes
      final over253Cjk = List.filled(85, '中').join(); // 85 * 3 = 255 UTF-8 bytes

      expect(validateMyPlanProfileRuleValue('DOMAIN-KEYWORD', exact253Ascii), isNull);
      expect(validateMyPlanProfileRuleValue('DOMAIN-KEYWORD', over253Ascii), contains('253 字节'));
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', exact252Cjk), isNull);
      expect(validateMyPlanProfileRuleValue('PROCESS-NAME', over253Cjk), contains('253 字节'));

      expect(
        () => MyPlanRoutingProfileRule.fromJson({
          'id': 'bad id',
          'type': 'DOMAIN-KEYWORD',
          'value': 'openai',
          'action': 'PROXY',
        }, index: 0),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => MyPlanRoutingProfileRule.fromJson({
          'id': List.filled(65, 'r').join(),
          'type': 'DOMAIN-KEYWORD',
          'value': 'openai',
          'action': 'PROXY',
        }, index: 0),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('compileMyPlanProfileRule & node proxy name lookup', () {
    test('compiles all non-Android rule types and appends no-resolve for IPv4/IPv6 CIDR', () {
      final rawConfig = {
        'proxies': [
          {'id': 'node_jp', 'name': '🇯🇵 JP Edge'},
          {'name': 'US Direct \u00b7 直连模式'},
        ],
      };

      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '1',
            type: 'DOMAIN',
            value: 'Api.Example.Com',
            action: 'PROXY',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        'DOMAIN,api.example.com,ProxyGroup',
      );
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '2',
            type: 'DOMAIN-SUFFIX',
            value: '.anthropic.com',
            action: 'AI-Anthropic',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        'DOMAIN-SUFFIX,anthropic.com,AI-Anthropic',
      );
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '3',
            type: 'IP-CIDR',
            value: '198.51.100.20',
            action: 'DIRECT',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        'IP-CIDR,198.51.100.20/32,DIRECT,no-resolve',
      );
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '4',
            type: 'IP-CIDR',
            value: '2001:db8::/32',
            action: 'REJECT',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        'IP-CIDR6,2001:db8::/32,REJECT,no-resolve',
      );
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '5',
            type: 'PROCESS-NAME',
            value: 'curl',
            action: 'node:node_jp',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        'PROCESS-NAME,curl,🇯🇵 JP Edge',
      );
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '6',
            type: 'DOMAIN-KEYWORD',
            value: 'internal',
            action: 'node:node_us',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
          nodeDisplayNames: const {'node_us': 'US Direct'},
        ),
        'DOMAIN-KEYWORD,internal,US Direct \u00b7 直连模式',
      );
      // 找不到目标节点时安全回退到 globalTarget
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '7',
            type: 'DST-PORT',
            value: '8443',
            action: 'node:missing_node',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        'DST-PORT,8443,ProxyGroup',
      );
      // 禁用规则和 ANDROID-PACKAGE 跳过
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '8',
            type: 'DOMAIN',
            value: 'disabled.example.com',
            action: 'DIRECT',
            enabled: false,
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        isNull,
      );
      expect(
        compileMyPlanProfileRule(
          const MyPlanRoutingProfileRule(
            id: '9',
            type: 'ANDROID-PACKAGE',
            value: 'com.termux',
            action: 'DIRECT',
          ),
          globalTarget: 'ProxyGroup',
          rawConfig: rawConfig,
        ),
        isNull,
      );
    });
  });
}
