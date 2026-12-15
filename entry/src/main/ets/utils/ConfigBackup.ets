import { AppConfig } from '../models/AppConfig';
import { ForwardRule, RuleField } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { ThemeMode } from './Constants';
import {
  CALL_EVENT_VALUES, RULE_COMBINE_VALUES, RULE_FIELD_VALUES_APP, RULE_FIELD_VALUES_SMS, RULE_MODE_VALUES,
  RULE_TYPE_VALUES
} from './Labels';
import { SERVER_TYPES } from './ServerTypes';

export interface BackupSettings {
  titleTemplate: string;
  bodyTemplate: string;
  themeMode: string;
  immersiveMaterial: boolean;
  saveHistory: boolean;
  maxHistoryCount: number;
  logEnabled: boolean;
}

export interface ConfigBackupData {
  servers: PushServer[];
  rules: ForwardRule[];
  settings: BackupSettings;
}

export interface ConfigBackupMerge {
  addedServers: PushServer[];
  addedRules: ForwardRule[];
  skippedServers: number;
  skippedRules: number;
  missingTargets: number;
}

export class ConfigBackup {
  private static readonly FORMAT: string = 'harmonysend-config';
  private static readonly VERSION: number = 1;
  private static readonly INVALID: string = '配置文件格式无效';

  static settingsFrom(config: AppConfig): BackupSettings {
    return {
      titleTemplate: config.titleTemplate,
      bodyTemplate: config.bodyTemplate,
      themeMode: config.themeMode,
      immersiveMaterial: config.immersiveMaterial,
      saveHistory: config.saveHistory,
      maxHistoryCount: config.maxHistoryCount,
      logEnabled: config.logEnabled
    };
  }

  static applySettings(config: AppConfig, settings: BackupSettings): void {
    config.titleTemplate = settings.titleTemplate;
    config.bodyTemplate = settings.bodyTemplate;
    config.themeMode = settings.themeMode;
    config.immersiveMaterial = settings.immersiveMaterial;
    config.saveHistory = settings.saveHistory;
    config.maxHistoryCount = settings.maxHistoryCount;
    config.logEnabled = settings.logEnabled;
  }

  static stringify(data: ConfigBackupData): string {
    const servers: Record<string, Object>[] = data.servers.map((server: PushServer): Record<string, Object> => {
      const raw = JSON.parse(server.toJson()) as Record<string, Object>;
      if (server.isBark() && server.encryptionKey.length > 0) {
        raw['encryptionKey'] = server.encryptionKey;
      }
      return raw;
    });
    const rules: Object[] = data.rules.map((rule: ForwardRule): Object => JSON.parse(rule.toJson()) as Object);
    const envelope: Record<string, Object> = {
      'app': ConfigBackup.FORMAT,
      'version': ConfigBackup.VERSION,
      'servers': servers,
      'rules': rules,
      'settings': data.settings
    };
    return JSON.stringify(envelope, null, 2);
  }

  static parse(content: string): ConfigBackupData {
    let parsed: Object;
    try {
      parsed = JSON.parse(content) as Object;
    } catch (e) {
      throw new Error(ConfigBackup.INVALID);
    }
    const raw = ConfigBackup.requireObject(parsed);
    if (raw['app'] === 'harmonysend-server-config') {
      throw new Error('旧版服务器配置文件无法导入，请选择设置页导出的配置备份');
    }
    if (raw['app'] !== ConfigBackup.FORMAT) {
      throw new Error(ConfigBackup.INVALID);
    }
    if (raw['version'] !== ConfigBackup.VERSION) {
      throw new Error('不支持此配置文件版本');
    }
    if (!Array.isArray(raw['servers']) || !Array.isArray(raw['rules'])) {
      throw new Error(ConfigBackup.INVALID);
    }
    return {
      servers: ConfigBackup.parseServers(raw['servers'] as Object[]),
      rules: ConfigBackup.parseRules(raw['rules'] as Object[]),
      settings: ConfigBackup.parseSettings(raw['settings'])
    };
  }

  private static requireObject(value: Object | undefined): Record<string, Object> {
    if (!value || typeof value !== 'object' || Array.isArray(value)) {
      throw new Error(ConfigBackup.INVALID);
    }
    return value as Record<string, Object>;
  }

  private static checkId(value: Object, seen: Set<string>): void {
    if (typeof value !== 'string' || value.trim().length === 0 || seen.has(value)) {
      throw new Error(ConfigBackup.INVALID);
    }
    seen.add(value);
  }

  private static stringList(value: Object): string[] {
    if (!Array.isArray(value) || (value as Object[]).some((item: Object): boolean => typeof item !== 'string')) {
      throw new Error(ConfigBackup.INVALID);
    }
    return value as string[];
  }

  private static parseServers(items: Object[]): PushServer[] {
    const defaults = JSON.parse(new PushServer().toJson()) as Record<string, Object>;
    const fields = Object.keys(defaults);
    const seen = new Set<string>();
    return items.map((item: Object): PushServer => {
      const raw = ConfigBackup.requireObject(item);
      ConfigBackup.checkId(raw['id'], seen);
      if (typeof raw['type'] !== 'string' || SERVER_TYPES.indexOf(raw['type'] as string) < 0 ||
        typeof raw['name'] !== 'string' || typeof raw['enabled'] !== 'boolean' ||
        (raw['encryptionKey'] !== undefined && typeof raw['encryptionKey'] !== 'string')) {
        throw new Error(ConfigBackup.INVALID);
      }
      // 字段类型与模型默认值保持一致，后续新增字段缺省时仍可读取版本 1 的备份。
      for (const field of fields) {
        if (raw[field] !== undefined && typeof raw[field] !== typeof defaults[field]) {
          throw new Error(ConfigBackup.INVALID);
        }
      }
      const server = PushServer.fromJson(JSON.stringify(raw));
      if (!server.isBark() && server.encryptionKey.length > 0) {
        throw new Error(ConfigBackup.INVALID);
      }
      return server;
    });
  }

  private static parseRules(items: Object[]): ForwardRule[] {
    const knownFields = [...RULE_FIELD_VALUES_APP, ...RULE_FIELD_VALUES_SMS, RuleField.CALLER];
    const seen = new Set<string>();
    return items.map((item: Object): ForwardRule => {
      const raw = ConfigBackup.requireObject(item);
      ConfigBackup.checkId(raw['id'], seen);
      if (typeof raw['name'] !== 'string' || typeof raw['enabled'] !== 'boolean' ||
        typeof raw['ruleType'] !== 'string' || RULE_TYPE_VALUES.indexOf(raw['ruleType'] as string) < 0 ||
        typeof raw['combineMode'] !== 'string' || RULE_COMBINE_VALUES.indexOf(raw['combineMode'] as string) < 0 ||
        typeof raw['targetAllServers'] !== 'boolean' || typeof raw['titleTemplate'] !== 'string' ||
        typeof raw['bodyTemplate'] !== 'string' || !Array.isArray(raw['conditions'])) {
        throw new Error(ConfigBackup.INVALID);
      }
      ConfigBackup.stringList(raw['targetServerIds']);
      const callTypes = ConfigBackup.stringList(raw['callTypes']);
      if (callTypes.some((type: string): boolean => CALL_EVENT_VALUES.indexOf(type) < 0)) {
        throw new Error(ConfigBackup.INVALID);
      }
      const conditionIds = new Set<string>();
      for (const item of raw['conditions'] as Object[]) {
        const condition = ConfigBackup.requireObject(item);
        ConfigBackup.checkId(condition['id'], conditionIds);
        if (typeof condition['field'] !== 'string' || knownFields.indexOf(condition['field'] as string) < 0 ||
          typeof condition['mode'] !== 'string' || RULE_MODE_VALUES.indexOf(condition['mode'] as string) < 0 ||
          typeof condition['value'] !== 'string') {
          throw new Error(ConfigBackup.INVALID);
        }
      }
      return ForwardRule.fromJson(JSON.stringify(raw));
    });
  }

  private static parseSettings(value: Object): BackupSettings {
    const raw = ConfigBackup.requireObject(value);
    if (typeof raw['titleTemplate'] !== 'string' || typeof raw['bodyTemplate'] !== 'string' ||
      typeof raw['themeMode'] !== 'string' ||
      [ThemeMode.SYSTEM, ThemeMode.LIGHT, ThemeMode.DARK].indexOf(raw['themeMode'] as string) < 0 ||
      typeof raw['immersiveMaterial'] !== 'boolean' || typeof raw['saveHistory'] !== 'boolean' ||
      typeof raw['maxHistoryCount'] !== 'number' || !Number.isSafeInteger(raw['maxHistoryCount'] as number) ||
      (raw['maxHistoryCount'] as number) < 1 || typeof raw['logEnabled'] !== 'boolean') {
      throw new Error(ConfigBackup.INVALID);
    }
    return {
      titleTemplate: raw['titleTemplate'] as string,
      bodyTemplate: raw['bodyTemplate'] as string,
      themeMode: raw['themeMode'] as string,
      immersiveMaterial: raw['immersiveMaterial'] as boolean,
      saveHistory: raw['saveHistory'] as boolean,
      maxHistoryCount: raw['maxHistoryCount'] as number,
      logEnabled: raw['logEnabled'] as boolean
    };
  }

  static merge(data: ConfigBackupData, localServers: PushServer[], localRules: ForwardRule[]): ConfigBackupMerge {
    const result: ConfigBackupMerge = {
      addedServers: [], addedRules: [], skippedServers: 0, skippedRules: 0, missingTargets: 0
    };
    const mappedIds = new Map<string, string>();
    const usedServerIds = new Set<string>(localServers.map((server: PushServer): string => server.id));
    // 本机规则可能还保留被删除的服务器 ID，导入不能让这些引用重新指向新服务器。
    for (const rule of localRules) {
      for (const id of rule.targetServerIds) {
        usedServerIds.add(id);
      }
    }
    const availableServers = ConfigBackup.indexServers(localServers);
    for (const source of data.servers) {
      const existingId = availableServers.get(ConfigBackup.serverSignature(source))?.shift();
      if (existingId !== undefined) {
        mappedIds.set(source.id, existingId);
        result.skippedServers++;
        continue;
      }
      const added = source.clone();
      added.id = PushServer.generateId();
      while (usedServerIds.has(added.id)) {
        added.id = PushServer.generateId();
      }
      usedServerIds.add(added.id);
      mappedIds.set(source.id, added.id);
      result.addedServers.push(added);
    }

    const availableRules = new Map<string, number>();
    const usedRuleIds = new Set<string>();
    for (const rule of localRules) {
      const signature = ConfigBackup.ruleSignature(rule);
      availableRules.set(signature, (availableRules.get(signature) ?? 0) + 1);
      usedRuleIds.add(rule.id);
    }
    for (const source of data.rules) {
      const added = source.clone();
      const targets = new Set<string>();
      for (const oldId of source.targetServerIds) {
        const id = mappedIds.get(oldId);
        if (id !== undefined) {
          targets.add(id);
        } else if (!source.targetAllServers) {
          result.missingTargets++;
        }
      }
      added.targetServerIds = Array.from(targets);
      const signature = ConfigBackup.ruleSignature(added);
      const available = availableRules.get(signature) ?? 0;
      if (available > 0) {
        availableRules.set(signature, available - 1);
        result.skippedRules++;
        continue;
      }
      added.id = ForwardRule.generateId();
      while (usedRuleIds.has(added.id)) {
        added.id = ForwardRule.generateId();
      }
      usedRuleIds.add(added.id);
      result.addedRules.push(added);
    }
    return result;
  }

  private static indexServers(servers: PushServer[]): Map<string, string[]> {
    const index = new Map<string, string[]>();
    for (const server of servers) {
      const signature = ConfigBackup.serverSignature(server);
      const ids = index.get(signature) ?? [];
      ids.push(server.id);
      index.set(signature, ids);
    }
    return index;
  }

  private static serverSignature(server: PushServer): string {
    const raw = JSON.parse(server.toJson()) as Record<string, Object>;
    raw['id'] = '';
    raw['encryptionKey'] = server.encryptionKey;
    return JSON.stringify(raw);
  }

  private static ruleSignature(rule: ForwardRule): string {
    const copy = rule.clone();
    copy.id = '';
    for (const condition of copy.conditions) {
      condition.id = '';
    }
    return copy.toJson();
  }
}
