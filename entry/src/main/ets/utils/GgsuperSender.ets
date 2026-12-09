import { PushServer } from '../models/PushServer';
import { BarkSendResult } from './BarkSender';
import { GGSUPER_OFFICIAL_URL } from './ServerTypes';
import { HttpUtil } from './HttpUtil';
import { Logger } from './Logger';

/**
 * GGSuper 推送发送器。
 *
 * 协议要点（https://www.ggsuper.com.cn/push/api.html）：
 * - 端点：POST {serverUrl}/push/api/v1/sendMsg3_New.php（JSON 格式）
 * - 必填：title / msg / token / issecure（固定数字 0）
 * - 可选：url（点击跳转）/ sender（发送者，默认匿名消息）
 * - 成功判定：响应 code === "80000000"（注意是字符串，非 HTTP 2xx 判定）
 *
 * 重试策略：**单次发送，不重试**。
 * 错误码 300（1 小时限 3 次）与 400（当天限额）均为配额约束，
 * 重试只会加速耗尽配额，故与 bark/ntfy 的 3 次退避重试不同，
 * 此处遵循 DingTalk/Feishu 的单次发送模式。
 */
export class GgsuperSender {
  /** JSON 端点固定路径（挂在 serverUrl 主机之下） */
  private static readonly ENDPOINT_PATH: string = '/push/api/v1/sendMsg3_New.php';
  /** GGSuper 成功码——响应中以字符串形式返回 */
  private static readonly SUCCESS_CODE: string = '80000000';

  /** 错误码 → 用户可读文案 */
  private static readonly ERROR_MESSAGES: Record<string, string> = {
    '0': '发送失败（网络原因或无效数据）',
    '200': 'token 错误或已失效，请检查接收端 Token',
    '300': '触发限流：普通用户 1 小时内最多接收 3 条消息',
    '400': '接收对象当天推送次数已用完'
  };

  static async send(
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

    // 官方渠道不接受自建地址；serverUrl 理论上恒为官方值，此处兜底防历史空值
    const configuredUrl = server.serverUrl.length > 0 ? server.serverUrl : GGSUPER_OFFICIAL_URL;
    const baseUrl = configuredUrl.endsWith('/')
      ? configuredUrl.slice(0, -1)
      : configuredUrl;
    const endpoint = baseUrl + GgsuperSender.ENDPOINT_PATH;

    const requestBody: Record<string, Object> = {
      'title': title,
      'msg': body,
      'token': server.ggsuperToken,
      'issecure': 0
    };
    if (server.ggsuperClickUrl.length > 0) {
      requestBody['url'] = server.ggsuperClickUrl;
    }
    if (server.ggsuperSender.length > 0) {
      requestBody['sender'] = server.ggsuperSender;
    }

    const httpResult = await HttpUtil.post(
      endpoint,
      JSON.stringify(requestBody),
      'application/json; charset=utf-8'
    );
    result.responseCode = httpResult.responseCode;
    result.responseBody = httpResult.responseBody;
    result.errorCode = httpResult.errorCode;

    if (!httpResult.success) {
      result.success = false;
      result.message = httpResult.errorCode !== -1
        ? '全能消息网络请求失败: ' + httpResult.errorMessage
        : '全能消息服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    // 成功码是字符串 "80000000"；兼容个别网关把它序列化为数字的情况
    const codeStr = HttpUtil.parseStringField(result.responseBody, 'code');
    const codeNum = HttpUtil.parseStatusCode(result.responseBody, 'code');

    if (codeStr === GgsuperSender.SUCCESS_CODE) {
      result.success = true;
      result.message = '全能消息推送成功';
      Logger.info('GGSuper push success');
    } else if (codeNum !== null && codeNum === Number(GgsuperSender.SUCCESS_CODE)) {
      result.success = true;
      result.message = '全能消息推送成功';
      Logger.info('GGSuper push success (numeric code)');
    } else {
      result.success = false;
      const rawCode = codeStr ?? (codeNum !== null ? String(codeNum) : null);
      const knownMessage = rawCode !== null
        ? GgsuperSender.ERROR_MESSAGES[rawCode] ?? null
        : null;
      result.message = knownMessage !== null
        ? `全能消息推送失败: ${knownMessage}`
        : rawCode !== null
          ? `全能消息推送失败: code=${rawCode}`
          : '全能消息推送结果无法确认：响应解析失败';
      Logger.error(result.message, result.responseBody);
    }

    return result;
  }
}
