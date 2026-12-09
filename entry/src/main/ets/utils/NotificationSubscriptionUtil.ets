import { common } from '@kit.AbilityKit';
import { notificationExtensionSubscription } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppConfig } from '../models/AppConfig';
import { PushServer } from '../models/PushServer';
import { PreferencesUtil } from './PreferencesUtil';
import { Logger } from './Logger';

/**
 * 通知转发订阅自愈。
 *
 * 根因：系统在应用更新（安装新版本）后会清除 notificationExtensionSubscription
 * 订阅绑定（ACL 授权保留），此前应用不自愈——更新后所有通知不转发、不进历史，
 * 直到用户手动重开「开始转发」。
 *
 * 自愈策略：手动开/停转发时把意图持久化到 AppConfig.forwardingEnabled；
 * 应用启动/回前台时（EntryAbility 挂钩）调用 ensureSubscribed：
 * 意图为开但系统订阅已被清 → 自动重新 subscribe。
 * 幂等：订阅健在时为空操作（顺带完成存量用户的意图迁移）。
 * 任何不满足条件的情况只打日志静默跳过，绝不弹窗、绝不打断启动。
 */
export class NotificationSubscriptionUtil {

  /** 订阅地址类型固定为系统虚拟蓝牙 MAC（subscribe 路由键，来自 getPairedDevices） */
  private static buildSubscriptionInfos(addr: string): notificationExtensionSubscription.NotificationExtensionSubscriptionInfo[] {
    const infos: notificationExtensionSubscription.NotificationExtensionSubscriptionInfo[] = [
      {
        addr: addr,
        type: notificationExtensionSubscription.SubscribeType.BLUETOOTH
      }
    ];
    return infos;
  }

  /**
   * 启动/回前台自愈入口（幂等）。
   * 检查顺序：系统订阅（含意图迁移）→ 转发意图 → 蓝牙地址 → ACL → 服务器 → 重订阅。
   */
  static async ensureSubscribed(context: common.Context): Promise<void> {
    const appConfig: AppConfig = await PreferencesUtil.getAppConfig(context);

    // ===== 系统订阅现状（迁移机会也在这里判断）=====
    let subscribed: boolean = false;
    try {
      const infos: notificationExtensionSubscription.NotificationExtensionSubscriptionInfo[] =
        await notificationExtensionSubscription.getSubscribeInfo();
      subscribed = infos.length > 0;
    } catch (e) {
      const err = e as BusinessError;
      Logger.warn(`Self-heal: query subscribe info failed (${err.code}), skip`, err.message);
      return;
    }

    if (subscribed) {
      // 存量用户意图迁移：系统订阅还在但意图未记录（forwardingEnabled 字段新增前开启的）
      if (!appConfig.forwardingEnabled) {
        appConfig.forwardingEnabled = true;
        await PreferencesUtil.saveAppConfig(appConfig, context);
        Logger.info('Forwarding intent migrated from live subscription');
      }
      return;
    }

    // ===== 订阅已被清：意图为开才自愈 =====
    if (!appConfig.forwardingEnabled) {
      return;
    }
    if (!appConfig.btAddress || appConfig.btAddress.length === 0) {
      Logger.warn('Self-heal: no bluetooth address, skip re-subscribe');
      return;
    }

    let granted: boolean = false;
    try {
      granted = await notificationExtensionSubscription.isUserGranted();
    } catch (e) {
      const err = e as BusinessError;
      Logger.warn(`Self-heal: query ACL grant failed (${err.code}), skip`, err.message);
      return;
    }
    if (!granted) {
      // ACL 被收回：需要用户到系统设置重新授权，代码无法自愈
      Logger.warn('Self-heal: ACL lost, manual re-auth required');
      return;
    }

    // 服务器有效性：与扩展进程实际转发标准一致（PushServer.isUsable()）
    const servers: PushServer[] = await PreferencesUtil.getPushServers(context);
    let usable: boolean = false;
    for (let i = 0; i < servers.length; i++) {
      if (servers[i].isUsable()) {
        usable = true;
        break;
      }
    }
    if (!usable) {
      Logger.warn('Self-heal: no usable servers, skip re-subscribe');
      return;
    }

    try {
      await notificationExtensionSubscription.subscribe(
        NotificationSubscriptionUtil.buildSubscriptionInfos(appConfig.btAddress));
      Logger.info('Forwarding subscription auto-restored');
    } catch (e) {
      const err = e as BusinessError;
      Logger.warn(`Self-heal: re-subscribe failed: ${err.code} - ${err.message}`);
    }
  }
}
