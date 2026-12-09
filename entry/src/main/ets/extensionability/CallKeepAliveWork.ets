import { WorkSchedulerExtensionAbility, workScheduler } from '@kit.BackgroundTasksKit';
import { CallForwardUtil } from '../utils/CallForwardUtil';
import { OfflineQueueManager } from '../utils/OfflineQueueManager';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { AppConfig } from '../models/AppConfig';
import { Logger } from '../utils/Logger';

/**
 * 保活延迟任务回调：进程被划掉后台后，系统按注册的周期（KeepAliveWorkUtil）
 * 拉起本扩展——进程随之复活。
 *
 * onWorkStart 只做两件轻量的事（回调上限 2 分钟，严禁重活）：
 * 1. initCallForward：读配置重注册来电监听（幂等），恢复来电提醒；
 * 2. flush 离线补发队列：趁进程活着把积压通知补出去（20s 预算）。
 *
 * 与通知订阅扩展同进程（module.json5 未设 process），静态状态共享。
 */
export default class CallKeepAliveWork extends WorkSchedulerExtensionAbility {
  onWorkStart(work: workScheduler.WorkInfo): void {
    // 运行日志：先初始化文件路径（幂等），再异步同步开关；
    // 不阻塞 flush 主流程，开关就绪前的少数日志仅走 hilog
    Logger.initFile(this.context);
    PreferencesUtil.refreshStore(this.context)
      .then((): Promise<AppConfig> => PreferencesUtil.getAppConfig(this.context))
      .then((config: AppConfig): void => {
        Logger.setFileEnabled(config.logEnabled);
      })
      .catch((e: Error): void => {
        Logger.warn('Keep-alive: sync log switch failed', e.message);
      });
    Logger.info(`Keep-alive work triggered, workId=${work.workId}`);
    // workId=1002：熄屏转发失败后的一次性网络条件补发任务（KeepAliveWorkUtil.scheduleRetryOnce），
    // 只 flush 离线队列，不做来电重注册。
    if (work.workId === 1002) {
      OfflineQueueManager.flush(this.context).catch((e: Error): void => {
        Logger.error('Retry-once: offline queue flush failed', e.message);
      });
      return;
    }
    // workId=1001：无条件每小时保活任务（KeepAliveWorkUtil.ensureScheduled 注册，
    // 与来电提醒开关解耦）：补发离线积压 + 恢复来电提醒（若开启）。
    CallForwardUtil.initCallForward(this.context).catch((e: Error): void => {
      Logger.error('Keep-alive: call forward re-init failed', e.message);
    });
    OfflineQueueManager.flush(this.context).catch((e: Error): void => {
      Logger.error('Keep-alive: offline queue flush failed', e.message);
    });
  }

  onWorkStop(work: workScheduler.WorkInfo): void {
    Logger.info(`Keep-alive work stopped, workId=${work.workId}`);
  }
}
