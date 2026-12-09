import { PushServer } from '../models/PushServer';
import { BarkSendResult } from './BarkSender';
import { HmacSigner } from './HmacSigner';
import { HttpUtil } from './HttpUtil';
import { Logger } from './Logger';

export class DingTalkSender {
  static async send(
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

    let webhookUrl = server.serverUrl;
    if (webhookUrl.length === 0) {
      result.message = '钉钉 Webhook 地址未配置';
      Logger.error(result.message);
      return result;
    }

    if (server.dingtalkSecret.length > 0) {
      const timestamp = Date.now().toString();
      try {
        const sign = await HmacSigner.signDingTalk(server.dingtalkSecret, timestamp);
        webhookUrl = webhookUrl + '&timestamp=' + timestamp + '&sign=' + sign;
      } catch (e) {
        result.message = '钉钉签名计算失败';
        Logger.error(result.message, e);
        return result;
      }
    }

    const content = title + '\n' + (body || '(无内容)');
    let requestBody: Record<string, Object>;

    if (server.dingtalkMsgType === 'markdown') {
      const markdown: Record<string, string> = {
        'title': title,
        'text': '### ' + title + '\n\n' + (body || '(无内容)')
      };
      requestBody = {
        'msgtype': 'markdown',
        'markdown': markdown
      };
    } else {
      const text: Record<string, string> = {
        'content': content
      };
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
        ? '钉钉网络请求失败: ' + httpResult.errorMessage
        : '钉钉服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    const errcode = HttpUtil.parseStatusCode(result.responseBody, 'errcode');
    if (errcode === null) {
      result.success = false;
      result.message = '钉钉推送结果无法确认：响应解析失败';
      Logger.warn(result.message, result.responseBody);
    } else if (errcode === 0) {
      result.success = true;
      result.message = '钉钉推送成功';
      Logger.info('DingTalk push success');
    } else {
      result.success = false;
      result.message = '钉钉推送失败: errcode=' + String(errcode);
      Logger.error(result.message, result.responseBody);
    }

    return result;
  }
}
