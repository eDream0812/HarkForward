import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppConfig } from '../models/AppConfig';
import { PushServer } from '../models/PushServer';
import { ForwardRule } from '../models/ForwardRule';
import { Logger } from './Logger';
import { AppConstants, ThemeMode } from './Constants';
import { AssetKeyStore } from './AssetKeyStore';
import { AsyncLock } from './AsyncLock';
import { ConfigBackup, ConfigBackupData, ConfigBackupMerge } from './ConfigBackup';

interface ListenerEntry {
  keys: string[];
  callback: Callback<Record<string, preferences.ValueType>>;
}

interface BackupWrite {
  key: string;
  value: string;
  previous: string;
  existed: boolean;
}

export interface ConfigImportResult {
  merge: ConfigBackupMerge;
  appConfig: AppConfig | null;
  materialChanged: boolean;
}

export class PreferencesUtil {
  public static readonly PREF_NAME = 'bark_forwarder_prefs';
  public static readonly KEY_BARK_CONFIG = 'bark_config';
  public static readonly KEY_NOTIFICATION_HISTORY = 'notification_history';
  public static readonly KEY_APP_CONFIG = 'app_config';
  public static readonly KEY_PUSH_SERVERS = 'push_servers';
  /** 离线补发队列：网络不可用时积压待发的通知（与历史记录分开存，规避 load 重置竞态） */
  public static readonly KEY_OFFLINE_QUEUE = 'offline_queue';
  /** 通知转发规则列表（主进程写、扩展进程读） */
  public static readonly KEY_FORWARD_RULES = 'forward_rules';

  private static store: preferences.Preferences | null = null;
  private static initPromise: Promise<void> | null = null;
  private static migrated: boolean = false;
  private static listeners: Map<string, ListenerEntry> = new Map();

  /**
   * 全局持久化事务锁：refreshStore 与所有 save* 公开方法共用，
   * 把「变更 → 落盘（含 await flush）」整体串行化，杜绝并发丢更新。
   * 例外：saveNotificationHistory 不加锁（由持锁的 NotificationHistoryManager.persist 调用，重入会死锁）。
   * 非重入锁——持锁任务内严禁再调用任何加锁方法。
   */
  static readonly persistenceLock: AsyncLock = new AsyncLock();

  static init(context: common.UIAbilityContext): Promise<void> {
    if (PreferencesUtil.initPromise) {
      return PreferencesUtil.initPromise;
    }
    PreferencesUtil.initPromise = PreferencesUtil.doInit(context);
    return PreferencesUtil.initPromise;
  }

  private static async doInit(context: common.UIAbilityContext): Promise<void> {
    try {
      PreferencesUtil.store = await preferences.getPreferences(context, PreferencesUtil.PREF_NAME);
      Logger.info('PreferencesUtil initialized successfully');
    } catch (e) {
      Logger.error('Failed to init preferences', e);
      PreferencesUtil.initPromise = null;
    }
  }

  private static async ensureStore(context?: common.Context): Promise<preferences.Preferences | null> {
    if (PreferencesUtil.store) {
      return PreferencesUtil.store;
    }
    if (context) {
      try {
        PreferencesUtil.store = await preferences.getPreferences(context, PreferencesUtil.PREF_NAME);
        if (PreferencesUtil.store && PreferencesUtil.listeners.size > 0) {
          PreferencesUtil.listeners.forEach((entry: ListenerEntry, id: string) => {
            try {
              PreferencesUtil.store!.on('dataChange', entry.keys, entry.callback);
              Logger.info(`Re-registered dataChange listener '${id}' in ensureStore`);
            } catch (e) {
              Logger.error(`Failed to re-register dataChange listener '${id}' in ensureStore`, e);
            }
          });
        }
        return PreferencesUtil.store;
      } catch (e) {
        Logger.error('Failed to init preferences with context', e);
      }
    }
    return null;
  }

  static async refreshStore(context: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      try {
        if (PreferencesUtil.store && PreferencesUtil.listeners.size > 0) {
          PreferencesUtil.listeners.forEach((entry: ListenerEntry, id: string) => {
            try {
              PreferencesUtil.store!.off('dataChange', entry.keys, entry.callback);
            } catch (e) {
              Logger.debug('Failed to unregister prefs listener', e);
            }
          });
        }
        await preferences.removePreferencesFromCache(context, PreferencesUtil.PREF_NAME);
        const newStore = await preferences.getPreferences(context, PreferencesUtil.PREF_NAME);
        PreferencesUtil.store = newStore;
        if (PreferencesUtil.listeners.size > 0) {
          PreferencesUtil.listeners.forEach((entry: ListenerEntry, id: string) => {
            try {
              PreferencesUtil.store!.on('dataChange', entry.keys, entry.callback);
            } catch (e) {
              Logger.error(`Re-register dataChange listener '${id}' failed`, e);
            }
          });
        }
        Logger.info('Preferences store refreshed from disk');
      } catch (e) {
        const err = e as BusinessError;
        Logger.error(`Failed to refresh preferences store: code=${err.code}, message=${err.message}`);
      }
    });
  }

  // ==================== Legacy 键（仅用于迁移清理） ====================
  // KEY_BARK_CONFIG 是历史单服务器配置的存储键。配置已迁移到 AppConfig + PushServer[]，
  // 此处仅保留键名用于迁移时读取旧数据，并在迁移成功后删除该键。

  // ==================== AppConfig ====================

  static async saveAppConfig(config: AppConfig, context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      const store = await PreferencesUtil.ensureStore(context);
      if (!store) {
        Logger.error(`'${PreferencesUtil.KEY_APP_CONFIG}' save skipped: preferences store unavailable`);
        return;
      }
      try {
        store.putSync(PreferencesUtil.KEY_APP_CONFIG, config.toJson());
        await store.flush();
        Logger.info('App config saved');
      } catch (e) {
        const err = e as BusinessError;
        Logger.error(`Failed to save app config: code=${err.code}, message=${err.message}`);
      }
    });
  }

  static async getAppConfig(context?: common.Context): Promise<AppConfig> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      Logger.warn('Preferences store not available, returning default app config');
      return new AppConfig();
    }
    try {
      await PreferencesUtil.migrateIfNeeded(store);
      const jsonStr = store.getSync(PreferencesUtil.KEY_APP_CONFIG, '') as string;
      if (jsonStr && jsonStr.length > 0) {
        return AppConfig.fromJson(jsonStr);
      }
    } catch (e) {
      Logger.error('Failed to read app config', e);
    }
    return new AppConfig();
  }

  // ==================== PushServer list ====================

  static async savePushServers(servers: PushServer[], context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      const store = await PreferencesUtil.ensureStore(context);
      if (!store) {
        Logger.error(`'${PreferencesUtil.KEY_PUSH_SERVERS}' save skipped: preferences store unavailable`);
        return;
      }
      try {
        // 密钥先落 Asset Store Kit，再写 JSON（toJson 已剥离明文 key）
        await AssetKeyStore.syncOnSave(servers);
        const items: string[] = [];
        for (let i = 0; i < servers.length; i++) {
          items.push(servers[i].toJson());
        }
        const jsonStr = JSON.stringify(items);
        store.putSync(PreferencesUtil.KEY_PUSH_SERVERS, jsonStr);
        await store.flush();
        Logger.info(`Push servers saved (${servers.length} servers)`);
      } catch (e) {
        const err = e as BusinessError;
        Logger.error(`Failed to save push servers: code=${err.code}, message=${err.message}`);
      }
    });
  }

  static async getPushServers(context?: common.Context): Promise<PushServer[]> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      Logger.warn('Preferences store not available, returning empty server list');
      return [];
    }
    try {
      await PreferencesUtil.migrateIfNeeded(store);
      const jsonStr = store.getSync(PreferencesUtil.KEY_PUSH_SERVERS, '') as string;
      if (jsonStr && jsonStr.length > 0) {
        const items = JSON.parse(jsonStr) as string[];
        const servers: PushServer[] = [];
        for (let i = 0; i < items.length; i++) {
          servers.push(PushServer.fromJson(items[i]));
        }
        // 从 Asset Store Kit 回填内存密钥（含旧 JSON 的一次性迁移）
        await AssetKeyStore.loadInto(servers);
        return servers;
      }
    } catch (e) {
      Logger.error('Failed to read push servers', e);
    }
    return [];
  }

  // ==================== Forward rules ====================

  static async saveForwardRules(rules: ForwardRule[], context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      const store = await PreferencesUtil.ensureStore(context);
      if (!store) {
        Logger.error(`'${PreferencesUtil.KEY_FORWARD_RULES}' save skipped: preferences store unavailable`);
        return;
      }
      try {
        const items: string[] = [];
        for (let i = 0; i < rules.length; i++) {
          items.push(rules[i].toJson());
        }
        store.putSync(PreferencesUtil.KEY_FORWARD_RULES, JSON.stringify(items));
        await store.flush();
        Logger.info(`Forward rules saved (${rules.length} rules)`);
      } catch (e) {
        const err = e as BusinessError;
        Logger.error(`Failed to save forward rules: code=${err.code}, message=${err.message}`);
      }
    });
  }

  static async getForwardRules(context?: common.Context): Promise<ForwardRule[]> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      Logger.warn('Preferences store not available, returning empty rule list');
      return [];
    }
    try {
      const jsonStr = store.getSync(PreferencesUtil.KEY_FORWARD_RULES, '') as string;
      if (jsonStr && jsonStr.length > 0) {
        const items = JSON.parse(jsonStr) as string[];
        const rules: ForwardRule[] = [];
        for (let i = 0; i < items.length; i++) {
          rules.push(ForwardRule.fromJson(items[i]));
        }
        return rules;
      }
    } catch (e) {
      Logger.error('Failed to read forward rules', e);
    }
    return [];
  }

  static async saveAllConfig(appConfig: AppConfig, servers: PushServer[], context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      const store = await PreferencesUtil.ensureStore(context);
      if (!store) {
        Logger.error(`'${PreferencesUtil.KEY_APP_CONFIG}'+'${PreferencesUtil.KEY_PUSH_SERVERS}' save skipped: ` +
          'preferences store unavailable');
        return;
      }
      try {
        await AssetKeyStore.syncOnSave(servers);
        store.putSync(PreferencesUtil.KEY_APP_CONFIG, appConfig.toJson());
        const items: string[] = [];
        for (let i = 0; i < servers.length; i++) {
          items.push(servers[i].toJson());
        }
        store.putSync(PreferencesUtil.KEY_PUSH_SERVERS, JSON.stringify(items));
        await store.flush();
        Logger.info(`All config saved atomically (${servers.length} servers)`);
      } catch (e) {
        const err = e as BusinessError;
        Logger.error(`Failed to save all config: code=${err.code}, message=${err.message}`);
      }
    });
  }

  // ==================== Config backup ====================

  static async readConfigBackup(context: common.Context): Promise<ConfigBackupData> {
    return PreferencesUtil.persistenceLock.run(async (): Promise<ConfigBackupData> => {
      const store = await PreferencesUtil.configBackupStore(context);
      const serverItems = PreferencesUtil.backupItems(store.getSync(PreferencesUtil.KEY_PUSH_SERVERS, '') as string);
      const ruleItems = PreferencesUtil.backupItems(store.getSync(PreferencesUtil.KEY_FORWARD_RULES, '') as string);
      const config = PreferencesUtil.backupAppConfig(store.getSync(PreferencesUtil.KEY_APP_CONFIG, '') as string);
      return {
        servers: await PreferencesUtil.backupServers(serverItems),
        rules: ruleItems.map((item: string): ForwardRule => ForwardRule.fromJson(item)),
        settings: ConfigBackup.settingsFrom(config)
      };
    });
  }

  static async importConfigBackup(data: ConfigBackupData, applySettings: boolean,
    context: common.Context): Promise<ConfigImportResult> {
    return PreferencesUtil.persistenceLock.run(async (): Promise<ConfigImportResult> => {
      const store = await PreferencesUtil.configBackupStore(context);
      const serverKey = PreferencesUtil.KEY_PUSH_SERVERS;
      const ruleKey = PreferencesUtil.KEY_FORWARD_RULES;
      const serverJson = store.getSync(serverKey, '') as string;
      const ruleJson = store.getSync(ruleKey, '') as string;
      const serverItems = PreferencesUtil.backupItems(serverJson);
      const ruleItems = PreferencesUtil.backupItems(ruleJson);
      const servers = await PreferencesUtil.backupServers(serverItems);
      const rules = ruleItems.map((item: string): ForwardRule => ForwardRule.fromJson(item));
      const merge = ConfigBackup.merge(data, servers, rules);
      const writes: BackupWrite[] = [];
      // 原有条目按原 JSON 保留；这里只追加导入项，也不覆盖已有的 Asset Store 别名。
      if (merge.addedServers.length > 0) {
        const added = merge.addedServers.map((server: PushServer): string => server.toJson());
        writes.push({ key: serverKey, value: JSON.stringify(serverItems.concat(added)), previous: serverJson,
          existed: store.hasSync(serverKey) });
      }
      if (merge.addedRules.length > 0) {
        const added = merge.addedRules.map((rule: ForwardRule): string => rule.toJson());
        writes.push({ key: ruleKey, value: JSON.stringify(ruleItems.concat(added)), previous: ruleJson,
          existed: store.hasSync(ruleKey) });
      }
      let config: AppConfig | null = null;
      let materialChanged = false;
      if (applySettings) {
        const configKey = PreferencesUtil.KEY_APP_CONFIG;
        const configJson = store.getSync(configKey, '') as string;
        config = PreferencesUtil.backupAppConfig(configJson);
        materialChanged = config.immersiveMaterial !== data.settings.immersiveMaterial;
        ConfigBackup.applySettings(config, data.settings);
        writes.push({ key: configKey, value: config.toJson(), previous: configJson, existed: store.hasSync(configKey) });
      }
      await PreferencesUtil.commitBackup(store, writes, merge.addedServers);
      return { merge: merge, appConfig: config, materialChanged: materialChanged };
    });
  }

  private static async configBackupStore(context: common.Context): Promise<preferences.Preferences> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      throw new Error('Preferences store unavailable');
    }
    await PreferencesUtil.migrateIfNeeded(store);
    return store;
  }

  private static backupItems(json: string): string[] {
    if (json.length === 0) {
      return [];
    }
    const items = JSON.parse(json) as Object;
    if (!Array.isArray(items) || (items as Object[]).some((item: Object): boolean => typeof item !== 'string')) {
      throw new Error('Invalid saved configuration list');
    }
    return items as string[];
  }

  private static backupAppConfig(json: string): AppConfig {
    return json.length > 0 ? AppConfig.fromJson(json) : new AppConfig();
  }

  private static async backupServers(items: string[]): Promise<PushServer[]> {
    const servers: PushServer[] = [];
    for (const item of items) {
      const server = PushServer.fromJson(item);
      if (server.isBark()) {
        const key = await AssetKeyStore.loadKey(server.id, true);
        if (key.length > 0) {
          server.encryptionKey = key;
        }
      }
      servers.push(server);
    }
    return servers;
  }

  private static async commitBackup(store: preferences.Preferences, writes: BackupWrite[],
    addedServers: PushServer[]): Promise<void> {
    const savedKeys: string[] = [];
    let written = 0;
    try {
      for (const server of addedServers) {
        if (server.isBark() && server.encryptionKey.length > 0) {
          if (!await AssetKeyStore.saveKey(server.id, server.encryptionKey)) {
            throw new Error('Failed to save imported Bark key');
          }
          savedKeys.push(server.id);
        }
      }
      for (const write of writes) {
        store.putSync(write.key, write.value);
        written++;
      }
      if (written > 0) {
        await store.flush();
      }
    } catch (e) {
      if (written > 0) {
        try {
          for (let i = written - 1; i >= 0; i--) {
            const write = writes[i];
            if (write.existed) {
              store.putSync(write.key, write.previous);
            } else {
              store.deleteSync(write.key);
            }
          }
          await store.flush();
        } catch (rollbackError) {
          // 回滚未落盘时保留新密钥，磁盘可能仍引用这些密钥。
          Logger.error('Config backup import rollback failed');
          throw new Error('Failed to roll back imported configuration');
        }
      }
      for (const id of savedKeys) {
        await AssetKeyStore.removeKey(id);
      }
      throw e as Error;
    }
  }

  // ==================== Offline queue ====================

  static async saveOfflineQueue(jsonStr: string, context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      await PreferencesUtil.saveOfflineQueueDirect(jsonStr, context);
    });
  }

  /**
   * 无锁版本：仅供**已持有 persistenceLock** 的调用方使用（当前是 OfflineQueueManager）。
   *
   * 它需要「读盘 → 改内存 → 写盘」原子完成，若内部再申请同一把锁会死锁
   * （AsyncLock 不可重入）。其他调用方请用 saveOfflineQueue。
   */
  static async saveOfflineQueueDirect(jsonStr: string, context?: common.Context): Promise<void> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      Logger.error(`'${PreferencesUtil.KEY_OFFLINE_QUEUE}' save skipped: preferences store unavailable`);
      return;
    }
    try {
      store.putSync(PreferencesUtil.KEY_OFFLINE_QUEUE, jsonStr);
      await store.flush();
      Logger.info('Offline queue saved');
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`Failed to save offline queue: code=${err.code}, message=${err.message}`);
    }
  }

  static async getOfflineQueue(context?: common.Context): Promise<string> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      return '[]';
    }
    try {
      return store.getSync(PreferencesUtil.KEY_OFFLINE_QUEUE, '[]') as string;
    } catch (e) {
      Logger.error('Failed to read offline queue', e);
    }
    return '[]';
  }

  // ==================== Migration ====================

  private static async migrateIfNeeded(store: preferences.Preferences): Promise<void> {
    if (PreferencesUtil.migrated) {
      return;
    }
    PreferencesUtil.migrated = true;

    const newConfigStr = store.getSync(PreferencesUtil.KEY_APP_CONFIG, '') as string;
    if (newConfigStr && newConfigStr.length > 0) {
      const existingConfig = AppConfig.fromJson(newConfigStr);
      if (!existingConfig.welcomeShown) {
        existingConfig.welcomeShown = true;
        store.putSync(PreferencesUtil.KEY_APP_CONFIG, existingConfig.toJson());
        await store.flush();
        Logger.info('Patch: set welcomeShown=true for existing user');
      }
      Logger.info('Migration already done, skipping');
      return;
    }

    const oldConfigStr = store.getSync(PreferencesUtil.KEY_BARK_CONFIG, '') as string;
    if (!oldConfigStr || oldConfigStr.length === 0) {
      Logger.info('No old config to migrate');
      return;
    }

    try {
      const oldConfig = JSON.parse(oldConfigStr) as Record<string, Object>;

      const appConfig = new AppConfig();
      appConfig.saveHistory = (oldConfig['saveHistory'] as boolean) ?? true;
      appConfig.maxHistoryCount = (oldConfig['maxHistoryCount'] as number) ?? AppConstants.DEFAULT_MAX_HISTORY;
      appConfig.themeMode = (oldConfig['themeMode'] as string) ?? ThemeMode.SYSTEM;
      appConfig.btAddress = (oldConfig['btAddress'] as string) ?? '';
      appConfig.welcomeShown = true;

      const server = new PushServer();
      server.id = PushServer.generateId();
      server.type = 'bark';
      server.name = 'Bark 服务器';
      server.serverUrl = (oldConfig['serverUrl'] as string) ?? '';
      server.deviceKey = (oldConfig['deviceKey'] as string) ?? '';
      server.enabled = true;
      server.group = (oldConfig['group'] as string) ?? 'HarmonyOS';
      server.level = (oldConfig['level'] as string) ?? 'active';
      server.icon = (oldConfig['icon'] as string) ?? '';
      server.sound = (oldConfig['sound'] as string) ?? '';
      server.enableEncryption = (oldConfig['enableEncryption'] as boolean) ?? false;
      server.encryptionAlgo = (oldConfig['encryptionAlgo'] as string) ?? 'AES-128';
      server.encryptionMode = (oldConfig['encryptionMode'] as string) ?? 'CBC';
      server.encryptionKey = (oldConfig['encryptionKey'] as string) ?? '';

      const servers: PushServer[] = [];
      if (server.isValid()) {
        servers.push(server);
      }

      await AssetKeyStore.syncOnSave(servers);
      store.putSync(PreferencesUtil.KEY_APP_CONFIG, appConfig.toJson());
      const serverItems: string[] = [];
      for (let i = 0; i < servers.length; i++) {
        serverItems.push(servers[i].toJson());
      }
      store.putSync(PreferencesUtil.KEY_PUSH_SERVERS, JSON.stringify(serverItems));
      store.deleteSync(PreferencesUtil.KEY_BARK_CONFIG);
      await store.flush();

      Logger.info('Migration from legacy BarkConfig to AppConfig+PushServer completed, legacy key removed');
    } catch (e) {
      Logger.error('Migration failed', e);
    }
  }

  // ==================== Notification History ====================

  /**
   * 注意：本方法刻意不加 persistenceLock——唯一调用方是已持锁的
   * NotificationHistoryManager.persist，重入会死锁。
   * 新的调用方必须自行持有 persistenceLock 后再调本方法。
   */
  static async saveNotificationHistory(historyJson: string, context?: common.Context): Promise<void> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      Logger.error(`'${PreferencesUtil.KEY_NOTIFICATION_HISTORY}' save skipped: preferences store unavailable`);
      return;
    }
    try {
      store.putSync(PreferencesUtil.KEY_NOTIFICATION_HISTORY, historyJson);
      await store.flush();
      Logger.info('Notification history saved');
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`Failed to save notification history (${historyJson.length} bytes): ` +
        `code=${err.code}, message=${err.message}`);
    }
  }

  static async getNotificationHistory(context?: common.Context): Promise<string> {
    const store = await PreferencesUtil.ensureStore(context);
    if (!store) {
      return '[]';
    }
    try {
      return store.getSync(PreferencesUtil.KEY_NOTIFICATION_HISTORY, '[]') as string;
    } catch (e) {
      Logger.error('Failed to read notification history', e);
    }
    return '[]';
  }

  static registerChangeListener(id: string, keys: string[], callback: Callback<Record<string, preferences.ValueType>>): void {
    const entry: ListenerEntry = { keys: keys, callback: callback };
    PreferencesUtil.listeners.set(id, entry);
    if (PreferencesUtil.store) {
      try {
        PreferencesUtil.store.on('dataChange', keys, callback);
      } catch (e) {
        Logger.error(`registerChangeListener '${id}' failed`, e);
      }
    }
  }

  static unregisterChangeListener(id: string): void {
    const entry = PreferencesUtil.listeners.get(id);
    if (entry && PreferencesUtil.store) {
      try {
        PreferencesUtil.store.off('dataChange', entry.keys, entry.callback);
      } catch (e) {
        Logger.debug('Failed to unregister prefs listener', e);
      }
    }
    PreferencesUtil.listeners.delete(id);
  }
}
