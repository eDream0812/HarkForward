import { observer } from '@kit.TelephonyKit';
import { call } from '@kit.TelephonyKit';
import { common } from '@kit.AbilityKit';
import { AppConfig } from '../models/AppConfig';
import { CallEventType, ForwardRule, RuleType } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { BarkMessageParams } from '../models/BarkMessageParams';
import { NotificationRecord } from '../models/NotificationRecord';
import { BarkSender, BarkSendResult } from './BarkSender';
import { ForwardRuleInput, ForwardRuleMatchResult, ForwardRuleMatcher, ForwardRuleTarget } from './ForwardRuleMatcher';
import { MessageTemplate, RenderedMessage, TemplateContext } from './MessageTemplate';
import { PreferencesUtil } from './PreferencesUtil';
import { KeepAliveWorkUtil } from './KeepAliveWorkUtil';
import { NotificationHistoryManager } from './NotificationHistoryManager';
import { Logger } from './Logger';
import { callEventLabel } from './Labels';
import { RecordStatus } from './Constants';

class CallSessionState {
  ringing: boolean = false;
  answered: boolean = false;
  outgoing: boolean = false;
}

export class CallForwardUtil {
  private static callStateCallback: Callback<observer.CallStateInfo> | null = null;
  private static cCallStateCallback: Callback<observer.CCallStateInfo> | null = null;
  private static readonly EVENT_DEBOUNCE_MS: number = 1200;
  private static lastEventTimes: Map<string, number> = new Map<string, number>();
  private static sessions: Map<string, CallSessionState> = new Map<string, CallSessionState>();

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
    CallForwardUtil.lastEventTimes.clear();
    CallForwardUtil.sessions.clear();
    // 保活任务与来电提醒解耦，关闭规则时不停保活。
  }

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

  private static getSession(number: string): CallSessionState {
    const key: string = number.length > 0 ? number : '__unknown__';
    let state = CallForwardUtil.sessions.get(key);
    if (!state) {
      state = new CallSessionState();
      CallForwardUtil.sessions.set(key, state);
    }
    return state;
  }

  private static resetSession(number: string): void {
    const key: string = number.length > 0 ? number : '__unknown__';
    CallForwardUtil.sessions.delete(key);
  }

  private static checkEventDebounce(eventType: string, number: string): boolean {
    const key: string = `${eventType}|${number}`;
    const now: number = Date.now();
    const last: number = CallForwardUtil.lastEventTimes.get(key) ?? 0;
    if (now - last < CallForwardUtil.EVENT_DEBOUNCE_MS) {
      return false;
    }
    CallForwardUtil.lastEventTimes.set(key, now);
    return true;
  }

  private static async onCallStateChanged(data: observer.CallStateInfo, context: common.Context): Promise<void> {
    const number: string = data.number ?? '';
    if (data.state === call.CallState.CALL_STATE_RINGING) {
      const session = CallForwardUtil.getSession(number);
      session.ringing = true;
      await CallForwardUtil.emitCallEvent(context, CallEventType.INCOMING, number);
      return;
    }
    if (data.state === call.CallState.CALL_STATE_ANSWERED) {
      const session = CallForwardUtil.getSession(number);
      session.answered = true;
      await CallForwardUtil.emitCallEvent(context, CallEventType.ANSWERED, number);
      return;
    }
    if (data.state === call.CallState.CALL_STATE_OFFHOOK) {
      const session = CallForwardUtil.getSession(number);
      if (session.ringing && !session.answered) {
        session.answered = true;
        await CallForwardUtil.emitCallEvent(context, CallEventType.ANSWERED, number);
      } else {
        session.outgoing = true;
        await CallForwardUtil.emitCallEvent(context, CallEventType.OUTGOING, number);
      }
      return;
    }
    if (data.state === call.CallState.CALL_STATE_IDLE) {
      const session = CallForwardUtil.getSession(number);
      if (session.ringing && !session.answered) {
        await CallForwardUtil.emitCallEvent(context, CallEventType.MISSED, number);
      } else if (session.ringing || session.outgoing || session.answered) {
        await CallForwardUtil.emitCallEvent(context, CallEventType.HANGUP, number);
      }
      CallForwardUtil.resetSession(number);
    }
  }

  private static async onCCallStateChanged(data: observer.CCallStateInfo, context: common.Context): Promise<void> {
    const number: string = data.teleNumber ?? '';
    if (data.state === call.CCallState.CCALL_STATE_INCOMING
      || data.state === call.CCallState.CCALL_STATE_WAITING) {
      const session = CallForwardUtil.getSession(number);
      session.ringing = true;
      await CallForwardUtil.emitCallEvent(context, CallEventType.INCOMING, number);
      return;
    }
    if (data.state === call.CCallState.CCALL_STATE_DIALING
      || data.state === call.CCallState.CCALL_STATE_ALERTING) {
      const session = CallForwardUtil.getSession(number);
      session.outgoing = true;
      await CallForwardUtil.emitCallEvent(context, CallEventType.OUTGOING, number);
      return;
    }
    if (data.state === call.CCallState.CCALL_STATE_ANSWERED
      || data.state === call.CCallState.CCALL_STATE_ACTIVE) {
      const session = CallForwardUtil.getSession(number);
      session.answered = true;
      await CallForwardUtil.emitCallEvent(context, CallEventType.ANSWERED, number);
      return;
    }
    if (data.state === call.CCallState.CCALL_STATE_DISCONNECTING
      || data.state === call.CCallState.CCALL_STATE_DISCONNECTED
      || data.state === call.CCallState.CCALL_STATE_IDLE) {
      const session = CallForwardUtil.getSession(number);
      if (session.ringing && !session.answered) {
        await CallForwardUtil.emitCallEvent(context, CallEventType.MISSED, number);
      } else if (session.ringing || session.outgoing || session.answered) {
        await CallForwardUtil.emitCallEvent(context, CallEventType.HANGUP, number);
      }
      CallForwardUtil.resetSession(number);
    }
  }

  private static eventTitle(eventType: string): string {
    if (eventType === CallEventType.OUTGOING) {
      return '去电提醒';
    }
    if (eventType === CallEventType.ANSWERED) {
      return '通话接通';
    }
    if (eventType === CallEventType.HANGUP) {
      return '通话结束';
    }
    if (eventType === CallEventType.MISSED) {
      return '未接来电';
    }
    return '来电提醒';
  }

  private static eventBody(eventType: string, phoneNumber: string): string {
    const numberText: string = phoneNumber.length > 0 ? phoneNumber : '未知号码';
    if (eventType === CallEventType.OUTGOING) {
      return phoneNumber.length > 0 ? `正在呼叫 ${phoneNumber}` : '正在拨出电话';
    }
    if (eventType === CallEventType.ANSWERED) {
      return `${numberText} 的通话已接通`;
    }
    if (eventType === CallEventType.HANGUP) {
      return `${numberText} 的通话已结束`;
    }
    if (eventType === CallEventType.MISSED) {
      return `${numberText} 的来电未接`;
    }
    return phoneNumber.length > 0 ? `${phoneNumber} 正在来电` : '您的设备正在响铃';
  }

  private static async emitCallEvent(context: common.Context, eventType: string, phoneNumber: string): Promise<void> {
    if (!CallForwardUtil.checkEventDebounce(eventType, phoneNumber)) {
      return;
    }
    await CallForwardUtil.sendCallAlert(context, eventType, phoneNumber);
  }

  private static async sendCallAlert(context: common.Context, eventType: string, phoneNumber: string): Promise<void> {
    try {
      const title: string = CallForwardUtil.eventTitle(eventType);
      const body: string = CallForwardUtil.eventBody(eventType, phoneNumber);
      const servers = await PreferencesUtil.getPushServers(context);
      const enabledServers: PushServer[] = [];
      for (let i = 0; i < servers.length; i++) {
        if (servers[i].isUsable()) {
          enabledServers.push(servers[i]);
        }
      }
      if (enabledServers.length === 0) {
        return;
      }

      const appConfig: AppConfig = await PreferencesUtil.getAppConfig(context);
      const record = new NotificationRecord();
      record.ruleType = RuleType.CALL;
      record.appName = '通话';
      record.title = title;
      record.body = body;
      record.receiveTime = Date.now();
      if (appConfig.saveHistory) {
        await NotificationHistoryManager.load(context);
      }

      const rules: ForwardRule[] = await PreferencesUtil.getForwardRules(context);
      const input = new ForwardRuleInput();
      input.appName = '通话';
      input.title = title;
      input.body = body;
      input.caller = phoneNumber;
      input.callType = eventType;
      const matchResult: ForwardRuleMatchResult =
        ForwardRuleMatcher.match(rules, input, enabledServers, RuleType.CALL);
      if (!matchResult.matched) {
        record.status = RecordStatus.FILTERED;
        record.isFiltered = true;
        record.filterReason = matchResult.reason;
        if (appConfig.saveHistory) {
          await NotificationHistoryManager.addRecord(record, appConfig.maxHistoryCount, context);
        }
        Logger.info(`Call not forwarded: ${matchResult.reason}, type=${eventType}`);
        return;
      }

      record.status = RecordStatus.PENDING;
      if (appConfig.saveHistory) {
        await NotificationHistoryManager.addRecord(record, appConfig.maxHistoryCount, context);
      }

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
        templateContext.appName = '通话';
        templateContext.title = title;
        templateContext.body = body;
        templateContext.caller = phoneNumber;
        templateContext.callType = callEventLabel(eventType);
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
          title,
          body
        );
        sendTasks.push(BarkSender.send(
          server, rendered.title, rendered.body, '通话', true, !rendered.titleCustom,
          templateContext.verificationCode,
          server.isBark()
            ? BarkMessageParams.fromServer(server, templateContext, rendered.body)
            : null
        ));
      }

      const sendResults: BarkSendResult[] = await Promise.all(sendTasks);
      let successCount: number = 0;
      let lastError: string = '';
      let firstResponse: string = '';
      for (let i = 0; i < sendResults.length; i++) {
        if (sendResults[i].success) {
          successCount++;
          if (firstResponse.length === 0) {
            firstResponse = sendResults[i].responseBody;
          }
          Logger.info(`Call event ${eventType} pushed to ${targetServers[i].name}`);
        } else {
          lastError = sendResults[i].message;
          Logger.warn(`Call event ${eventType} failed for ${targetServers[i].name}: ${sendResults[i].message}`);
        }
      }
      if (appConfig.saveHistory) {
        if (successCount > 0) {
          await NotificationHistoryManager.updateRecord(
            record.id,
            RecordStatus.SUCCESS,
            `已转发到 ${successCount} 个服务器`,
            firstResponse,
            context
          );
        } else {
          await NotificationHistoryManager.updateRecord(
            record.id,
            RecordStatus.FAILED,
            lastError || '通话提醒发送失败',
            '',
            context
          );
        }
      }
    } catch (e) {
      Logger.error('Call alert send failed', e);
    }
  }
}
