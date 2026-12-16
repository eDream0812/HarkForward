import { runningLock } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { PushServer } from '../models/PushServer';
import { BarkMessageParams } from '../models/BarkMessageParams';
import { Logger } from './Logger';
import { BarkEncrypt } from './BarkEncrypt';
import { NetworkGate } from './NetworkGate';
import { HttpUtil } from './HttpUtil';
import { AppConstants } from './Constants';
import { DingTalkSender } from './DingTalkSender';
import { FeishuSender } from './FeishuSender';
import { GgsuperSender } from './GgsuperSender';
import { WecomSender } from './WecomSender';
import { WebhookSender } from './WebhookSender';
import { TemplateContext } from './MessageTemplate';

import { Diagnostics, DiagnosticsInput } from './Diagnostics';
import { NetReadiness } from './NetworkGate';

export interface BarkSendResult {
  success: boolean;
  message: string;
  responseCode: number;
  responseBody: string;
  errorCode: number;
  /**
   * 是否因「网络不可用」失败（DNS 解析失败 2300006 等）。
   * 为 true 时调用方应把该记录转入离线补发队列，等下次有网时重发，
   * 而不是继续重试——熄屏无网期间再多重试都是空烧。
   */
  offlineEligible: boolean;
}

/**
 * 渠道业务成功码规则。
 *
 * @param field 响应体里承载业务码的字段名
 * @param successValue 成功时的取值（统一按字符串比较，兼容 "80000000" 这类字符串码）
 * @param required 响应体缺少该字段时是否判失败
 */
interface BizCodeRule {
  field: string;
  successValue: string;
  required: boolean;
}

export class BarkSender {
  /**
   * DNS / 网络未就绪类错误：解析不到域名，说明设备侧网络尚未可用。
   * 熄屏场景下重试再多也无用，最多试 2 次即转离线队列。
   */
  private static readonly DNS_CODES: number[] = [2300006];
  /** 连接失败 / 超时 / 收发失败类错误：多为瞬时抖动，值得重试 */
  private static readonly CONN_CODES: number[] = [2300007, 2300028, 2300052, 2300055, 2300056];
  /** DNS 类最多尝试次数 */
  private static readonly DNS_MAX_ATTEMPTS: number = 2;
  /** 连接类最多尝试次数（含首发），退避 [0,1500,3000] */
  private static readonly CONN_MAX_ATTEMPTS: number = 3;
  private static readonly BACKOFF_MS: number[] = [0, 1500, 3000];

  /** 最近一次网络就绪快照，供 doPost 拼装诊断信息（单进程串行使用） */
  private static lastReadiness: NetReadiness | null = null;
  /** 最近一次尝试序号，供诊断信息使用 */
  private static lastAttempt: number = 1;

  /**
   * 是否为传输层错误（HarmonyOS HTTP 错误码 2300000 段）。
   *
   * 该段包含 DNS、连接、超时、收发失败——都跟「设备网络状态」有关，
   * 值得留到网络恢复后再发；而服务器返回的 4xx/5xx、渠道配额码不属于此类，
   * 重发只会白烧配额。调用方（离线队列）据此决定是否保留待重试项。
   */
  static isTransportError(errorCode: number): boolean {
    return errorCode >= 2300000 && errorCode < 2400000;
  }

  /**
   * 各渠道的业务成功码规则——**判定「HTTP 2xx 是否真的成功」的唯一真相**。
   *
   * 只认 HTTP 状态码是不够的：Bark 在设备凭证无效、参数错误时会返回
   * **HTTP 200 + {"code":400}**，此时若按 2xx 判成功，用户看到「推送成功」，
   * 实际上服务器根本没收下——这类问题极难自查，因为界面永远是绿的。
   *
   * `required=false` 表示「响应体里没有该字段就按成功处理」：
   * 兼容不返回业务码的自建 / 第三方兼容服务，避免把正常推送误判为失败。
   *
   * 钉钉 / 飞书 / 全能消息的规则由各自 Sender 内部处理（它们的响应结构与
   * 鉴权方式差异较大），这里只覆盖走 doPost 的三个渠道。
   *
   * @returns null 表示该渠道没有业务码概念，HTTP 2xx 即成功
   */
  private static bizCodeRule(channel: string): BizCodeRule | null {
    if (channel === 'bark' || channel === 'hotify') {
      const rule: BizCodeRule = { field: 'code', successValue: '200', required: false };
      return rule;
    }
    // ntfy 成功响应是 {"id":..,"time":..}，不含业务码字段，HTTP 2xx 即成功
    return null;
  }

  /**
   * 按渠道规则检查响应体里的业务码。
   *
   * @returns null 表示业务成功；否则返回可直接展示的失败原因
   */
  private static readBizError(channel: string, serverLabel: string, responseBody: string): string | null {
    const rule: BizCodeRule | null = BarkSender.bizCodeRule(channel);
    if (rule === null) {
      return null;
    }

    // 业务码既可能是数字（code: 200）也可能是字符串（"80000000"），两种都读一遍
    let actual: string | null = HttpUtil.parseStringField(responseBody, rule.field);
    if (actual === null) {
      const numeric: number | null = HttpUtil.parseStatusCode(responseBody, rule.field);
      actual = numeric === null ? null : numeric.toString();
    }

    if (actual === null) {
      return rule.required ? `${serverLabel} 响应缺少业务码字段 ${rule.field}` : null;
    }
    if (actual === rule.successValue) {
      return null;
    }

    // 带上服务端给的说明，否则用户只看到一个无从下手的状态码
    const bizMessage: string | null = HttpUtil.parseStringField(responseBody, 'message');
    const detail: string = bizMessage !== null && bizMessage.length > 0 ? ` ${bizMessage}` : '';
    return `${serverLabel} 返回业务错误: ${rule.field}=${actual}${detail}`;
  }

  private static mapLevelToNtfyPriority(level: string): number {
    if (level === 'passive') return 1;
    if (level === 'timeSensitive') return 4;
    if (level === 'critical') return 5;
    return 3;
  }

  private static appendBarkParams(
    payload: Record<string, Object>,
    params: BarkMessageParams,
    server: PushServer
  ): void {
    if (params.subtitle.length > 0) {
      payload['subtitle'] = params.subtitle;
    }
    if (params.image.length > 0) {
      payload['image'] = params.image;
    }
    if (params.badge.length > 0) {
      const badge: number = parseInt(params.badge);
      if (!Number.isNaN(badge) && badge >= 0) {
        payload['badge'] = badge;
      }
    }
    if (params.volume.length > 0) {
      const volume: number = parseInt(params.volume);
      if (!Number.isNaN(volume) && volume >= 0 && volume <= 10) {
        payload['volume'] = volume.toString();
      }
    }
    if (params.call === '1') {
      payload['call'] = '1';
      payload['level'] = 'critical';
    }
    if (params.copy.length > 0) {
      payload['copy'] = params.copy;
    }
    if (params.autoCopy === '1') {
      payload['autoCopy'] = '1';
    }
    if (params.url.length > 0) {
      payload['url'] = params.url;
    }
    if (params.action.length > 0) {
      payload['action'] = params.action;
    }
    if (params.isArchive.length > 0) {
      payload['isArchive'] = params.isArchive;
    }
    if (params.soundDuration.length > 0 && server.sound.length > 0) {
      const duration: number = parseInt(params.soundDuration);
      if (!Number.isNaN(duration) && duration >= 1) {
        payload['soundDuration'] = Math.min(duration, 60);
      }
    }
    if (params.foregroundShow.length > 0) {
      payload['foregroundShow'] = params.foregroundShow;
    }
    if (params.markdown.length > 0) {
      payload['markdown'] = params.markdown;
    }
    if (params.inboxContent.length > 0) {
      payload['inboxContent'] = params.inboxContent;
    }
    if (params.data.length > 0) {
      payload['data'] = params.data;
    }
  }

  private static buildNtfyAuthHeader(server: PushServer): Record<string, string> {
    const headers: Record<string, string> = {};
    if (server.ntfyAuthType === 'basic' && server.ntfyUsername.length > 0) {
      const cred: string = `${server.ntfyUsername}:${server.ntfyPassword}`;
      const encoder = new util.Base64Helper();
      const textEncoder = new util.TextEncoder();
      const encoded = encoder.encodeToStringSync(textEncoder.encodeInto(cred));
      headers['Authorization'] = `Basic ${encoded}`;
    } else if (server.ntfyAuthType === 'bearer' && server.ntfyToken.length > 0) {
      headers['Authorization'] = `Bearer ${server.ntfyToken}`;
    }
    return headers;
  }

  /**
   * 提取 ntfy 服务器根地址（scheme://host:port/），剥离误填的 topic 路径。
   * ntfy JSON 发布格式要求 POST 到根地址，topic 由 body 的 topic 字段携带。
   */
  private static extractNtfyRootUrl(serverUrl: string): string {
    const schemeIdx = serverUrl.indexOf('://');
    if (schemeIdx < 0) {
      return serverUrl.endsWith('/') ? serverUrl : serverUrl + '/';
    }
    const rest = serverUrl.substring(schemeIdx + 3);
    const slashIdx = rest.indexOf('/');
    if (slashIdx >= 0) {
      const stripped = rest.substring(slashIdx);
      if (stripped.length > 1) {
        Logger.warn(`ntfy 服务器地址包含路径 "${stripped}"，已自动剥离为根地址（topic 请填在主题名栏）`);
      }
      return serverUrl.substring(0, schemeIdx + 3 + slashIdx) + '/';
    }
    return serverUrl + '/';
  }

  static async send(
    server: PushServer,
    title: string,
    body: string,
    appName?: string,
    callAlarm?: boolean,
    prefixAppName: boolean = true,
    verificationCode: string = '',
    barkParams: BarkMessageParams | null = null
  ): Promise<BarkSendResult> {
    const result: BarkSendResult = {
      success: false,
      message: '',
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };

    if (!server.isValid()) {
      result.message = '推送服务器配置无效：请检查服务器地址和设备凭证';
      Logger.error(result.message);
      return result;
    }

    const pushUrl = server.getPushUrl();
    Logger.info(`Sending to ${server.type}: ${pushUrl}`);

    let pushTitle = title;
    if (prefixAppName && appName && appName.length > 0) {
      pushTitle = `[${appName}] ${title}`;
    }

    const requestBody: Record<string, string> = {
      'title': pushTitle,
      'body': body || '(无内容)',
      'group': server.group,
      'level': server.level
    };

    if (server.icon && server.icon.length > 0) {
      requestBody['icon'] = server.icon;
    }

    if (server.sound && server.sound.length > 0) {
      requestBody['sound'] = server.sound;
    }

    if (callAlarm) {
      requestBody['call'] = '1';
      requestBody['level'] = 'critical';
    }

    // Bark 推送保活（官方 ttl 参数，单位秒）：设备离线时消息在服务端保留 ttl 秒，超时后不再推送。
    // 必须以 JSON 数字发送（Bark 服务端严格类型，字符串数字会解析失败）；
    // 未开启或分钟数非法（非数字/≤0）则不传，保持服务器默认行为。
    let barkPayload: Record<string, string> | Record<string, Object> = requestBody;
    if (server.isBark()) {
      let effectiveParams: BarkMessageParams = barkParams ?? new BarkMessageParams();
      if (barkParams === null) {
        const fallbackContext = new TemplateContext();
        fallbackContext.appName = appName ?? '';
        fallbackContext.title = title;
        fallbackContext.body = body;
        fallbackContext.verificationCode = verificationCode;
        effectiveParams = BarkMessageParams.fromServer(server, fallbackContext, body);
      }
      const withBark: Record<string, Object> = {};
      const rk = Object.keys(requestBody);
      for (let i = 0; i < rk.length; i++) {
        withBark[rk[i]] = requestBody[rk[i]];
      }
      BarkSender.appendBarkParams(withBark, effectiveParams, server);
      if (server.ttlEnabled) {
        const ttlVal: number = parseInt(server.ttlMinutes.trim());
        if (!Number.isNaN(ttlVal) && ttlVal > 0) {
          withBark['ttl'] = ttlVal * 60;
        }
      }
      barkPayload = withBark;
    }

    let lock: runningLock.RunningLock | null = null;
    try {
      if (runningLock.isSupported(runningLock.RunningLockType.BACKGROUND_USER_IDLE)) {
        lock = await runningLock.create('BarkForwardSend', runningLock.RunningLockType.BACKGROUND_USER_IDLE);
        lock.hold(AppConstants.LOCK_TIMEOUT_MS);
        Logger.info('RunningLock held for sending');
      }
    } catch (e) {
      Logger.warn('RunningLock unavailable, continuing without lock');
      lock = null;
    }

    try {
      const readiness: NetReadiness = await NetworkGate.waitUntilAvailable(AppConstants.NET_WAIT_MS);
      BarkSender.lastReadiness = readiness;
      if (!readiness.validated) {
        // 未在超时内等到连通性验证通过：仍降级发车（VALIDATED 依赖华为云连通性，
        // 缺失不代表不能上网），失败后会由 withRetry 判定是否转入离线队列
        Logger.warn(
          `Network not validated yet (ok=${readiness.ok}, bearer=${readiness.bearer}, ` +
          `waited=${readiness.elapsedMs}ms), sending anyway`
        );
      }

      if (server.isNtfy()) {
        const ntfyBody: Record<string, Object> = {
          'topic': server.deviceKey,
          'title': pushTitle,
          'message': body || '(无内容)',
          'priority': BarkSender.mapLevelToNtfyPriority(server.level)
        };
        if (server.group.length > 0) {
          const tags: string[] = [server.group];
          ntfyBody['tags'] = tags;
        }
        if (server.icon.length > 0) {
          ntfyBody['icon'] = server.icon;
        }
        if (callAlarm) {
          ntfyBody['priority'] = 5;
        }
        const ntfyBaseUrl = BarkSender.extractNtfyRootUrl(server.serverUrl);
        const ntfyAuthHeaders = BarkSender.buildNtfyAuthHeader(server);
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          BarkSender.doPost(ntfyBaseUrl, ntfyBody, 'application/json; charset=utf-8', result, ntfyAuthHeaders,
            'ntfy', 'ntfy'));
      }

      if (server.isDingtalk()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          DingTalkSender.send(server, pushTitle, body || '(无内容)', callAlarm));
      }
      if (server.isFeishu()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          FeishuSender.sendWebhook(server, pushTitle, body || '(无内容)'));
      }
      if (server.isFeishuApp()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          FeishuSender.sendAppMessage(server, pushTitle, body || '(无内容)'));
      }
      if (server.isGgsuper()) {
        // 仅瞬时错误（传输层网络闪断）重试；配额类业务码失败（300 限流/400 日限额）
        // 的 errorCode 非瞬时，不会触发重试，避免加速耗尽配额
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          GgsuperSender.send(server, pushTitle, body || '(无内容)'));
      }
      if (server.isWecomRobot()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          WecomSender.sendRobot(server, pushTitle, body || '(无内容)', callAlarm));
      }
      if (server.isWecomApp()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          WecomSender.sendAppMessage(server, pushTitle, body || '(无内容)', callAlarm));
      }
      if (server.isWebhook()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          WebhookSender.send(server, pushTitle, body || '(无内容)', appName, verificationCode));
      }

      if (server.isBark() && server.enableEncryption) {
        const expectedKeyLen = BarkEncrypt.getExpectedKeyLength(server.encryptionAlgo);
        if (server.encryptionKey.length !== expectedKeyLen) {
          result.success = false;
          result.message = `加密密钥长度错误：需要 ${expectedKeyLen} 位，当前 ${server.encryptionKey.length} 位`;
          Logger.error(result.message);
          return result;
        }
        const plainJson = JSON.stringify(barkPayload);
        Logger.info(`Encrypting push payload with ${server.encryptionAlgo}-${server.encryptionMode} (random IV)`);
        // IV 每次推送随机生成（Bark 官方规范：随机 IV 随 iv 参数一并提交）
        const encryptResult = await BarkEncrypt.encrypt(
          plainJson, server.encryptionKey, server.encryptionAlgo, server.encryptionMode
        );
        if (encryptResult !== null) {
          const encBody: Record<string, string> = {
            'ciphertext': encryptResult.ciphertext,
            'iv': encryptResult.iv
          };
          return await BarkSender.withRetry((): Promise<BarkSendResult> =>
            BarkSender.doPost(pushUrl, encBody, 'application/x-www-form-urlencoded', result, {}, 'Bark', 'bark'));
        } else {
          result.success = false;
          result.message = '加密推送失败：加密过程出错';
          Logger.error(result.message);
          return result;
        }
      }

      if (server.isBark() || server.isHotify()) {
        return await BarkSender.withRetry((): Promise<BarkSendResult> =>
          BarkSender.doPost(pushUrl, barkPayload, 'application/json; charset=utf-8', result, {},
            server.isHotify() ? 'hotify' : 'Bark', server.type));
      }

      result.success = false;
      result.message = `不支持的服务器类型: ${server.type}`;
      Logger.error(result.message);
      return result;
    } finally {
      if (lock !== null) {
        try {
          lock.unhold();
          Logger.info('RunningLock released');
        } catch (e) {
          Logger.debug('RunningLock release failed (may already be released)', e);
        }
      }
    }
  }

  /**
   * 重试包装：按错误类型分层处理，7 个渠道统一走此框架。
   *
   * - DNS 类（2300006）：网络/DNS 未就绪，熄屏场景下多试无益，最多 2 次后
   *   置 offlineEligible=true，交给调用方转入离线补发队列
   * - 连接/超时类（2300007/2300028/2300052/2300055/2300056）：瞬时抖动，
   *   最多 3 次、退避 [0,1500,3000]，每次重试前重新等待网络就绪
   * - 业务错误（ggsuper 配额 300/400、钉钉/飞书 errcode 等）：不重试，
   *   避免无意义重试与加速耗尽渠道配额
   */
  private static async withRetry(sendFn: () => Promise<BarkSendResult>): Promise<BarkSendResult> {
    let last: BarkSendResult = BarkSender.emptyResult('未执行发送');

    for (let attempt = 1; attempt <= BarkSender.CONN_MAX_ATTEMPTS; attempt++) {
      if (attempt > 1) {
        const backoff: number = attempt - 1 < BarkSender.BACKOFF_MS.length
          ? BarkSender.BACKOFF_MS[attempt - 1]
          : 3000;
        Logger.info(`Retry attempt ${attempt} after ${backoff}ms backoff`);
        await NetworkGate.sleep(backoff);
        // 重试前重新等网络：DNS 失败往往是因为网络刚恢复尚未就绪
        BarkSender.lastReadiness = await NetworkGate.waitUntilAvailable(AppConstants.RETRY_NET_WAIT_MS);
      }
      BarkSender.lastAttempt = attempt;

      last = await sendFn();
      if (last.success) {
        if (attempt > 1) {
          last.message = `${last.message}（第 ${attempt} 次尝试）`;
        }
        return last;
      }

      const isDns: boolean = BarkSender.DNS_CODES.indexOf(last.errorCode) >= 0;
      const isConn: boolean = BarkSender.CONN_CODES.indexOf(last.errorCode) >= 0;

      if (isDns) {
        // DNS 类：达到 DNS 次上限即罢手，标记可转离线队列
        if (attempt >= BarkSender.DNS_MAX_ATTEMPTS) {
          last.offlineEligible = true;
          return last;
        }
        Logger.warn(`Attempt ${attempt} failed with DNS error ${last.errorCode}, retrying once`);
        continue;
      }

      if (!isConn) {
        // 业务错误，不重试
        return last;
      }
      if (attempt === BarkSender.CONN_MAX_ATTEMPTS) {
        return last;
      }
      Logger.warn(`Attempt ${attempt} failed with connection error ${last.errorCode}, will retry`);
    }
    return last;
  }

  private static emptyResult(message: string): BarkSendResult {
    return {
      success: false,
      message: message,
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };
  }

  /** 用当前网络快照与尝试序号拼装诊断信息并附加到失败文案 */
  private static withDiagnostics(result: BarkSendResult): BarkSendResult {
    const readiness: NetReadiness | null = BarkSender.lastReadiness;
    const input: DiagnosticsInput = {
      hasDefaultNet: readiness !== null ? readiness.ok : false,
      validated: readiness !== null ? readiness.validated : false,
      bearer: readiness !== null ? readiness.bearer : 'unknown',
      attempt: BarkSender.lastAttempt,
      elapsedMs: readiness !== null ? readiness.elapsedMs : 0
    };
    result.message = Diagnostics.append(result.message, input);
    return result;
  }

  private static async doPost(
    pushUrl: string,
    body: Record<string, string> | Record<string, Object>,
    contentType: string,
    result: BarkSendResult,
    extraHeaders: Record<string, string>,
    serverLabel: string,
    channel: string
  ): Promise<BarkSendResult> {
    let bodyStr: string;
    if (contentType === 'application/x-www-form-urlencoded') {
      const parts: string[] = [];
      const keys = Object.keys(body);
      for (let i = 0; i < keys.length; i++) {
        const key = encodeURIComponent(keys[i]);
        const val = encodeURIComponent(String(body[keys[i]]));
        parts.push(`${key}=${val}`);
      }
      bodyStr = parts.join('&');
    } else {
      bodyStr = JSON.stringify(body);
    }

    Logger.info(`Bark request body length: ${bodyStr.length}`);

    const httpResult = await HttpUtil.post(pushUrl, bodyStr, contentType, extraHeaders);
    result.responseCode = httpResult.responseCode;
    result.responseBody = httpResult.responseBody;
    result.errorCode = httpResult.errorCode;

    if (httpResult.success) {
      // HTTP 2xx 只说明「请求送到了」，不代表服务器接受了——必须再看业务码
      const bizError: string | null = BarkSender.readBizError(channel, serverLabel, httpResult.responseBody);
      if (bizError !== null) {
        result.success = false;
        // 保留 HTTP 码：它不在 CONN_CODES 里，withRetry 会正确地判定为「业务错误，不重试」
        result.errorCode = httpResult.responseCode;
        result.offlineEligible = false;
        result.message = bizError;
        Logger.error(result.message, result.responseBody);
        return result;
      }
      result.success = true;
      result.errorCode = -1;
      result.offlineEligible = false;
      result.message = '推送成功';
      Logger.info(`Bark push success: ${result.responseBody}`);
    } else if (httpResult.errorCode !== -1) {
      result.success = false;
      result.message = `网络请求失败: ${httpResult.errorMessage}`;
      // 传输层失败：附加网络状态诊断，便于区分“熄屏断网”与“服务器不可达”
      BarkSender.withDiagnostics(result);
      Logger.error(result.message, result.responseBody);
    } else {
      result.success = false;
      result.errorCode = httpResult.responseCode;
      result.message = `${serverLabel} 服务器返回错误: ${httpResult.responseCode}`;
      Logger.error(result.message, result.responseBody);
    }

    return result;
  }

  static async testConnection(server: PushServer): Promise<BarkSendResult> {
    let body: string;
    if (server.isBark() && server.enableEncryption) {
      body = '这是一条来自 HarmonyOS 的加密推送，如果您收到了说明配置正确。';
    } else if (server.isHotify()) {
      body = '这是一条来自 HarmonyOS 的 Hotify 测试推送，如果您收到了说明配置正确。';
    } else if (server.isNtfy()) {
      body = '这是一条来自 HarmonyOS 的 ntfy 测试推送，如果您收到了说明配置正确。';
    } else if (server.isDingtalk()) {
      body = '这是一条来自 HarmonyOS 的钉钉测试推送，如果您收到了说明配置正确。';
    } else if (server.isFeishu()) {
      body = '这是一条来自 HarmonyOS 的飞书测试推送，如果您收到了说明配置正确。';
    } else if (server.isFeishuApp()) {
      body = '这是一条来自 HarmonyOS 的飞书应用测试推送，如果您收到了说明配置正确。';
    } else if (server.isGgsuper()) {
      body = '这是一条来自 HarmonyOS 的全能消息测试推送，如果您收到了说明配置正确。';
    } else {
      body = '这是一条来自 HarmonyOS 的测试推送，如果您收到了说明配置正确。';
    }
    const context = new TemplateContext();
    context.appName = 'HarkForward';
    context.title = '推送测试';
    context.body = body;
    return BarkSender.send(
      server,
      '推送测试',
      body,
      'HarkForward',
      false,
      true,
      '',
      server.isBark() ? BarkMessageParams.fromServer(server, context, body) : null
    );
  }
}
