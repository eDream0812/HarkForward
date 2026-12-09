import { NotificationRecord } from '../models/NotificationRecord';
import { PreferencesUtil } from './PreferencesUtil';
import { Logger } from './Logger';
import { AppConstants, RecordStatus } from './Constants';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 统计信息数据类
 */
export class StatsInfo {
  total: number = 0;
  success: number = 0;
  failed: number = 0;
  filtered: number = 0;
  pending: number = 0;
}

/**
 * 通知历史记录管理器
 * 负责通知转发历史的增删改查和持久化
 */
export class NotificationHistoryManager {
  /** 内存缓存 */
  private static history: NotificationRecord[] = [];

  /**
   * 从持久化存储加载历史记录
   */
  static async load(context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      try {
        const jsonStr = await PreferencesUtil.getNotificationHistory(context);
        if (jsonStr && jsonStr !== '[]') {
          const arr = JSON.parse(jsonStr) as Record<string, Object>[];
          NotificationHistoryManager.history = arr.map(obj => NotificationRecord.fromObject(obj));
        } else {
          NotificationHistoryManager.history = [];
        }
        Logger.info(`Loaded ${NotificationHistoryManager.history.length} history records`);
      } catch (e) {
        Logger.error('Failed to load notification history', e);
        NotificationHistoryManager.history = [];
      }
    });
  }

  /**
   * 获取所有历史记录
   */
  static getAll(): NotificationRecord[] {
    return NotificationHistoryManager.history;
  }

  /**
   * 获取最近 N 条记录
   */
  static getRecent(count: number): NotificationRecord[] {
    return NotificationHistoryManager.history.slice(0, count);
  }

  /**
   * 添加一条记录到历史
   * 自动执行数量限制和持久化
   *
   * @param record 通知记录
   * @param maxCount 最大保存数量（0 表示不限制）
   * @param context 上下文（ExtensionAbility 场景需要传入）
   */
  static async addRecord(
    record: NotificationRecord,
    maxCount: number = AppConstants.DEFAULT_MAX_HISTORY,
    context?: common.Context
  ): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      NotificationHistoryManager.history.unshift(record);

      // 数量限制
      if (maxCount > 0 && NotificationHistoryManager.history.length > maxCount) {
        NotificationHistoryManager.history = NotificationHistoryManager.history.slice(0, maxCount);
      }

      // 持久化
      await NotificationHistoryManager.persist(context);
    });
  }

  /**
   * 更新指定 ID 的记录状态。
   *
   * protectSuccess=true 时为降级保护：记录当前状态已是 SUCCESS（该通知已送达过）
   * 则跳过本次更新——离线队列的超时/失败降级不得把「送达过的通知」改成失败。
   * 检查与写入同在 persistenceLock 内，无竞态窗口。
   */
  static async updateRecord(
    id: string,
    status: string,
    statusMessage: string,
    serverResponse: string = '',
    context?: common.Context,
    protectSuccess: boolean = false
  ): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      const record = NotificationHistoryManager.history.find(r => r.id === id);
      if (record) {
        if (protectSuccess && record.status === RecordStatus.SUCCESS) {
          Logger.info(`Skip downgrade of delivered record: ${id} (${statusMessage})`);
          return;
        }
        record.status = status;
        record.statusMessage = statusMessage;
        record.serverResponse = serverResponse;
        await NotificationHistoryManager.persist(context);
      }
    });
  }

  /**
   * 将滞留超过阈值的 pending 记录标记为 failed（转发中断）
   * 记录本身保留（含通知内容），仅更新状态与说明文案。
   * 批量修改后统一持久化一次，避免 N 条记录触发 N 次全量写盘。
   */
  static async reclassifyStalePending(context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      const now: number = Date.now();
      const all: NotificationRecord[] = NotificationHistoryManager.history;
      let changed: boolean = false;
      for (let i = 0; i < all.length; i++) {
        const record: NotificationRecord = all[i];
        if (record.status === RecordStatus.PENDING && now - record.receiveTime > AppConstants.STALE_PENDING_MS) {
          Logger.info(`Marking stale pending record as failed: ${record.id}`);
          record.status = RecordStatus.FAILED;
          record.statusMessage = '转发中断（进程被系统回收）';
          record.serverResponse = '';
          changed = true;
        }
      }
      if (changed) {
        await NotificationHistoryManager.persist(context);
      }
    });
  }

  /**
   * 清除所有历史记录
   */
  static async clearAll(context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      NotificationHistoryManager.history = [];
      await NotificationHistoryManager.persist(context);
      Logger.info('Notification history cleared');
    });
  }

  /**
   * 删除指定记录
   */
  static async deleteRecord(id: string, context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      NotificationHistoryManager.history = NotificationHistoryManager.history.filter(r => r.id !== id);
      await NotificationHistoryManager.persist(context);
    });
  }

  /**
   * 获取统计数据
   */
  static getStatistics(): StatsInfo {
    const stats = new StatsInfo();
    stats.total = NotificationHistoryManager.history.length;

    for (const record of NotificationHistoryManager.history) {
      switch (record.status) {
        case RecordStatus.SUCCESS: stats.success++; break;
        case RecordStatus.FAILED: stats.failed++; break;
        case RecordStatus.FILTERED: stats.filtered++; break;
        case RecordStatus.PENDING: stats.pending++; break;
        // 网络不可用、仍在离线队列等待补发：计入未送达，保证 total 与各分项一致
        case RecordStatus.OFFLINE_QUEUED: stats.pending++; break;
      }
    }

    return stats;
  }

  /**
   * 持久化到 Preferences。
   * 仅在已持有 persistenceLock 的公开方法内调用——「变更内存 + await flush 落盘」
   * 必须整体持锁，否则并发 load/refreshStore 会读到缺少本次写入的中间状态（丢更新）。
   */
  private static async persist(context?: common.Context): Promise<void> {
    let jsonStr = '';
    try {
      jsonStr = JSON.stringify(
        NotificationHistoryManager.history.map((r: NotificationRecord): Record<string, Object> => r.toObject())
      );
      await PreferencesUtil.saveNotificationHistory(jsonStr, context);
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`Failed to persist notification history ` +
        `(${NotificationHistoryManager.history.length} records, json=${jsonStr.length} bytes): ` +
        `code=${err.code}, message=${err.message}`);
    }
  }
}
