import { common } from '@kit.AbilityKit';
import { PushServer } from '../models/PushServer';
import { PreferencesUtil } from './PreferencesUtil';
import { AssetKeyStore } from './AssetKeyStore';
import { Logger } from './Logger';

@ObservedV2
export class ServerStore {
  @Trace servers: PushServer[] = [];
  @Trace enabledCount: number = 0;
  @Trace hasEncryptionIncomplete: boolean = false;

  private context: common.UIAbilityContext | null = null;
  private static instance: ServerStore | null = null;

  private constructor() {}

  static getInstance(): ServerStore {
    if (!ServerStore.instance) {
      ServerStore.instance = new ServerStore();
    }
    return ServerStore.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.context) return;
    this.context = context;
    await this.reload();
  }

  async reload(): Promise<void> {
    if (!this.context) return;
    this.servers = await PreferencesUtil.getPushServers(this.context);
    this.recalc();
    Logger.info(`ServerStore reloaded: ${this.servers.length} servers, ${this.enabledCount} enabled`);
  }

  private recalc(): void {
    let count = 0;
    let incomplete = false;
    for (let i = 0; i < this.servers.length; i++) {
      if (this.servers[i].isUsable()) {
        count++;
      }
      if (this.servers[i].isBark() && this.servers[i].enabled &&
        this.servers[i].hasIncompleteEncryption()) {
        incomplete = true;
      }
    }
    this.enabledCount = count;
    this.hasEncryptionIncomplete = incomplete;
  }

  async toggleEnabled(id: string, enabled: boolean): Promise<void> {
    const idx = this.servers.findIndex((s: PushServer) => s.id === id);
    if (idx < 0) return;
    const server = this.servers[idx];
    if (server.enabled === enabled) return;
    const newServers = [...this.servers];
    newServers[idx] = server.withEnabled(enabled);
    this.servers = newServers;
    this.recalc();
    await this.persist();
    Logger.info(`ServerToggle: ${server.name} enabled=${enabled}`);
  }

  async addServer(server: PushServer): Promise<void> {
    this.servers = [...this.servers, server];
    this.recalc();
    await this.persist();
    Logger.info(`ServerAdded: ${server.name}, total=${this.servers.length}`);
  }

  async updateServer(server: PushServer): Promise<void> {
    const idx = this.servers.findIndex((s: PushServer) => s.id === server.id);
    if (idx >= 0) {
      const newServers = [...this.servers];
      newServers[idx] = server;
      this.servers = newServers;
      this.recalc();
      await this.persist();
      Logger.info(`ServerUpdated: ${server.name}`);
    }
  }

  async removeServer(id: string): Promise<void> {
    const newServers = this.servers.filter((s: PushServer) => s.id !== id);
    this.servers = [...newServers];
    this.recalc();
    // 同步清理 Asset Store 中该服务器的密钥，避免残留孤儿资产
    await AssetKeyStore.removeKey(id);
    await this.persist();
    Logger.info(`ServerRemoved: id=${id}, remaining=${this.servers.length}`);
  }

  async clear(): Promise<void> {
    const removedIds: string[] = [];
    for (let i = 0; i < this.servers.length; i++) {
      removedIds.push(this.servers[i].id);
    }
    this.servers = [];
    this.recalc();
    for (let i = 0; i < removedIds.length; i++) {
      await AssetKeyStore.removeKey(removedIds[i]);
    }
    await this.persist();
    Logger.info('All servers cleared');
  }

  getServerById(id: string): PushServer | null {
    return this.servers.find((s: PushServer) => s.id === id) ?? null;
  }

  /**
   * 「可用服务器」统一出口（enabled && isValid()），可再按类型收窄。
   * 各调用方不要再自行书写过滤条件。
   */
  private usableServers(type?: string): PushServer[] {
    return this.servers.filter((s: PushServer) => {
      if (!s.isUsable()) return false;
      return type === undefined || s.type === type;
    });
  }

  getEnabledServers(): PushServer[] {
    return this.usableServers();
  }

  getEnabledBarkServers(): PushServer[] {
    return this.usableServers('bark');
  }

  private async persist(): Promise<void> {
    if (!this.context) return;
    try {
      const names: string[] = [];
      for (let i = 0; i < this.servers.length; i++) {
        names.push(`${this.servers[i].name ?? 'unnamed'}:enabled=${this.servers[i].enabled}`);
      }
      Logger.info(`Persisting ${this.servers.length} servers: [${names.join(', ')}]`);
      await PreferencesUtil.savePushServers(this.servers, this.context);
    } catch (e) {
      Logger.error('ServerStore.persist failed', e);
    }
  }
}
