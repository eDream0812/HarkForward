import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from './Logger';
import { PushServer } from '../models/PushServer';

/**
 * Bark 加密密钥的安全存储（Asset Store Kit）。
 *
 * 密钥不再写入 Preferences 明文 JSON，而是按服务器 id 为别名存入
 * 系统关键资产库（硬件加密，随系统锁态保护）。
 *
 * 可访问性取 DEVICE_POWERED_ON：通知转发扩展进程可能在熄屏/
 * 首次解锁前运行，密钥需在设备开机状态下随时可读。
 */
export class AssetKeyStore {
  private static readonly ALIAS_PREFIX: string = 'harkforward_bark_key_';

  static isSupported(): boolean {
    return canIUse('SystemCapability.Security.Asset');
  }

  private static aliasFor(serverId: string): Uint8Array {
    return AssetKeyStore.toBytes(`${AssetKeyStore.ALIAS_PREFIX}${serverId}`);
  }

  /** 保存（新增或覆盖）指定服务器的密钥。返回是否成功。 */
  static async saveKey(serverId: string, key: string): Promise<boolean> {
    if (!AssetKeyStore.isSupported()) {
      Logger.error('AssetKeyStore: device does not support Asset Store');
      return false;
    }
    try {
      const attrs: asset.AssetMap = new Map();
      attrs.set(asset.Tag.ALIAS, AssetKeyStore.aliasFor(serverId));
      attrs.set(asset.Tag.SECRET, AssetKeyStore.toBytes(key));
      attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_POWERED_ON);
      attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      await asset.add(attrs);
      return true;
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`AssetKeyStore.saveKey failed: ${err.code} ${err.message}`);
      return false;
    }
  }

  /** 读取指定服务器的密钥。备份时读取失败应中止，避免悄悄丢失可以恢复的密钥。 */
  static async loadKey(serverId: string, strict: boolean = false): Promise<string> {
    if (!AssetKeyStore.isSupported()) {
      return '';
    }
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, AssetKeyStore.aliasFor(serverId));
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const results: Array<asset.AssetMap> = await asset.query(query);
      if (results.length === 0) {
        return '';
      }
      const secretBytes = results[0].get(asset.Tag.SECRET) as Uint8Array | undefined;
      if (!secretBytes) {
        return '';
      }
      return AssetKeyStore.fromBytes(secretBytes);
    } catch (e) {
      // 查无此项时 asset.query 抛 NOT_FOUND 业务错误，按空串处理
      const err = e as BusinessError;
      if (String(err.code) !== '24000002') {
        Logger.error(`AssetKeyStore.loadKey failed: ${err.code} ${err.message}`);
        if (strict) {
          throw new Error('Failed to read Bark key');
        }
      }
      return '';
    }
  }

  /** 删除指定服务器的密钥（服务器被删除时调用）。 */
  static async removeKey(serverId: string): Promise<void> {
    if (!AssetKeyStore.isSupported()) {
      return;
    }
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, AssetKeyStore.aliasFor(serverId));
      await asset.remove(query);
    } catch (e) {
      const err = e as BusinessError;
      if (String(err.code) !== '24000002') {
        Logger.error(`AssetKeyStore.removeKey failed: ${err.code} ${err.message}`);
      }
    }
  }

  /**
   * 服务器列表从 Preferences 读出后回填内存密钥。
   *
   * 兼容迁移：旧版数据 key 存在 JSON 里（fromJson 仍会读出），
   * 若 asset 中尚无该服务器的密钥而内存值非空，则顺手写入 asset——
   * 下次保存后 JSON 里的明文 key 被剥离，迁移一次性完成。
   */
  static async loadInto(servers: PushServer[]): Promise<void> {
    if (!AssetKeyStore.isSupported()) {
      return;
    }
    for (let i = 0; i < servers.length; i++) {
      const server = servers[i];
      if (server.type !== 'bark') {
        continue;
      }
      try {
        const assetKey = await AssetKeyStore.loadKey(server.id);
        if (assetKey.length > 0) {
          server.encryptionKey = assetKey;
        } else if (server.encryptionKey.length > 0) {
          await AssetKeyStore.saveKey(server.id, server.encryptionKey);
          Logger.info(`Migrated legacy JSON key into asset store for server ${server.id}`);
        }
      } catch (e) {
        Logger.error(`AssetKeyStore.loadInto failed for server ${server.id}`, e);
      }
    }
  }

  /** 服务器列表保存到 Preferences 前，把内存中的密钥 upsert 进 asset。 */
  static async syncOnSave(servers: PushServer[]): Promise<void> {
    if (!AssetKeyStore.isSupported()) {
      return;
    }
    for (let i = 0; i < servers.length; i++) {
      const server = servers[i];
      if (server.type !== 'bark' || server.encryptionKey.length === 0) {
        continue;
      }
      const ok = await AssetKeyStore.saveKey(server.id, server.encryptionKey);
      if (!ok) {
        Logger.warn(`Failed to persist key into asset store for server ${server.name}`);
      }
    }
  }

  private static toBytes(str: string): Uint8Array {
    const encoder = new util.TextEncoder();
    return encoder.encodeInto(str);
  }

  private static fromBytes(bytes: Uint8Array): string {
    const decoder = util.TextDecoder.create('utf-8');
    return decoder.decodeToString(bytes);
  }
}
