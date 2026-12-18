import { common } from '@kit.AbilityKit';
import { OfflineQueueItem, OfflineQueuePayload } from '../models/OfflineQueueItem';
import { PushServer } from '../models/PushServer';
import { BarkSendResult, BarkSender } from './BarkSender';
import { PreferencesUtil } from './PreferencesUtil';
import { NotificationHistoryManager } from './NotificationHistoryManager';
import { AppConstants, RecordStatus } from './Constants';
import { Logger } from './Logger';
import { KeepAliveWorkUtil } from './KeepAliveWorkUtil';

/**
 * 离线补发队列管理器（write-ahead 语义）。
 *
 * 设计前提（官方文档 + 实测）：锁屏即后台，系统在切后台约 2 秒后冻结网络资源、
 * 12 秒后释放，应用默认只有 6~12 秒运行时间就会被挂起。也就是说
 * 「收到通知 → 发 HTTP」这条链随时可能在任意一步被掐断，且**不会有任何返回值**。
 *
 * 因此队列不再只是「失败后的收容所」，而是发送流程的**前置账本**：
 * 1. 发送前先 enqueue() 落盘，标记 inflightSince；
 * 2. 发送结束用 settle() 摘除成功的服务器；
 * 3. 进程若在 1~2 之间被回收，队列项仍在磁盘上，inflightSince 超过
 *    OFFLINE_INFLIGHT_TIMEOUT_MS 后即视为「真的中断了」，下次 flush 重发。
 *
 * 代价是极端情况下可能重复推送一次（at-least-once），但不会再丢。
 *
 * 持久化用独立 Preferences 键 `offline_queue`：与通知历史分开，
 * 避免与 NotificationHistoryManager.load()（整体重置内存数组）产生竞态覆盖。
 *
 * 并发：所有「读盘 → 改内存 → 写盘」都在 persistenceLock 内完成，写盘走
 * saveOfflineQueueDirect（无锁版，避免重入死锁）。历史状态更新一律放到锁外，
 * 因为 updateRecord 自己会申请同一把锁。
 */
export class OfflineQueueManager {
  /**
   * 单条补发的最大重试次数，超过则判定放弃。
   * 12h 有效期内每小时保活约 12 次触发 + 新通知/回前台触发，
   * 24 次上限给足余量；计数只在「网络仍不可用」分支累加，
   * 业务码失败（配额/签名）不重试，不会白烧服务器配额。
   */
  private static readonly MAX_FLUSH_RETRY: number = 24;

  private static queue: OfflineQueueItem[] = [];

  static async load(context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      await OfflineQueueManager.reloadFromDisk(context);
    });
  }

  /**
   * 从磁盘重读队列（调用方必须已持有 persistenceLock）。
   *
   * 每次变更前都重读，是因为主进程与 :notificationSubscriber 是两个独立进程，
   * 各自的静态 queue 不共享；不重读就会用本进程的旧快照覆盖对方的写入。
   */
  private static async reloadFromDisk(context?: common.Context): Promise<void> {
    try {
      const jsonStr: string = await PreferencesUtil.getOfflineQueue(context);
      if (jsonStr && jsonStr !== '[]') {
        const arr = JSON.parse(jsonStr) as Record<string, Object>[];
        OfflineQueueManager.queue = arr.map(
          (obj: Record<string, Object>): OfflineQueueItem => OfflineQueueItem.fromObject(obj));
      } else {
        OfflineQueueManager.queue = [];
      }
      Logger.info(`Loaded offline queue: ${OfflineQueueManager.queue.length} pending items`);
    } catch (e) {
      Logger.error('Failed to load offline queue', e);
      OfflineQueueManager.queue = [];
    }
  }

  static size(): number {
    return OfflineQueueManager.queue.length;
  }

  /**
   * 入队 / 更新目标服务器。
   *
   * @param replaceTargets true=用 item 的目标覆盖已有项（write-ahead 预登记）；
   *                       false=与已有项合并目标（历史行为）
   */
  static async enqueue(
    item: OfflineQueueItem,
    context?: common.Context,
    replaceTargets: boolean = false
  ): Promise<void> {
    const dropped: OfflineQueueItem[] = [];

    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      await OfflineQueueManager.reloadFromDisk(context);

      const existing: number = OfflineQueueManager.queue.findIndex(
        (i: OfflineQueueItem): boolean => i.recordId === item.recordId);
      if (existing >= 0) {
        const old: OfflineQueueItem = OfflineQueueManager.queue[existing];
        if (replaceTargets) {
          old.failedServerIds = item.failedServerIds.slice();
        } else {
          const merged: string[] = old.failedServerIds.slice();
          for (let i = 0; i < item.failedServerIds.length; i++) {
            if (merged.indexOf(item.failedServerIds[i]) < 0) {
              merged.push(item.failedServerIds[i]);
            }
          }
          old.failedServerIds = merged;
        }
        old.pushTitle = item.pushTitle;
        old.pushBody = item.pushBody;
        old.payloads = item.payloads.slice();
        old.appName = item.appName;
        old.expiryTime = Math.max(old.expiryTime, item.expiryTime);
        old.inflightSince = item.inflightSince;
      } else {
        OfflineQueueManager.queue.push(item);
      }

      // 超上限淘汰最早的记录：长期无网时老通知已无补发价值
      if (OfflineQueueManager.queue.length > AppConstants.OFFLINE_QUEUE_MAX) {
        OfflineQueueManager.queue.sort(
          (a: OfflineQueueItem, b: OfflineQueueItem): number => a.enqueueTime - b.enqueueTime);
        const over: number = OfflineQueueManager.queue.length - AppConstants.OFFLINE_QUEUE_MAX;
        for (let i = 0; i < over; i++) {
          const removed: OfflineQueueItem[] = OfflineQueueManager.queue.splice(0, 1);
          if (removed.length > 0) {
            dropped.push(removed[0]);
          }
        }
      }

      await PreferencesUtil.saveOfflineQueueDirect(OfflineQueueManager.serialize(), context);
    });

    // 被淘汰记录的状态更新放在锁外：updateRecord 会申请同一把锁
    // （protectSuccess：已 SUCCESS 的记录不被淘汰降级覆盖，与 flush 侧保护一致）
    for (let i = 0; i < dropped.length; i++) {
      await NotificationHistoryManager.updateRecord(
        dropped[i].recordId, RecordStatus.FAILED, '离线队列已满，未能补发', '', context, true);
    }
    Logger.info(`Offline queue enqueue: recordId=${item.recordId}`);
  }

  /**
   * 发送结束后结算一条队列项。
   *
   * @param remainingServerIds 仍需补发的服务器；空数组表示整条从队列摘除
   * @param bumpRetry 是否累加重试次数（flush 失败时用）
   */
  static async settle(
    recordId: string,
    remainingServerIds: string[],
    bumpRetry: boolean = false,
    context?: common.Context
  ): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      await OfflineQueueManager.reloadFromDisk(context);
      const idx: number = OfflineQueueManager.queue.findIndex(
        (i: OfflineQueueItem): boolean => i.recordId === recordId);
      if (idx < 0) {
        return;
      }
      if (remainingServerIds.length === 0) {
        OfflineQueueManager.queue.splice(idx, 1);
      } else {
        const item: OfflineQueueItem = OfflineQueueManager.queue[idx];
        item.failedServerIds = remainingServerIds.slice();
        item.inflightSince = 0;
        // 冷却期：刚结算保留的条目至少等 OFFLINE_RETRY_COOLDOWN_MS 再重发，
        // 防止同轮/紧接着的 flush 秒级重发（首个请求可能已到达，重发即双投递）
        item.earliestRetryAt = Date.now() + AppConstants.OFFLINE_RETRY_COOLDOWN_MS;
        if (bumpRetry) {
          item.retryCount++;
        }
      }
      await PreferencesUtil.saveOfflineQueueDirect(OfflineQueueManager.serialize(), context);
    });
  }

  /**
   * 发送前标记「正在发」，用于进程崩溃后的超时判定。
   *
   * 只置位不发送：若紧接着进程被冻结，该标记会留在磁盘上；
   * 下次 flush 看到 inflight 已超时（OFFLINE_INFLIGHT_TIMEOUT_MS）才敢重发。
   */
  static async markInflight(recordId: string, context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      await OfflineQueueManager.reloadFromDisk(context);
      const idx: number = OfflineQueueManager.queue.findIndex(
        (i: OfflineQueueItem): boolean => i.recordId === recordId);
      if (idx < 0) {
        return;
      }
      OfflineQueueManager.queue[idx].inflightSince = Date.now();
      await PreferencesUtil.saveOfflineQueueDirect(OfflineQueueManager.serialize(), context);
    });
  }

  /**
   * 尝试补发队列中的记录，受总时间预算约束：到点即停，未处理条目原样留队，
   * 等待下次触发（下一条通知到达 / 应用回前台 / 延迟任务）继续补发。
   *
   * 调用时机：扩展进程每条通知处理完之后（顺带补发上次积压）、UIAbility 回到前台、
   * 延迟任务（WorkScheduler）回调。
   */
  static async flush(context?: common.Context, budgetMs?: number): Promise<void> {
    try {
      await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
        await OfflineQueueManager.reloadFromDisk(context);
      });
      if (OfflineQueueManager.queue.length === 0) {
        return;
      }

      // 快照后遍历：settle() 会重读并替换 queue 引用，不能边遍历边改
      const snapshot: OfflineQueueItem[] = OfflineQueueManager.queue.slice();
      Logger.info(`Offline flush start: ${snapshot.length} items`);

      // 本次 flush 是否仍有「传输层失败、等待网络恢复」的条目：
      // 队列清空 → 取消一次性补发任务；仍有积压 → 刷新注册等下次网络条件满足再拉起
      let sawStillOffline = false;

      await NotificationHistoryManager.load(context);
      const allServers: PushServer[] = await PreferencesUtil.getPushServers(context);

      const budget: number = budgetMs ?? AppConstants.FLUSH_BUDGET_MS;
      const start: number = Date.now();

      for (let i = 0; i < snapshot.length; i++) {
        if (Date.now() - start > budget) {
          Logger.warn(`Offline flush budget exhausted after ${Date.now() - start}ms, ` +
            `${snapshot.length - i} item(s) deferred`);
          break;
        }

        const item: OfflineQueueItem = snapshot[i];
        const now: number = Date.now();

        if (now > item.expiryTime) {
          await NotificationHistoryManager.updateRecord(
            item.recordId, RecordStatus.FAILED, '离线补发超时未送达', '', context, true);
          await OfflineQueueManager.settle(item.recordId, [], false, context);
          Logger.warn(`Offline item expired, dropped: ${item.recordId}`);
          continue;
        }

        // 另一条处理链正在发它且尚未超时：跳过，避免重复推送
        if (item.inflightSince > 0 && now - item.inflightSince < AppConstants.OFFLINE_INFLIGHT_TIMEOUT_MS) {
          Logger.info(`Offline item in-flight, deferred: ${item.recordId}`);
          continue;
        }

        // 冷却期内：刚因传输层失败保留的条目暂不重发，避免近乎同时双投递
        if (item.earliestRetryAt > 0 && now < item.earliestRetryAt) {
          Logger.info(`Offline item in cooldown, deferred: ${item.recordId}`);
          continue;
        }

        const targets: PushServer[] = allServers.filter((s: PushServer): boolean => {
          return s.isUsable() && item.failedServerIds.indexOf(s.id) >= 0;
        });
        if (targets.length === 0) {
          // 目标服务器已被删除或停用，补发无意义
          await NotificationHistoryManager.updateRecord(
            item.recordId, RecordStatus.FAILED, '目标服务器已删除或停用', '', context, true);
          await OfflineQueueManager.settle(item.recordId, [], false, context);
          Logger.warn(`Offline item dropped, no usable target: ${item.recordId}`);
          continue;
        }

        await OfflineQueueManager.markInflight(item.recordId, context);

        const tasks: Promise<BarkSendResult>[] = targets.map((server: PushServer): Promise<BarkSendResult> => {
          const payload: OfflineQueuePayload | undefined =
            item.payloads.find((p: OfflineQueuePayload): boolean => p.serverId === server.id);
          const title: string = payload ? payload.title : item.pushTitle;
          const body: string = payload ? payload.body : item.pushBody;
          const prefixAppName: boolean = payload ? payload.prefixAppName : true;
          const verificationCode: string = payload ? payload.verificationCode : '';
          const barkParams = payload ? payload.barkParams : null;
          return BarkSender.send(
            server, title, body, item.appName, false, prefixAppName, verificationCode, barkParams
          );
        });
        const results: BarkSendResult[] = await Promise.all(tasks);

        let anySuccess: boolean = false;
        let allStillTransport: boolean = true;
        let lastError: string = '';
        const stillFailedIds: string[] = [];
        const retryableIds: string[] = [];

        for (let r = 0; r < results.length; r++) {
          const res: BarkSendResult = results[r];
          if (res.success) {
            anySuccess = true;
            allStillTransport = false;
          } else {
            lastError = res.message;
            stillFailedIds.push(targets[r].id);
            if (res.offlineEligible || BarkSender.isTransportError(res.errorCode)) {
              retryableIds.push(targets[r].id);
            } else {
              allStillTransport = false;
            }
          }
        }

        if (anySuccess) {
          await NotificationHistoryManager.updateRecord(
            item.recordId, RecordStatus.SUCCESS, '离线补发成功', '', context);
          // 只把「传输层失败」的服务器留在队列继续补；业务码失败重发只会白烧配额
          await OfflineQueueManager.settle(item.recordId, retryableIds, false, context);
          Logger.info(`Offline flush success: ${item.recordId}, remaining=${retryableIds.length}`);
          continue;
        }

        if (allStillTransport && item.retryCount + 1 < OfflineQueueManager.MAX_FLUSH_RETRY) {
          // 网络依旧不可用：保留等待下次
          sawStillOffline = true;
          await NotificationHistoryManager.updateRecord(
            item.recordId, RecordStatus.OFFLINE_QUEUED, '网络仍不可用，继续等待补发', lastError, context, true);
          await OfflineQueueManager.settle(item.recordId, stillFailedIds, true, context);
          Logger.warn(`Offline flush still offline: ${item.recordId}, retries=${item.retryCount + 1}`);
          continue;
        }

        await NotificationHistoryManager.updateRecord(
          item.recordId, RecordStatus.FAILED, `离线补发失败: ${lastError}`, '', context, true);
        await OfflineQueueManager.settle(item.recordId, [], false, context);
        Logger.warn(`Offline flush gave up: ${item.recordId}`);
      }

      Logger.info('Offline flush done');
      if (OfflineQueueManager.queue.length === 0) {
        // 队列已清空：清理待执行的一次性补发任务，避免无意义唤醒
        KeepAliveWorkUtil.cancelRetryOnce();
      } else if (sawStillOffline) {
        // 仍有传输层积压（如熄屏网络冻结未解除）：刷新一次性任务注册，
        // 系统在网络条件满足时再次拉起补发
        KeepAliveWorkUtil.scheduleRetryOnce();
      }
    } catch (e) {
      Logger.error('Offline flush failed', e);
    }
  }

  static async clear(context?: common.Context): Promise<void> {
    await PreferencesUtil.persistenceLock.run(async (): Promise<void> => {
      OfflineQueueManager.queue = [];
      await PreferencesUtil.saveOfflineQueueDirect('[]', context);
    });
  }

  private static serialize(): string {
    return JSON.stringify(OfflineQueueManager.queue.map(
      (i: OfflineQueueItem): Record<string, Object> => i.toObject()));
  }
}
