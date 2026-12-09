import { PushServer } from '../models/PushServer';
import { BarkSendResult } from './BarkSender';
import { HmacSigner } from './HmacSigner';
import { HttpUtil } from './HttpUtil';
import { Logger } from './Logger';

/** 飞书开放平台 API 基地址 */
const FEISHU_BASE_URL = 'https://open.feishu.cn/open-apis';

export class FeishuSender {
  private static cachedToken: string = '';
  private static cachedTokenExpire: number = 0;

  static async sendWebhook(
    server: PushServer,
    title: string,
    body: string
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
      result.message = '飞书 Webhook 地址未配置';
      Logger.error(result.message);
      return result;
    }

    let requestBody: Record<string, Object>;
    let bodyJson: string;

    if (server.feishuMsgType === 'post') {
      const escapedTitle = title.replace(/\\/g, '\\\\').replace(/"/g, '\\"');
      const escapedBody = (body || '(无内容)').replace(/\\/g, '\\\\').replace(/"/g, '\\"');
      bodyJson = '{"post":{"zh_cn":{"title":"' + escapedTitle + '","content":[[{"tag":"text","text":"' + escapedBody + '"}]]}}}';
      requestBody = {
        'msg_type': 'post',
        'content': bodyJson
      };
    } else {
      const escapedText = (title + '\n' + (body || '(无内容)')).replace(/\\/g, '\\\\').replace(/"/g, '\\"').replace(/\n/g, '\\n');
      bodyJson = '{"text":"' + escapedText + '"}';
      requestBody = {
        'msg_type': 'text',
        'content': bodyJson
      };
    }

    if (server.feishuSecret.length > 0) {
      const timestamp = Math.floor(Date.now() / 1000).toString();
      try {
        const sign = await HmacSigner.signFeishu(server.feishuSecret, timestamp);
        requestBody['timestamp'] = timestamp;
        requestBody['sign'] = sign;
      } catch (e) {
        result.message = '飞书签名计算失败';
        Logger.error(result.message, e);
        return result;
      }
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
        ? '飞书网络请求失败: ' + httpResult.errorMessage
        : '飞书服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    const code = HttpUtil.parseStatusCode(result.responseBody, 'code');
    if (code === null) {
      result.success = false;
      result.message = '飞书推送结果无法确认：响应解析失败';
      Logger.warn(result.message, result.responseBody);
    } else if (code === 0) {
      result.success = true;
      result.message = '飞书推送成功';
      Logger.info('Feishu webhook push success');
    } else {
      result.success = false;
      result.message = '飞书推送失败: code=' + String(code);
      Logger.error(result.message, result.responseBody);
    }

    return result;
  }

  static async sendAppMessage(
    server: PushServer,
    title: string,
    body: string
  ): Promise<BarkSendResult> {
    const result: BarkSendResult = {
      success: false,
      message: '',
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };

    if (server.feishuAppId.length === 0 || server.feishuAppSecret.length === 0) {
      result.message = '飞书应用凭证未配置';
      Logger.error(result.message);
      return result;
    }

    if (server.feishuReceiveId.length === 0) {
      result.message = '飞书接收者ID未配置';
      Logger.error(result.message);
      return result;
    }

    let token: string;
    try {
      token = await FeishuSender.getTenantToken(server.feishuAppId, server.feishuAppSecret);
    } catch (e) {
      result.message = '获取飞书 tenant_access_token 失败';
      Logger.error(result.message, e);
      return result;
    }

    const receiveIdType = server.feishuReceiveIdType.length > 0 ? server.feishuReceiveIdType : 'open_id';
    const url = FEISHU_BASE_URL + '/im/v1/messages?receive_id_type=' + receiveIdType;
    const content = JSON.stringify({ 'text': title + '\n' + (body || '(无内容)') });

    const httpResult = await HttpUtil.post(
      url,
      JSON.stringify({
        'receive_id': server.feishuReceiveId,
        'msg_type': 'text',
        'content': content
      }),
      'application/json; charset=utf-8',
      { 'Authorization': 'Bearer ' + token }
    );
    result.responseCode = httpResult.responseCode;
    result.responseBody = httpResult.responseBody;
    result.errorCode = httpResult.errorCode;

    if (!httpResult.success) {
      result.success = false;
      result.message = httpResult.errorCode !== -1
        ? '飞书网络请求失败: ' + httpResult.errorMessage
        : '飞书服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    const code = HttpUtil.parseStatusCode(result.responseBody, 'code');
    if (code === null) {
      result.success = false;
      result.message = '飞书应用消息推送结果无法确认：响应解析失败';
      Logger.warn(result.message, result.responseBody);
    } else if (code === 0) {
      result.success = true;
      result.message = '飞书应用消息推送成功';
      Logger.info('Feishu app message push success');
    } else {
      result.success = false;
      result.message = '飞书应用消息推送失败: code=' + String(code);
      Logger.error(result.message, result.responseBody);
    }

    return result;
  }

  private static async getTenantToken(appId: string, appSecret: string): Promise<string> {
    if (FeishuSender.cachedToken.length > 0 && Date.now() < FeishuSender.cachedTokenExpire) {
      return FeishuSender.cachedToken;
    }

    const httpResult = await HttpUtil.post(
      FEISHU_BASE_URL + '/auth/v3/tenant_access_token/internal',
      JSON.stringify({
        'app_id': appId,
        'app_secret': appSecret
      }),
      'application/json; charset=utf-8'
    );

    if (!httpResult.success) {
      throw new Error('Token request failed: ' + String(httpResult.responseCode));
    }

    const token = HttpUtil.parseStringField(httpResult.responseBody, 'tenant_access_token');
    if (!token || token.length === 0) {
      throw new Error('Invalid token response');
    }

    const expire = HttpUtil.parseStatusCode(httpResult.responseBody, 'expire');
    FeishuSender.cachedToken = token;
    const expireSeconds = expire !== null ? expire : 7200;
    FeishuSender.cachedTokenExpire = Date.now() + (expireSeconds - 300) * 1000;
    return token;
  }
}
