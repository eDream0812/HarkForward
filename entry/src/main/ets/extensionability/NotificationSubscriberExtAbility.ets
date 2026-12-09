import {
  notificationExtensionSubscription,
  NotificationSubscriberExtensionAbility
} from '@kit.NotificationKit';
import { common } from '@kit.AbilityKit';
import { BusinessError, runningLock } from '@kit.BasicServicesKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { AppConfig } from '../models/AppConfig';
import { PushServer } from '../models/PushServer';
import { NotificationRecord } from '../models/NotificationRecord';
import { OfflineQueueItem } from '../models/OfflineQueueItem';
import { BarkSender, BarkSendResult } from '../utils/BarkSender';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { NotificationHistoryManager } from '../utils/NotificationHistoryManager';
import { OfflineQueueManager } from '../utils/OfflineQueueManager';
import { CallForwardUtil } from '../utils/CallForwardUtil';
import { KeepAliveWorkUtil } from '../utils/KeepAliveWorkUtil';
import { Logger } from '../utils/Logger';
import { AppConstants, RecordStatus, FilterMode } from '../utils/Constants';

export default class NotificationSubscriberExtAbility extends NotificationSubscriberExtensionAbility {

  /** 系统短信应用包名（用户确认）：仅其通知参与验证码精简 */
  private static readonly SMS_BUNDLE: string = 'com.ohos.mms';

  onDestroy(): void {
    Logger.info('NotificationSubscriberExtAbility onDestroy');
  }

  /**
   * 必须等 processNotification 完成后再返回（async/await）。
   *
   * 若像此前那样 fire-and-forget，回调立即返回会导致扩展进程提前结束生命周期，
   * 系统随即冻结/回收进程，未完成的推送直接中断——历史记录表现为
   * 「转发中断（进程被系统回收）」（参见官方 FAQ faqs-push-9 同类案例）。
   */
  async onReceiveMessage(notificationInfo: notificationExtensionSubscription.NotificationInfo): Promise<void> {
    Logger.info(`onReceiveMessage: ${JSON.stringify(notificationInfo)}`);
    try {
      await this.processNotification(notificationInfo);
    } catch (e) {
      Logger.error('Failed to process notification', e);
    }
  }

  onCancelMessages(hashCodes: Array<string>): void {
    Logger.info(`onCancelMessages: ${JSON.stringify(hashCodes)}`);
  }

  private async processNotification(
    notificationInfo: notificationExtensionSubscription.NotificationInfo
  ): Promise<void> {
    const context = this.context as common.Context;
    // 运行日志：初始化文件路径（幂等；与保活扩展同进程，任一入口先跑即就绪）
    Logger.initFile(context);

    // 进程可能刚被系统因本条通知拉起（用户划掉后台后）——EntryAbility.onCreate
    // 不会在扩展路径执行，来电监听不会自动恢复。此处幂等重注册：
    // 只要有任何通知到达，来电提醒即恢复工作。不 await，不拖慢转发关键路径。
    CallForwardUtil.initCallForward(context).catch((e: Error) => {
      Logger.warn('Call forward re-init in extension failed', e.message);
    });
    // 每小时保活任务自愈：已注册时仅一次 getWorkStatus 查询开销，
    // 未注册（升级/重装/极端丢失）时补注册。fire-and-forget，不拖慢转发路径。
    KeepAliveWorkUtil.ensureScheduled().catch((e: Error) => {
      Logger.warn('Keep-alive ensure failed in extension', e.message);
    });

    // 短时任务兜底：扩展进程可能被系统提前冻结/回收，申请短时任务延长存活窗口。
    // 文档要求申请时机为前台或 onBackground，在扩展进程内可能失败——失败则降级继续。
    let suspendDelayId: number = -1;
    try {
      const delayInfo = backgroundTaskManager.requestSuspendDelay('BarkForwardNotification', (): void => {
        Logger.warn('Transient task is about to expire, notification processing may be interrupted');
      });
      suspendDelayId = delayInfo.requestId;
      Logger.info('Transient task requested for notification processing');
    } catch (e) {
      Logger.warn('requestSuspendDelay failed, continuing without transient task', e);
    }

    let lock: runningLock.RunningLock | null = null;
    try {
      if (runningLock.isSupported(runningLock.RunningLockType.BACKGROUND_USER_IDLE)) {
        lock = await runningLock.create('BarkForwardProcess', runningLock.RunningLockType.BACKGROUND_USER_IDLE);
        lock.hold(AppConstants.LOCK_TIMEOUT_MS);
        Logger.info('RunningLock held for notification processing');
      }
    } catch (e) {
      Logger.warn('RunningLock unavailable, continuing without lock');
      lock = null;
    }

    try {
      await PreferencesUtil.refreshStore(context);
      const appConfig = await PreferencesUtil.getAppConfig(context);
      // 运行日志：每次处理通知时按最新配置同步开关（设置页改开关后扩展进程立即可见）
      Logger.setFileEnabled(appConfig.logEnabled);
      const learnedMap = await PreferencesUtil.getLearnedNameMap(context);
      const servers = await PreferencesUtil.getPushServers(context);
      const enabledServers: PushServer[] = [];
      for (let i = 0; i < servers.length; i++) {
        if (servers[i].isUsable()) {
          enabledServers.push(servers[i]);
        }
      }

      if (enabledServers.length === 0) {
        Logger.warn('No enabled valid servers, skipping');
        return;
      }

      await NotificationHistoryManager.load(context);
      await NotificationHistoryManager.reclassifyStalePending(context);

      const extracted = this.extractNotificationContent(notificationInfo);
      if (extracted === null) {
        // 内容抽不出来就不要转发：空通知对用户毫无价值，还会污染历史列表
        return;
      }
      if (this.trySimplifySmsCode(extracted, appConfig)) {
        Logger.info('SMS verification code simplified');
      }
      Logger.info(`Extracted: appName=${extracted.appName}, title=${extracted.title}, body=${extracted.body}`);

      const record = new NotificationRecord();
      record.bundleName = extracted.bundleName;
      record.appName = extracted.appName;
      record.title = extracted.title;
      record.body = extracted.body;
      record.additionalText = extracted.additionalText;
      record.hashCode = extracted.hashCode;
      record.receiveTime = Date.now();

      const filterResult = this.checkFilter(appConfig, extracted.bundleName, extracted.appName, learnedMap);
      if (filterResult.learnName.length > 0) {
        learnedMap.set(filterResult.learnName, extracted.bundleName);
        await PreferencesUtil.saveLearnedNameMap(learnedMap, context);
        Logger.info(`Learned bundle for name filter entry: ${filterResult.learnName} -> ${extracted.bundleName}`);
      }
      if (filterResult.filtered) {
        record.status = RecordStatus.FILTERED;
        record.isFiltered = true;
        record.filterReason = filterResult.reason;
        Logger.info(`Notification filtered: ${filterResult.reason}`);
        if (appConfig.saveHistory) {
          await NotificationHistoryManager.addRecord(record, appConfig.maxHistoryCount, context);
        }
        return;
      }

      // 服务器级关键词过滤（逐服务器独立判定）：开启过滤且配置了关键词的服务器按
      // 白名单判定，命中才转发；未开启过滤（或没填词）的服务器转发所有通知，
      // 不受其他服务器是否命中影响。开关开启但没填词按未开启处理（防呆）。
      // 所有开启过滤的服务器都未命中且没有未过滤的服务器时才整体 FILTERED。
      // 与上方应用级过滤叠加生效（先应用级后服务器级）。
      const eligibleServers: PushServer[] = [];
      for (let i = 0; i < enabledServers.length; i++) {
        const s: PushServer = enabledServers[i];
        const hasFilter: boolean = s.keywordFilterEnabled && s.keywordFilter.trim().length > 0;
        if (!hasFilter || this.keywordHit(s, extracted.title, extracted.body, extracted.additionalText)) {
          eligibleServers.push(s);
        }
      }
      if (eligibleServers.length === 0) {
        record.status = RecordStatus.FILTERED;
        record.isFiltered = true;
        record.filterReason = '所有服务器均未命中转发关键词';
        Logger.info('Notification filtered: all servers missed keyword filter');
        if (appConfig.saveHistory) {
          await NotificationHistoryManager.addRecord(record, appConfig.maxHistoryCount, context);
        }
        return;
      }

      record.status = RecordStatus.PENDING;
      if (appConfig.saveHistory) {
        await NotificationHistoryManager.addRecord(record, appConfig.maxHistoryCount, context);
      }

      const barkTitle = appConfig.includeTitle ? extracted.title : '';
      const barkBody = this.buildBody(extracted, appConfig);

      // ==================== write-ahead：先落盘登记，再发送 ====================
      // 锁屏=后台时网络资源约 2 秒后就被冻结、进程默认只有 6~12 秒运行时间，
      // 发送随时可能在中途被掐断，而且**拿不到任何返回值**——旧实现要等失败结果
      // 才入队，这一瞬间就直接丢通知（历史里表现为 pending → 「转发中断」）。
      // 现在改为发送前先把「这条通知要发给哪些服务器」写进离线队列并置 inflight：
      // 进程即使此刻被回收，下次唤醒（新通知 / 回前台 / 延迟任务）仍能补发；
      // 发送结束后用 settle() 摘除成功的服务器。代价是极端情况下可能重复推一次。
      const targetServerIds: string[] = [];
      for (let i = 0; i < eligibleServers.length; i++) {
        targetServerIds.push(eligibleServers[i].id);
      }
      const queueItem: OfflineQueueItem = OfflineQueueItem.fromRecord(
        record.id, barkTitle, barkBody, extracted.appName,
        targetServerIds, AppConstants.OFFLINE_QUEUE_TTL_MS
      );
      queueItem.inflightSince = Date.now();
      await OfflineQueueManager.enqueue(queueItem, context, true);

      // 并行发送到所有启用服务器：总耗时收敛为最慢单渠道的耗时，
      // 避免串行叠加导致整体超出扩展进程存活窗口。
      // BarkSender.send 内部已捕获全部异常并返回结果对象，Promise.all 不会中途 rejection。
      const sendTasks: Promise<BarkSendResult>[] = [];
      for (let i = 0; i < eligibleServers.length; i++) {
        const server = eligibleServers[i];
        sendTasks.push(BarkSender.send(server, appConfig, barkTitle, barkBody, extracted.appName));
      }
      const sendResults: BarkSendResult[] = await Promise.all(sendTasks);

      let anySuccess = false;
      let lastErrorMessage = '';
      let sawOfflineEligible = false;
      const retryableServerIds: string[] = [];
      for (let i = 0; i < sendResults.length; i++) {
        if (sendResults[i].success) {
          anySuccess = true;
          Logger.info(`Server "${eligibleServers[i].name}" push success`);
        } else {
          lastErrorMessage = sendResults[i].message;
          Logger.warn(`Server "${eligibleServers[i].name}" push failed: ${sendResults[i].message}`);
          // 传输层失败（DNS 2300006、连接/超时 2300007/2300028 等）与网络状态相关，
          // 留待网络恢复后补发；业务码失败（渠道配额、签名错误）重发只会白烧配额。
          if (sendResults[i].offlineEligible || BarkSender.isTransportError(sendResults[i].errorCode)) {
            sawOfflineEligible = true;
            retryableServerIds.push(eligibleServers[i].id);
          }
        }
      }

      if (anySuccess) {
        await NotificationHistoryManager.updateRecord(
          record.id,
          RecordStatus.SUCCESS,
          `已转发到 ${eligibleServers.length} 个服务器`,
          '',
          context
        );
        // 部分服务器仍失败时留在队列里继续补，已成功的不再重发
        await OfflineQueueManager.settle(record.id, retryableServerIds, false, context);
      } else if (sawOfflineEligible) {
        // 全部失败且至少有一个是网络类失败：保留在队列等待补发，
        // 状态用 OFFLINE_QUEUED（区别于 PENDING），避免被 stale 判定
        // 误标成“转发中断（进程被系统回收）”
        await NotificationHistoryManager.updateRecord(
          record.id,
          RecordStatus.OFFLINE_QUEUED,
          `网络不可用，已加入离线补发队列（${retryableServerIds.length} 个服务器待补发）`,
          lastErrorMessage,
          context
        );
        await OfflineQueueManager.settle(record.id, retryableServerIds, false, context);
        Logger.info(`Kept for offline retry: ${record.id}, servers=${retryableServerIds.length}`);
      } else {
        await NotificationHistoryManager.updateRecord(
          record.id,
          RecordStatus.FAILED,
          lastErrorMessage,
          '',
          context
        );
        // 纯业务性失败：从队列摘除，避免无意义重发
        await OfflineQueueManager.settle(record.id, [], false, context);
      }

      Logger.info(`Notification processing complete: ${anySuccess ? 'success' : (sawOfflineEligible ? 'queued' : 'failed')}`);

      // 熄屏网络冻结导致的传输层失败：调度一次性网络条件延迟任务，系统在网络
      // 条件满足时（含息屏下恢复、亮屏解锁）自动拉起补发，不再被动等下一条
      // 通知/回前台。幂等调度，队列清空后由 flush 侧 cancelRetryOnce 清理。
      if (sawOfflineEligible) {
        KeepAliveWorkUtil.scheduleRetryOnce();
      }

      // 本次通知闭环后再补发积压队列（限时 FLUSH_BUDGET_MS）：绝不能放在发送之前，
      // 否则大积压会把当前通知的 PENDING 窗口拖到分钟级，触发「转发中断（进程被系统回收）」。
      // 后置即使 flush 中途进程被回收也无害——积压队列持久化在盘上，
      // 下一条通知到达 / 应用回前台时会继续补发。此时仍持有 RunningLock 与短时任务。
      await OfflineQueueManager.flush(context);
    } finally {
      if (lock !== null) {
        try {
          lock.unhold();
          Logger.info('RunningLock released after notification processing');
        } catch (e) {
          Logger.debug('RunningLock release failed (may already be released)', e);
        }
      }
      if (suspendDelayId !== -1) {
        try {
          backgroundTaskManager.cancelSuspendDelay(suspendDelayId);
        } catch (e) {
          Logger.debug('cancelSuspendDelay failed (may already been cancelled)', e);
        }
      }
    }
  }

  /**
   * 从订阅回调里抽取通知内容。
   *
   * @returns 抽取结果；**解析失败时返回 null**。
   *   绝不能返回「字段全空但合法」的对象——那会让下游照常走完过滤、历史、转发，
   *   最终推出去一条没有任何内容的空通知，比直接丢弃更糟。
   */
  private extractNotificationContent(
    notificationInfo: notificationExtensionSubscription.NotificationInfo
  ): NotificationExtracted | null {
    const result = new NotificationExtracted();

    try {
      const info = JSON.parse(JSON.stringify(notificationInfo)) as Record<string, Object>;

      result.bundleName = (info['bundleName'] as string) ??
        (info['bundle'] as string) ??
        (info['packageName'] as string) ??
        '';
      result.hashCode = (info['hashCode'] as string) ??
        (info['hashcode'] as string) ??
        '';
      result.appName = (info['appName'] as string) ??
        (info['label'] as string) ??
        result.bundleName;

      if (!result.appName && result.bundleName) {
        const parts = result.bundleName.split('.');
        result.appName = parts[parts.length - 1] || result.bundleName;
      }

      const topContent = info['content'] as Record<string, Object> | undefined;
      if (topContent && typeof topContent === 'object') {
        result.title = (topContent['title'] as string) ?? result.title;
        result.body = (topContent['text'] as string) ?? result.body;
        result.additionalText = (topContent['additionalText'] as string) ?? result.additionalText;
      }

      const notification = info['notification'] as Record<string, Object> | undefined;
      const request = (info['request'] as Record<string, Object>) ??
        (notification?.['request'] as Record<string, Object>);

      if (request) {
        result.bundleName = result.bundleName ||
          (request['bundleName'] as string) ||
          (request['bundle'] as string) ||
          '';

        const reqContent = request['content'] as Record<string, Object> | undefined;
        if (reqContent) {
          const normal = reqContent['normal'] as Record<string, Object> | undefined;
          if (normal) {
            result.title = (normal['title'] as string) ?? result.title;
            result.body = (normal['text'] as string) ?? result.body;
            result.additionalText = (normal['additionalText'] as string) ?? result.additionalText;
          }

          const longText = reqContent['longText'] as Record<string, Object> | undefined;
          if (longText) {
            result.title = (longText['title'] as string) ?? result.title;
            result.body = (longText['longText'] as string) ?? result.body;
            result.additionalText = (longText['briefText'] as string) ?? result.additionalText;
          }

          const multiline = reqContent['multiline'] as Record<string, Object> | undefined;
          if (multiline) {
            result.title = (multiline['title'] as string) ?? result.title;
            const lines = multiline['lines'] as string[];
            if (lines && lines.length > 0) {
              result.body = (result.body ? result.body + '\n' : '') + lines.join('\n');
            }
            result.additionalText = (multiline['briefText'] as string) ?? result.additionalText;
          }
        }
      }

      if (!result.title) {
        result.title = (info['title'] as string) ?? '';
      }
      if (!result.body) {
        result.body = (info['text'] as string) ??
          (info['body'] as string) ??
          '';
      }
      if (!result.additionalText) {
        result.additionalText = (info['additionalText'] as string) ??
          (info['subText'] as string) ??
          '';
      }

    } catch (e) {
      Logger.error('Error extracting notification content, dropping this notification', e);
      return null;
    }

    return result;
  }

  /**
   * 短信验证码精简：命中关键词且能提取到 4-8 位验证码时改写 extracted，
   * 返回是否改写。改写后历史记录与推送内容自然一致（均基于 extracted）。
   * 提取不到验证码时不改写，照常转发整条短信。
   */
  private trySimplifySmsCode(extracted: NotificationExtracted, appConfig: AppConfig): boolean {
    if (!appConfig.smsCodeOnlyEnabled || extracted.bundleName !== NotificationSubscriberExtAbility.SMS_BUNDLE) {
      return false;
    }
    const text = extracted.body.length > 0 ? extracted.body : extracted.title;
    if (text.length === 0) {
      return false;
    }
    // 关键词后 0-12 个非数字字符内的 4-8 位数字视为验证码（排除"10分钟"类干扰）；
    // 不做独立数字兜底——订单号/金额会被误精简，宁可漏精简不误伤
    const codePattern =
      /(?:验证码|校验码|动态码|识别码|确认码|验证代码|授权码|动态密码|security code|verification code|OTP)[^\d]{0,12}(\d{4,8})/i;
    const match = codePattern.exec(text);
    if (!match || match.length < 2) {
      return false;
    }
    const code = match[1];
    // 平台名：短信开头【xx】优先，其次应用名
    const bracketMatch = /^【([^】]{1,20})】/.exec(text);
    const platform = bracketMatch && bracketMatch.length >= 2 && bracketMatch[1].length > 0
      ? bracketMatch[1]
      : (extracted.appName.length > 0 ? extracted.appName : '短信');
    extracted.title = `${platform}验证码`;
    extracted.body = code;
    extracted.additionalText = '';
    return true;
  }

  /**
   * 服务器级关键词白名单：开关开启且填了关键词时，
   * 标题/内容/附加文本（拼接后小写比较）包含任一关键词才放行。
   * 开关关闭或关键词为空 → 不过滤。多个关键词用中英文逗号分隔。
   */
  private keywordHit(server: PushServer, title: string, body: string, additionalText: string): boolean {
    if (!server.keywordFilterEnabled) {
      return true;
    }
    const raw: string = server.keywordFilter.trim();
    if (raw.length === 0) {
      return true;
    }
    const segments: string[] = raw.split(/[,，]/);
    const haystack: string = `${title}\n${body}\n${additionalText}`.toLowerCase();
    for (let i = 0; i < segments.length; i++) {
      const kw: string = segments[i].trim().toLowerCase();
      if (kw.length > 0 && haystack.indexOf(kw) >= 0) {
        return true;
      }
    }
    return false;
  }

  private checkFilter(appConfig: AppConfig, bundleName: string, appName: string, learnedMap: Map<string, string>): FilterResult {
    const result = new FilterResult();

    if (bundleName === AppConstants.APP_BUNDLE_NAME) {
      result.filtered = true;
      result.reason = '过滤自身应用通知（防止循环）';
      return result;
    }

    // 包名优先：名称条目学习到的包名立即并入包名匹配集合（应用改名/切换语言后仍可命中）
    const effectiveBundles: string[] = [...appConfig.filteredBundles];
    for (let i = 0; i < appConfig.filteredAppNames.length; i++) {
      const learnedBundle = learnedMap.get(appConfig.filteredAppNames[i]);
      if (learnedBundle && !effectiveBundles.includes(learnedBundle)) {
        effectiveBundles.push(learnedBundle);
      }
    }

    // 名称命中且包名尚未学习/已变化时，标记学习（由调用方持久化）；与过滤判定相互独立
    if (appName && appConfig.filteredAppNames.includes(appName) && learnedMap.get(appName) !== bundleName) {
      result.learnName = appName;
    }

    const nameMatched = appName.length > 0 && appConfig.filteredAppNames.includes(appName);
    const hasEntries = effectiveBundles.length > 0 || appConfig.filteredAppNames.length > 0;

    if (appConfig.filterMode === FilterMode.WHITELIST) {
      if (hasEntries && !effectiveBundles.includes(bundleName) && !nameMatched) {
        result.filtered = true;
        result.reason = `应用 ${bundleName} 不在白名单中`;
      }
    } else if (appConfig.filterMode === FilterMode.BLACKLIST) {
      if (effectiveBundles.includes(bundleName)) {
        result.filtered = true;
        result.reason = `应用 ${bundleName} 在黑名单中`;
      } else if (nameMatched) {
        result.filtered = true;
        result.reason = `应用 ${appName} 在黑名单中（按应用名称匹配）`;
      }
    }

    return result;
  }

  private buildBody(extracted: NotificationExtracted, appConfig: AppConfig): string {
    let body = extracted.body;

    if (extracted.additionalText && appConfig.includeTitle) {
      body = `${body}\n${extracted.additionalText}`;
    }

    return body;
  }
}

class NotificationExtracted {
  bundleName: string = '';
  appName: string = '';
  title: string = '';
  body: string = '';
  additionalText: string = '';
  hashCode: string = '';
}

class FilterResult {
  filtered: boolean = false;
  reason: string = '';
  learnName: string = '';
}
