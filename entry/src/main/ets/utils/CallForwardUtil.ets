import { observer } from '@kit.TelephonyKit';
import { call } from '@kit.TelephonyKit';
import { common } from '@kit.AbilityKit';
import { AppConfig } from '../models/AppConfig';
import { ForwardRule, RuleType } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { BarkSender, BarkSendResult } from './BarkSender';
import { ForwardRuleInput, ForwardRuleMatchResult, ForwardRuleMatcher, ForwardRuleTarget } from './ForwardRuleMatcher';
import { MessageTemplate, RenderedMessage, TemplateContext } from './MessageTemplate';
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
   *
   * 是否存在启用中的通话规则由 initCallForward 决定；这里只负责建立订阅。
   * 存在通话规则时优先使用带号码订阅，权限/ACL 不满足时降级到基础监听。
   */
  static async startCallForward(context: common.Context): Promise<void> {
    if (CallForwardUtil.callStateCallback !== null || CallForwardUtil.cCallStateCallback !== null) {
      Logger.info('Call forward already active');
      return;
    }
    CallForwardUtil.cCallStateCallback = (data: observer.CCallStateInfo): void => {
      CallForwardUtil.onCCallStateChanged(data, context).catch((e: Error): void => {
        Logger.error('Call state handling failed', e);
      });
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
    CallForwardUtil.callStateCallback = (data: observer.CallStateInfo): void => {
      CallForwardUtil.onCallStateChanged(data, context).catch((e: Error): void => {
        Logger.error('Call state handling failed', e);
      });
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
    // 不取消保活任务（离线积压补发依赖它，与来电规则无关）。
  }

  /** 按当前规则重新决策是否监听来电（规则增删改后调用） */
  static async initCallForward(context: common.Context): Promise<void> {
    const rules: ForwardRule[] = await PreferencesUtil.getForwardRules(context);
    let hasCallRule: boolean = false;
    for (let i = 0; i < rules.length; i++) {
      if (rules[i].enabled && rules[i].ruleType === RuleType.CALL) {
        hasCallRule = true;
        break;
      }
    }
    if (hasCallRule) {
      await CallForwardUtil.startCallForward(context);
    } else {
      CallForwardUtil.stopCallForward();
    }
  }

  private static async onCallStateChanged(data: observer.CallStateInfo, context: common.Context): Promise<void> {
    if (data.state !== call.CallState.CALL_STATE_RINGING) {
      return;
    }
    if (!CallForwardUtil.checkDebounce()) {
      return;
    }
    Logger.info('Incoming call detected (RINGING), forwarding alert');
    await CallForwardUtil.sendCallAlert(context, '');
  }

  /** 增强订阅回调：INCOMING 来电响铃 / WAITING 通话中等待来电 */
  private static async onCCallStateChanged(data: observer.CCallStateInfo, context: common.Context): Promise<void> {
    if (data.state !== call.CCallState.CCALL_STATE_INCOMING
      && data.state !== call.CCallState.CCALL_STATE_WAITING) {
      return;
    }
    if (!CallForwardUtil.checkDebounce()) {
      return;
    }
    Logger.info('Incoming call detected (CCallState), forwarding alert');
    await CallForwardUtil.sendCallAlert(context, data.teleNumber);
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

      const rules: ForwardRule[] = await PreferencesUtil.getForwardRules(context);
      const input = new ForwardRuleInput();
      input.appName = '来电提醒';
      input.title = '来电提醒';
      input.body = body;
      input.caller = phoneNumber;
      const matchResult: ForwardRuleMatchResult =
        ForwardRuleMatcher.match(rules, input, enabledServers, RuleType.CALL);
      if (!matchResult.matched) {
        Logger.info(`Call not forwarded: ${matchResult.reason}`);
        return;
      }

      const appConfig: AppConfig = await PreferencesUtil.getAppConfig(context);
      const sendTasks: Promise<BarkSendResult>[] = [];
      const targetServers: PushServer[] = [];
      for (let i = 0; i < enabledServers.length; i++) {
        const server: PushServer = enabledServers[i];
        if (matchResult.targetServerIds.indexOf(server.id) < 0) {
          continue;
        }
        targetServers.push(server);
        const target: ForwardRuleTarget | undefined =
          matchResult.targets.find((t: ForwardRuleTarget): boolean => t.serverId === server.id);
        const templateContext = new TemplateContext();
        templateContext.appName = '来电提醒';
        templateContext.title = '来电提醒';
        templateContext.body = body;
        templateContext.caller = phoneNumber;
        templateContext.ruleName = target ? target.ruleName : (matchResult.matchedRuleNames[0] ?? '');
        templateContext.receiveTime = Date.now();
        const rendered: RenderedMessage = MessageTemplate.resolve(
          appConfig.titleTemplate,
          appConfig.bodyTemplate,
          server.titleTemplate,
          server.bodyTemplate,
          target ? target.titleTemplate : '',
          target ? target.bodyTemplate : '',
          templateContext,
          '来电提醒',
          body
        );
        sendTasks.push(BarkSender.send(
          server, rendered.title, rendered.body, '来电提醒', true, !rendered.titleCustom
        ));
      }

      const sendResults: BarkSendResult[] = await Promise.all(sendTasks);
      for (let i = 0; i < sendResults.length; i++) {
        if (sendResults[i].success) {
          Logger.info(`Call alert pushed to ${targetServers[i].name}`);
        } else {
          Logger.warn(`Call alert failed for ${targetServers[i].name}: ${sendResults[i].message}`);
        }
      }
    } catch (e) {
      Logger.error('Call alert send failed', e);
    }
  }
}
