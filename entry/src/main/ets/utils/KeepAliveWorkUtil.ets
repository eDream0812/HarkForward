import { workScheduler } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppConstants } from './Constants';
import { Logger } from './Logger';

/**
 * 延迟任务（workScheduler）调度管理——周期性自激活的唯一入口。
 *
 * 目的：无条件每小时自激活。系统按 repeatCycleTime 周期拉起
 * CallKeepAliveWork（WorkSchedulerExtensionAbility），进程随之复活：
 * 补发离线积压 + 恢复来电提醒（若开启），与来电提醒开关解耦——
 * 关闭来电提醒只停来电订阅，不再取消保活任务。
 *
 * 注册入口（均幂等）：应用冷启动（EntryAbility.onCreate）、
 * 通知扩展被拉起（NotificationSubscriberExtAbility）、来电提醒开启。
 *
 * 幂等策略：schedule 先 stopWork(needCancel=true) 清旧注册再 startWork；
 * ensureScheduled 先查已注册状态再决定是否 schedule，避免频繁
 * stop+start 重置 1 小时周期计时。
 *
 * 注意：repeatCycleTime 是期望周期而非硬保证——系统按电量/休眠/使用习惯
 * 智能调度，可能延迟或合并执行（夜间深度休眠更明显）。
 */
export class KeepAliveWorkUtil {
  private static readonly WORK_ID: number = 1001;
  private static readonly REPEAT_INTERVAL_MS: number = 60 * 60 * 1000;
  /** 熄屏转发失败后的一次性网络条件补发任务 ID（与保活任务共用 CallKeepAliveWork，按 workId 分流） */
  private static readonly RETRY_WORK_ID: number = 1002;

  /** 注册每小时重复的保活任务（幂等）。 */
  static schedule(): void {
    const work: workScheduler.WorkInfo = {
      workId: KeepAliveWorkUtil.WORK_ID,
      bundleName: AppConstants.APP_BUNDLE_NAME,
      abilityName: 'CallKeepAliveWork',
      isRepeat: true,
      repeatCycleTime: KeepAliveWorkUtil.REPEAT_INTERVAL_MS,
      isPersisted: true
    };
    try {
      workScheduler.stopWork(work, true);
    } catch (e) {
      // 旧任务不存在属正常情况，忽略
    }
    try {
      workScheduler.startWork(work);
      Logger.info('Keep-alive work scheduled (hourly)');
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`Keep-alive work schedule failed: code=${err.code}, message=${err.message}`);
    }
  }

  /**
   * 确保每小时保活任务已注册（无条件语义，幂等）。
   * 先查已注册状态：已注册则跳过，避免 stop+start 重置 1 小时周期计时
   * （通知扩展每条通知都会调用，无检查会导致周期永远走不满）。
   * getWorkStatus 未注册时抛错——异常一律视为未注册，走 schedule() 兜底。
   */
  static async ensureScheduled(): Promise<void> {
    try {
      await workScheduler.getWorkStatus(KeepAliveWorkUtil.WORK_ID);
      return;
    } catch (e) {
      // 未注册（或其他异常）：注册兜底
    }
    KeepAliveWorkUtil.schedule();
  }

  /**
   * 熄屏转发失败后调度一次性网络条件补发任务（幂等：重复调用刷新注册）。
   *
   * 熄屏时系统冻结后台网络导致 2300028 超时，通知扩展把积压转入离线队列后
   * 调用本方法：延迟任务执行期间系统保证网络可访问，网络条件满足时
   * （含息屏下恢复、亮屏解锁）系统自动拉起 CallKeepAliveWork 补发，
   * 不再被动等下一条通知/回前台。队列清空后 cancelRetryOnce 清理。
   */
  static scheduleRetryOnce(): void {
    const work: workScheduler.WorkInfo = {
      workId: KeepAliveWorkUtil.RETRY_WORK_ID,
      bundleName: AppConstants.APP_BUNDLE_NAME,
      abilityName: 'CallKeepAliveWork',
      isRepeat: false,
      networkType: workScheduler.NetworkType.NETWORK_TYPE_ANY,
      isPersisted: true
    };
    try {
      workScheduler.stopWork(work, true);
    } catch (e) {
      // 旧任务不存在属正常情况，忽略
    }
    try {
      workScheduler.startWork(work);
      Logger.info('Retry-once work scheduled (network-conditioned)');
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`Retry-once work schedule failed: code=${err.code}, message=${err.message}`);
    }
  }

  /** 离线队列清空后取消待执行的一次性补发任务（幂等）。 */
  static cancelRetryOnce(): void {
    const work: workScheduler.WorkInfo = {
      workId: KeepAliveWorkUtil.RETRY_WORK_ID,
      bundleName: AppConstants.APP_BUNDLE_NAME,
      abilityName: 'CallKeepAliveWork'
    };
    try {
      workScheduler.stopWork(work, true);
      Logger.info('Retry-once work cancelled');
    } catch (e) {
      // 未注册属正常情况，忽略
    }
  }
}
