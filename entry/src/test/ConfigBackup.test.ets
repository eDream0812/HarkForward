import { describe, expect, it } from '@ohos/hypium';
import { AppConfig } from '../main/ets/models/AppConfig';
import { CallEventType, ForwardRule, RuleCondition, RuleField, RuleMatchMode, RuleType } from '../main/ets/models/ForwardRule';
import { PushServer } from '../main/ets/models/PushServer';
import { ConfigBackup, ConfigBackupData } from '../main/ets/utils/ConfigBackup';
import { ThemeMode } from '../main/ets/utils/Constants';
import { ServerType } from '../main/ets/utils/ServerTypes';

function barkServer(id: string, name: string): PushServer {
  const server = new PushServer();
  server.id = id;
  server.name = name;
  server.serverUrl = 'https://example.invalid';
  server.deviceKey = 'test-device-key';
  server.encryptionKey = '0123456789abcdef';
  server.enableEncryption = true;
  server.barkSubtitle = '[app] · [time]';
  server.barkImage = 'https://example.invalid/[bundle].png';
  server.barkBadge = '1';
  server.barkVolume = '5';
  server.barkCall = true;
  server.barkCopy = '[verification_code]';
  server.barkAutoCopy = true;
  server.barkUrl = 'https://example.invalid/[bundle]';
  server.barkAction = 'alert';
  server.barkArchive = '0';
  server.barkSoundDuration = '10';
  server.barkForegroundShow = '0';
  server.barkMarkdown = true;
  server.barkInbox = true;
  server.barkData = '{"source":"[app]"}';
  return server;
}

function targetRule(id: string, serverId: string): ForwardRule {
  const rule = new ForwardRule();
  rule.id = id;
  rule.name = '备份规则';
  rule.targetServerIds = [serverId];
  const condition = new RuleCondition();
  condition.field = RuleField.TITLE;
  condition.mode = RuleMatchMode.STARTS_WITH;
  condition.value = '测试';
  rule.conditions = [condition];
  return rule;
}

function backup(servers: PushServer[], rules: ForwardRule[]): ConfigBackupData {
  return { servers: servers, rules: rules, settings: ConfigBackup.settingsFrom(new AppConfig()) };
}

function parseError(content: string): string {
  try {
    ConfigBackup.parse(content);
    return '';
  } catch (e) {
    return (e as Error).message;
  }
}

export default function configBackupTest(): void {
  describe('configBackup', () => {
    it('roundTripsServersRulesAndPortableSettings', 0, () => {
      const bark = barkServer('bark-source', '带加密的 Bark');
      bark.enabled = false;
      bark.titleTemplate = '[app_name]';
      const webhook = new PushServer();
      webhook.id = 'webhook-source';
      webhook.type = ServerType.WEBHOOK;
      webhook.webhookHeaders = '{"Authorization":"test-token"}';
      const rule = targetRule('rule-source', bark.id);
      rule.bodyTemplate = '[body]';
      const callRule = new ForwardRule();
      callRule.ruleType = RuleType.CALL;
      callRule.targetAllServers = true;
      callRule.callTypes = [CallEventType.MISSED];
      const data = backup([bark, webhook], [rule, callRule]);
      data.settings.themeMode = ThemeMode.DARK;
      data.settings.titleTemplate = '全局标题';
      data.settings.bodyTemplate = '全局正文';
      data.settings.immersiveMaterial = false;
      data.settings.saveHistory = false;
      data.settings.maxHistoryCount = 123;
      data.settings.logEnabled = true;

      const restored = ConfigBackup.parse(ConfigBackup.stringify(data));
      expect(restored.servers[0].toJson()).assertEqual(bark.toJson());
      expect(restored.servers[0].encryptionKey).assertEqual(bark.encryptionKey);
      expect(restored.servers[1].toJson()).assertEqual(webhook.toJson());
      expect(restored.rules[0].toJson()).assertEqual(rule.toJson());
      expect(restored.rules[1].toJson()).assertEqual(callRule.toJson());
      expect(JSON.stringify(restored.settings)).assertEqual(JSON.stringify(data.settings));
      expect(bark.toJson().includes('encryptionKey')).assertFalse();
    });

    it('rejectsLegacyUnsupportedAndMalformedBackups', 0, () => {
      const content = ConfigBackup.stringify(backup([barkServer('s1', 'Bark')], [targetRule('r1', 's1')]));
      expect(parseError('{"app":"harmonysend-server-config","version":1,"servers":[]}'))
        .assertContain('旧版服务器配置');
      expect(parseError(content.replace('"version": 1', '"version": 2'))).assertContain('不支持');
      expect(parseError('null')).assertContain('格式无效');
      expect(parseError('{')).assertContain('格式无效');
      expect(parseError(content.replace('"serverUrl": "https://example.invalid"', '"serverUrl": 7')))
        .assertContain('格式无效');
      expect(parseError(content.replace('"maxHistoryCount": 500', '"maxHistoryCount": 0'))).assertContain('格式无效');
      expect(parseError(content.replace('"mode": "startsWith"', '"mode": "unknown"'))).assertContain('格式无效');
      const duplicated = ConfigBackup.stringify(backup([barkServer('s1', 'A'), barkServer('s1', 'B')], []));
      expect(parseError(duplicated)).assertContain('格式无效');
    });

    it('mergesConflictsWithoutRetargetingLocalRules', 0, () => {
      const localServer = barkServer('s1', '本机服务器');
      const localRule = targetRule('r1', localServer.id);
      const sourceServer = localServer.clone();
      sourceServer.encryptionKey = 'fedcba9876543210';
      const sourceRule = localRule.clone();
      sourceRule.targetServerIds = [sourceServer.id, 'missing-server'];
      const allServers = new ForwardRule();
      allServers.targetAllServers = true;
      const data = backup([sourceServer], [sourceRule, allServers]);

      const merged = ConfigBackup.merge(data, [localServer], [localRule]);
      expect(merged.addedServers.length).assertEqual(1);
      expect(merged.addedRules.length).assertEqual(2);
      expect(merged.addedServers[0].id === localServer.id).assertFalse();
      expect(merged.addedRules[0].id === localRule.id).assertFalse();
      expect(merged.addedServers[0].encryptionKey).assertEqual(sourceServer.encryptionKey);
      expect(merged.addedRules[0].targetServerIds.join(',')).assertEqual(merged.addedServers[0].id);
      expect(merged.addedRules[1].targetAllServers).assertTrue();
      expect(merged.missingTargets).assertEqual(1);
      expect(localServer.encryptionKey).assertEqual('0123456789abcdef');
      expect(localRule.targetServerIds.join(',')).assertEqual(localServer.id);
      expect(sourceRule.targetServerIds.length).assertEqual(2);

      const repeated = ConfigBackup.merge(data, [localServer, ...merged.addedServers], [localRule, ...merged.addedRules]);
      expect(repeated.addedServers.length).assertEqual(0);
      expect(repeated.addedRules.length).assertEqual(0);
      expect(repeated.skippedServers).assertEqual(1);
      expect(repeated.skippedRules).assertEqual(2);
    });

    it('reusesEquivalentLocalServersAndRulesWithDifferentIds', 0, () => {
      const sourceServer = barkServer('source-id', 'Bark');
      const localServer = sourceServer.clone();
      localServer.id = 'local-id';
      const sourceRule = targetRule('source-rule', sourceServer.id);
      const localRule = targetRule('local-rule', localServer.id);

      const merged = ConfigBackup.merge(backup([sourceServer], [sourceRule]), [localServer], [localRule]);
      expect(merged.skippedServers).assertEqual(1);
      expect(merged.skippedRules).assertEqual(1);
      expect(merged.addedServers.length).assertEqual(0);
      expect(merged.addedRules.length).assertEqual(0);
    });

    it('preservesDistinctSourceEntriesThatHaveTheSameSettings', 0, () => {
      const first = barkServer('first', 'Bark');
      const second = barkServer('second', 'Bark');
      const data = backup([first, second], [targetRule('rule-first', first.id), targetRule('rule-second', second.id)]);
      const merged = ConfigBackup.merge(data, [], []);
      expect(merged.addedServers.length).assertEqual(2);
      expect(merged.addedRules[0].targetServerIds[0]).assertEqual(merged.addedServers[0].id);
      expect(merged.addedRules[1].targetServerIds[0]).assertEqual(merged.addedServers[1].id);

      const repeated = ConfigBackup.merge(data, merged.addedServers, merged.addedRules);
      expect(repeated.skippedServers).assertEqual(2);
      expect(repeated.skippedRules).assertEqual(2);
    });

    it('appliesPortableFieldsAndKeepsLocalDeviceState', 0, () => {
      const local = new AppConfig();
      local.btAddress = 'local-pairing';
      local.forwardingEnabled = true;
      local.welcomeShown = true;
      const imported = new AppConfig();
      imported.themeMode = ThemeMode.LIGHT;
      imported.bodyTemplate = '备份模板';
      imported.maxHistoryCount = 75;
      const data = ConfigBackup.parse(ConfigBackup.stringify({
        servers: [], rules: [], settings: ConfigBackup.settingsFrom(imported)
      }));

      ConfigBackup.applySettings(local, data.settings);
      expect(local.btAddress).assertEqual('local-pairing');
      expect(local.forwardingEnabled).assertTrue();
      expect(local.welcomeShown).assertTrue();
      expect(local.themeMode).assertEqual(ThemeMode.LIGHT);
      expect(local.bodyTemplate).assertEqual('备份模板');
      expect(local.maxHistoryCount).assertEqual(75);
    });
  });
}
