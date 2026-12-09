import { observer } from '@kit.TelephonyKit';
import { call } from '@kit.TelephonyKit';
import { common } from '@kit.AbilityKit';
import { AppConfig } from '../models/AppConfig';
import { PushServer } from '../models/PushServer';
import { BarkSender, BarkSendResult } from './BarkSender';
import { PreferencesUtil } from './PreferencesUtil';
import { KeepAliveWorkUtil } from './KeepAliveWorkUtil';
import { Logger } from './Logger';

export class CallForwardUtil {
  private static callStateCallback: Callback<observer.CallStateInfo> | null = null;
  private static cCallStateCallback: Callback<observer.CCallStateInfo> | null = null;
  private static readonly DEBOUNCE_MS: number = 5000;
  private static lastCallForwardTime: number = 0;

  /**
   * 注册来电状态监听。幂等：任一订阅已注册时为空操作，可在扩展/前台等路径反复调用。
   * context 接受任意 common.Context（扩展上下文不是 UIAbilityContext）。
   *
   * 订阅模式在注册时决定：开关开启 → onCCallStateChange（带号码，
   * 需 MANAGE_CALL_FOR_DEVICES，ACL 未批时抛 201 自动降级）；否则基础 callStateChange。
   */
  static async startCallForward(context: common.Context): Promise<void> {
    if (CallForwardUtil.callStateCallback !== null || CallForwardUtil.cCallStateCallback !== null) {
      Logger.info('Call forward already active');
      return;
    }
    if (await CallForwardUtil.canUseCallNumber(context)) {
      CallForwardUtil.cCallStateCallback = (data: observer.CCallStateInfo): void => {
        CallForwardUtil.onCCallStateChanged(data, context);
      };
      try {
        observer.onCCallStateChange(CallForwardUtil.cCallStateCallback);
        KeepAliveWorkUtil.ensureScheduled().catch((e: Error): void => {
          Logger.warn('Keep-alive ensure failed', e.message);
        });
        Logger.info('Call forward subscription started (with number)');
        return;
      } catch (e) {
        // 201 权限未授予（ACL 未批）或低版本设备不支持 → 降级到基础订阅，不是错误
        CallForwardUtil.cCallStateCallback = null;
        Logger.warn('onCCallStateChange unavailable, fallback to basic call listener', e);
      }
    }
    CallForwardUtil.callStateCallback = (data: observer.CallStateInfo): void => {
      CallForwardUtil.onCallStateChanged(data, context);
    };
    try {
      observer.on('callStateChange', CallForwardUtil.callStateCallback);
      KeepAliveWorkUtil.ensureScheduled().catch((e: Error): void => {
        Logger.warn('Keep-alive ensure failed', e.message);
      });
      Logger.info('Call forward subscription started');
    } catch (e) {
      Logger.error('Failed to start call forward subscription', e);
      CallForwardUtil.callStateCallback = null;
    }
  }

  /** 带号码订阅的资格：开关开启（读缓存，扩展进程可用） */
  private static async canUseCallNumber(context: common.Context): Promise<boolean> {
    try {
      const appConfig = await PreferencesUtil.getAppConfig(context);
      return appConfig.callNumberEnabled;
    } catch (e) {
      Logger.warn('Call number eligibility check failed, use basic listener', e);
      return false;
    }
  }

  static stopCallForward(): void {
    if (CallForwardUtil.cCallStateCallback !== null) {
      try {
        observer.offCCallStateChange(CallForwardUtil.cCallStateCallback);
      } catch (e) {
        Logger.error('Failed to stop call number subscription', e);
      }
      CallForwardUtil.cCallStateCallback = null;
      Logger.info('Call number subscription stopped');
    }
    if (CallForwardUtil.callStateCallback !== null) {
      try {
        observer.off('callStateChange', CallForwardUtil.callStateCallback);
      } catch (e) {
        Logger.error('Failed to stop call forward subscription', e);
      }
      CallForwardUtil.callStateCallback = null;
      Logger.info('Call forward subscription stopped');
    }
    // 无条件每小时保活与来电提醒解耦：关闭来电提醒只停订阅，
    // 不取消保活任务（离线积压补发依赖它，与来电提醒开关无关）。
  }

  static async initCallForward(context: common.Context): Promise<void> {
    const appConfig = await PreferencesUtil.getAppConfig(context);
    if (appConfig.callForwardEnabled) {
      await CallForwardUtil.startCallForward(context);
    } else {
      CallForwardUtil.stopCallForward();
    }
  }

  private static onCallStateChanged(data: observer.CallStateInfo, context: common.Context): void {
    if (data.state !== call.CallState.CALL_STATE_RINGING) {
      return;
    }
    if (!CallForwardUtil.checkDebounce()) {
      return;
    }
    Logger.info('Incoming call detected (RINGING), forwarding alert');
    CallForwardUtil.sendCallAlert(context, '');
  }

  /** 增强订阅回调：INCOMING 来电响铃 / WAITING 通话中等待来电 */
  private static onCCallStateChanged(data: observer.CCallStateInfo, context: common.Context): void {
    if (data.state !== call.CCallState.CCALL_STATE_INCOMING
      && data.state !== call.CCallState.CCALL_STATE_WAITING) {
      return;
    }
    if (!CallForwardUtil.checkDebounce()) {
      return;
    }
    Logger.info('Incoming call detected (CCallState), forwarding alert');
    CallForwardUtil.sendCallAlert(context, data.teleNumber);
  }

  private static checkDebounce(): boolean {
    const now = Date.now();
    if (now - CallForwardUtil.lastCallForwardTime < CallForwardUtil.DEBOUNCE_MS) {
      Logger.info('Call forward debounced, skipping');
      return false;
    }
    CallForwardUtil.lastCallForwardTime = now;
    return true;
  }

  private static async sendCallAlert(context: common.Context, phoneNumber: string): Promise<void> {
    try {
      const body: string = phoneNumber.length > 0 ? `${phoneNumber} 正在来电` : '您的设备正在响铃';
      const appConfig = await PreferencesUtil.getAppConfig(context);
      const servers = await PreferencesUtil.getPushServers(context);
      const enabledServers: PushServer[] = [];
      for (let i = 0; i < servers.length; i++) {
        if (servers[i].isUsable()) {
          enabledServers.push(servers[i]);
        }
      }
      if (enabledServers.length === 0) {
        Logger.warn('Call forward: no enabled valid servers');
        return;
      }
      // 并行发送：来电提醒时效性强，总耗时收敛为最慢单渠道耗时
      const sendTasks: Promise<BarkSendResult>[] = [];
      for (let i = 0; i < enabledServers.length; i++) {
        sendTasks.push(BarkSender.send(
          enabledServers[i], appConfig,
          '来电提醒', body, '来电提醒',
          true
        ));
      }
      const sendResults: BarkSendResult[] = await Promise.all(sendTasks);
      for (let i = 0; i < sendResults.length; i++) {
        if (sendResults[i].success) {
          Logger.info(`Call alert pushed to ${enabledServers[i].name}`);
        } else {
          Logger.warn(`Call alert failed for ${enabledServers[i].name}: ${sendResults[i].message}`);
        }
      }
    } catch (e) {
      Logger.error('Call alert send failed', e);
    }
  }
}
