import { updateManager } from '@kit.AppGalleryKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from './Logger';

/**
 * 应用内升级检查（华为 AppGalleryKit「应用内升级」）。
 *
 * 只负责两件事：问 AGC 有没有新版本，有就弹官方升级弹窗。
 * 判定权完全在华为侧：本地不做任何版本号比对（checkAppUpdate 对普通应用
 * 也不返回远端版本号，只有「有/无」两种结果），弹窗内容与更新流程
 * （版本说明、下载入口）全部由官方弹窗承载。
 *
 * 一切失败都是静默的：断网、应用未通过应用市场分发、华为侧限流、
 * 前台时序问题……统统只记日志。更新提示属于「锦上添花」，
 * 绝不能因为它弹错误打扰用户，更不能阻塞启动。
 */
export class AppUpdateUtil {
  /** 进程内只查一次：onPageShow 每次回页都会触发，靠它挡住重复弹窗 */
  private static doneThisSession: boolean = false;

  /**
   * 检查新版本并在有更新时弹出官方升级弹窗。
   *
   * 必须在页面可见后调用（如 onPageShow）：checkAppUpdate / showUpdateDialog
   * 在应用不在前台时会抛 1009400004，aboutToAppear 可能早于 onForeground，不可用。
   */
  static async checkAndPrompt(context: common.UIAbilityContext): Promise<void> {
    if (AppUpdateUtil.doneThisSession) {
      return;
    }
    // 无论后续成败都置位：失败多在弱网/未上架场景，本进程内重试没有意义
    AppUpdateUtil.doneThisSession = true;
    let hasNewVersion: boolean = false;
    try {
      const result: updateManager.CheckUpdateResult = await updateManager.checkAppUpdate(context);
      hasNewVersion = result.updateAvailable === updateManager.UpdateAvailableCode.LATER_VERSION_EXIST;
      if (!hasNewVersion) {
        Logger.info('AppUpdate: 已是最新版本');
        return;
      }
      Logger.info('AppUpdate: 检测到新版本，弹出官方升级弹窗');
    } catch (e) {
      const err = e as BusinessError;
      // 网络错误/被限流(1009400006)/未上架等均为正常情况，静默跳过
      Logger.warn(`AppUpdate checkAppUpdate failed: code=${err.code} message=${err.message ?? ''}`);
      return;
    }

    try {
      await updateManager.showUpdateDialog(context);
    } catch (e) {
      const err = e as BusinessError;
      // 如 1009400004 前台时序问题：本次跳过，下次启动再试
      Logger.warn(`AppUpdate showUpdateDialog failed: code=${err.code} message=${err.message ?? ''}`);
    }
  }
}
