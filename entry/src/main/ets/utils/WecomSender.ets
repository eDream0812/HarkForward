import { http } from '@kit.NetworkKit';
import { PushServer } from '../models/PushServer';
import { BarkSendResult } from './BarkSender';
import { HttpUtil } from './HttpUtil';
import { Logger } from './Logger';

/** 企业微信 API 基地址（自建应用消息固定走官方服务，不提供自定义地址） */
const WECOM_API_BASE = 'https://qyapi.weixin.qq.com';

/** access_token 失效类错误码：命中后清空缓存，下次推送重新获取 */
const WECOM_TOKEN_STALE_CODES: number[] = [40014, 42001];

export class WecomSender {
  /** access_token 缓存（按 corpId+agentId 键控，防止多服务器配置串号）。
   *  与 FeishuSender 的静态缓存同范式；扩展进程与主进程各有独立缓存，进程间不共享。 */
  private static cachedTokenKey: string = '';
  private static cachedToken: string = '';
  private static cachedTokenExpire: number = 0;

  /** 企业微信群机器人：POST Webhook 地址，text / markdown 消息 */
  static async sendRobot(
    server: PushServer,
    title: string,
    body: string,
    callAlarm?: boolean
  ): Promise<BarkSendResult> {
    const result: BarkSendResult = {
      success: false,
      message: '',
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };

    const webhookUrl = server.serverUrl;
    if (webhookUrl.length === 0) {
      result.message = '企业微信 Webhook 地址未配置';
      Logger.error(result.message);
      return result;
    }

    let requestBody: Record<string, Object>;
    if (server.wecomMsgType === 'markdown') {
      // markdown 消息不支持 @ 提醒字段（企业微信协议限制）
      const markdown: Record<string, string> = {
        'content': '### ' + title + '\n\n' + (body || '(无内容)')
      };
      requestBody = {
        'msgtype': 'markdown',
        'markdown': markdown
      };
    } else {
      const text: Record<string, Object> = {
        'content': title + '\n' + (body || '(无内容)')
      };
      if (server.wecomAtAll) {
        const mentionedList: string[] = ['@all'];
        text['mentioned_list'] = mentionedList;
      } else if (server.wecomAtMobiles.length > 0) {
        const mobiles: string[] = server.wecomAtMobiles.split(',')
          .map((item: string) => item.trim())
          .filter((item: string) => item.length > 0);
        if (mobiles.length > 0) {
          text['mentioned_mobile_list'] = mobiles;
        }
      }
      requestBody = {
        'msgtype': 'text',
        'text': text
      };
    }

    const httpResult = await HttpUtil.post(
      webhookUrl,
      JSON.stringify(requestBody),
      'application/json; charset=utf-8'
    );
    result.responseCode = httpResult.responseCode;
    result.responseBody = httpResult.responseBody;
    result.errorCode = httpResult.errorCode;

    if (!httpResult.success) {
      result.success = false;
      result.message = httpResult.errorCode !== -1
        ? '企业微信网络请求失败: ' + httpResult.errorMessage
        : '企业微信服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    const errcode = HttpUtil.parseStatusCode(result.responseBody, 'errcode');
    if (errcode === null) {
      result.success = false;
      result.message = '企业微信推送结果无法确认：响应解析失败';
      Logger.warn(result.message, result.responseBody);
    } else if (errcode === 0) {
      result.success = true;
      result.message = '企业微信推送成功';
      Logger.info('Wecom robot push success');
    } else {
      result.success = false;
      result.message = '企业微信推送失败: errcode=' + String(errcode);
      Logger.error(result.message, result.responseBody);
    }

    return result;
  }

  /** 企业微信自建应用消息：gettoken → message/send */
  static async sendAppMessage(
    server: PushServer,
    title: string,
    body: string,
    callAlarm?: boolean
  ): Promise<BarkSendResult> {
    const result: BarkSendResult = {
      success: false,
      message: '',
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };

    if (server.wecomCorpId.length === 0 || server.wecomAgentId.length === 0 ||
      server.wecomSecret.length === 0) {
      result.message = '企业微信应用凭证未配置';
      Logger.error(result.message);
      return result;
    }

    // 企业微信 API 要求 agentid 为数字（SmsForwarder 以字符串发送属宽松依赖，这里严格转换）
    const agentIdNum = Number(server.wecomAgentId);
    if (Number.isNaN(agentIdNum)) {
      result.message = '企业微信 AgentId 不是有效数字: ' + server.wecomAgentId;
      Logger.error(result.message);
      return result;
    }

    let token: string;
    try {
      token = await WecomSender.getAccessToken(server);
    } catch (e) {
      result.message = '获取企业微信 access_token 失败';
      Logger.error(result.message, e);
      return result;
    }

    const text: Record<string, string> = {
      'content': title + '\n' + (body || '(无内容)')
    };
    const requestBody: Record<string, Object> = {
      'touser': server.wecomToUser,
      'msgtype': 'text',
      'agentid': agentIdNum,
      'text': text
    };

    const httpResult = await HttpUtil.post(
      WECOM_API_BASE + '/cgi-bin/message/send?access_token=' + token,
      JSON.stringify(requestBody),
      'application/json; charset=utf-8'
    );
    result.responseCode = httpResult.responseCode;
    result.responseBody = httpResult.responseBody;
    result.errorCode = httpResult.errorCode;

    if (!httpResult.success) {
      result.success = false;
      result.message = httpResult.errorCode !== -1
        ? '企业微信网络请求失败: ' + httpResult.errorMessage
        : '企业微信服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    const errcode = HttpUtil.parseStatusCode(result.responseBody, 'errcode');
    if (errcode === null) {
      result.success = false;
      result.message = '企业微信应用消息推送结果无法确认：响应解析失败';
      Logger.warn(result.message, result.responseBody);
    } else if (errcode === 0) {
      result.success = true;
      result.message = '企业微信应用消息推送成功';
      Logger.info('Wecom app message push success');
    } else {
      result.success = false;
      result.message = '企业微信应用消息推送失败: errcode=' + String(errcode);
      Logger.error(result.message, result.responseBody);
      // token 失效（40014 不合法 / 42001 已过期）：清空缓存，下次推送重新获取
      if (WECOM_TOKEN_STALE_CODES.indexOf(errcode) >= 0) {
        WecomSender.clearTokenCache();
        Logger.warn('Wecom access_token stale, cache cleared for next push');
      }
    }

    return result;
  }

  private static async getAccessToken(server: PushServer): Promise<string> {
    const cacheKey = server.wecomCorpId + '_' + server.wecomAgentId;
    if (WecomSender.cachedTokenKey === cacheKey &&
      WecomSender.cachedToken.length > 0 &&
      Date.now() < WecomSender.cachedTokenExpire) {
      return WecomSender.cachedToken;
    }

    // 注意：此 URL 含 corpsecret，任何日志不得输出完整地址
    const httpResult = await HttpUtil.request(
      http.RequestMethod.GET,
      WECOM_API_BASE + '/cgi-bin/gettoken?corpid=' + server.wecomCorpId +
        '&corpsecret=' + server.wecomSecret,
      '',
      'application/json'
    );

    if (!httpResult.success) {
      throw new Error('Token request failed: ' +
        (httpResult.errorCode !== -1 ? httpResult.errorMessage : String(httpResult.responseCode)));
    }

    const token = HttpUtil.parseStringField(httpResult.responseBody, 'access_token');
    if (!token || token.length === 0) {
      const errcode = HttpUtil.parseStatusCode(httpResult.responseBody, 'errcode');
      throw new Error('Invalid token response: errcode=' +
        (errcode !== null ? String(errcode) : 'unknown'));
    }

    const expire = HttpUtil.parseStatusCode(httpResult.responseBody, 'expires_in');
    const expireSeconds = expire !== null ? expire : 7200;
    WecomSender.cachedTokenKey = cacheKey;
    WecomSender.cachedToken = token;
    // 提前 120 秒过期，避免边界时刻发出失效 token（对齐 SmsForwarder 的 -120s 策略）
    WecomSender.cachedTokenExpire = Date.now() + (expireSeconds - 120) * 1000;
    return token;
  }

  private static clearTokenCache(): void {
    WecomSender.cachedTokenKey = '';
    WecomSender.cachedToken = '';
    WecomSender.cachedTokenExpire = 0;
  }
}
