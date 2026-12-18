import { http } from '@kit.NetworkKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { PushServer } from '../models/PushServer';
import { BarkSendResult } from './BarkSender';
import { HmacSigner } from './HmacSigner';
import { HttpUtil } from './HttpUtil';
import { Logger } from './Logger';

/** [device_mark] 标签取值：项目暂无「设备名称」设置，用固定产品名占位 */
const WEBHOOK_DEVICE_MARK: string = 'HarmonySend';

/** [app_version] 标签取值：与 AppScope/app.json5 的 versionName 保持同步 */
const WEBHOOK_APP_VERSION: string = '2.8.0';

/**
 * 通用 Webhook 转发，行为对齐 Android SmsForwarder 的 WebhookUtils：
 *
 * - GET + 模板为空：URL 追加 from/content（配置密钥时再追加 timestamp/sign）
 * - GET + 模板非空：模板标签替换为 URL 编码值后拼到 URL（以 / 开头直接拼接）
 * - POST/PUT/PATCH + 模板以 { 开头：标签替换为 JSON 转义值，application/json 提交
 * - 其余 POST/PUT/PATCH：表单模式（模板为空时用默认表单），k=v 逐对 URL 编码后
 *   以 application/x-www-form-urlencoded 提交
 * - 签名与钉钉加签同算法：HmacSHA256(timestamp + "\n" + secret) → Base64 → URL 编码
 */
export class WebhookSender {
  static async send(
    server: PushServer,
    title: string,
    body: string,
    appName?: string,
    verificationCode: string = ''
  ): Promise<BarkSendResult> {
    const result: BarkSendResult = {
      success: false,
      message: '',
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };

    if (server.serverUrl.length === 0) {
      result.message = 'Webhook 请求地址未配置';
      Logger.error(result.message);
      return result;
    }

    const content: string = body || '(无内容)';
    const from: string = appName ?? '';
    const timestamp: string = Date.now().toString();

    let sign: string = '';
    if (server.webhookSecret.length > 0) {
      try {
        // 签名算法与钉钉加签完全一致（key=secret、data=`${ts}\n${secret}`→Base64→URL编码），复用同一实现
        sign = await HmacSigner.signDingTalk(server.webhookSecret, timestamp);
      } catch (e) {
        result.message = 'Webhook 签名计算失败';
        Logger.error(result.message, e);
        return result;
      }
    }

    const receiveTime: string = WebhookSender.formatNow();
    const method: http.RequestMethod = WebhookSender.mapMethod(server.webhookMethod);

    // PATCH 需 SDK 26+；低版本设备上优雅失败而不是崩溃（兼容基线 6.1.0/API 23）
    if (method === http.RequestMethod.PATCH && deviceInfo.sdkApiVersion < 26) {
      result.message = '当前系统版本不支持 PATCH 请求方式，请改用 GET/POST/PUT';
      Logger.warn(result.message + ', sdkApiVersion=' + deviceInfo.sdkApiVersion);
      return result;
    }

    const webParams: string = server.webhookParams.trim();

    let requestUrl: string = server.serverUrl;
    let bodyStr: string = '';
    let contentType: string = 'application/x-www-form-urlencoded';

    if (method === http.RequestMethod.GET) {
      if (webParams.length === 0) {
        // 模式1：默认查询参数 from / content（+ timestamp / sign）
        const sep: string = requestUrl.includes('?') ? '&' : '?';
        requestUrl = requestUrl + sep +
          'from=' + encodeURIComponent(from) +
          '&content=' + encodeURIComponent(content);
        if (sign.length > 0) {
          requestUrl = requestUrl + '&timestamp=' + timestamp + '&sign=' + sign;
        }
      } else {
        // 模式2：模板标签替换为 URL 编码值后拼接（模板自身的换行也压成 %0A）
        let replaced: string = WebhookSender.replaceTags(
          webParams, from, content, title, timestamp, sign, receiveTime, verificationCode,
          (value: string): string => encodeURIComponent(value)
        );
        replaced = replaced.split('\n').join('%0A');
        requestUrl = replaced.startsWith('/')
          ? requestUrl + replaced
          : requestUrl + (requestUrl.includes('?') ? '&' : '?') + replaced;
      }
    } else if (webParams.startsWith('{')) {
      // 模式3：JSON 报文——标签替换为 JSON 转义值（不含首尾引号）
      bodyStr = WebhookSender.replaceTags(
        webParams, from, content, title, timestamp, sign, receiveTime, verificationCode,
        (value: string): string => WebhookSender.escapeJson(value)
      );
      contentType = 'application/json; charset=utf-8';
    } else {
      // 模式4：表单模式——模板为空时退回默认表单
      let params: string = webParams;
      if (params.length === 0) {
        params = 'from=[from]&content=[content]&timestamp=[timestamp]';
        if (sign.length > 0) {
          params = params + '&sign=[sign]';
        }
      }
      const replaced: string = WebhookSender.replaceTags(
        params, from, content, title, timestamp, sign, receiveTime, verificationCode,
        (value: string): string => value
      );
      const pairs: string[] = replaced.split('&');
      const encodedPairs: string[] = [];
      for (let i = 0; i < pairs.length; i++) {
        const sepIdx: number = pairs[i].indexOf('=');
        if (sepIdx >= 0) {
          const key: string = pairs[i].substring(0, sepIdx).trim();
          const value: string = pairs[i].substring(sepIdx + 1).trim();
          if (key.length > 0) {
            encodedPairs.push(key + '=' + encodeURIComponent(value));
          }
        }
      }
      bodyStr = encodedPairs.join('&');
    }

    const extraHeaders = WebhookSender.parseHeaders(server.webhookHeaders);
    if (extraHeaders === undefined) {
      result.message = '自定义 Headers 不是合法的 JSON 对象';
      Logger.error(result.message);
      return result;
    }

    const httpResult = await HttpUtil.request(
      method, requestUrl, bodyStr, contentType,
      extraHeaders ?? undefined
    );
    result.responseCode = httpResult.responseCode;
    result.responseBody = httpResult.responseBody;
    result.errorCode = httpResult.errorCode;

    if (!httpResult.success) {
      result.success = false;
      result.message = httpResult.errorCode !== -1
        ? 'Webhook 网络请求失败: ' + httpResult.errorMessage
        : 'Webhook 服务器返回错误: ' + String(httpResult.responseCode);
      Logger.error(result.message, result.responseBody);
      return result;
    }

    // 配置了成功关键字时：HTTP 2xx 且响应体包含关键字才算成功（HTTP 2xx ≠ 成功）
    if (server.webhookResponse.length > 0 &&
      !httpResult.responseBody.includes(server.webhookResponse)) {
      result.success = false;
      result.message = 'Webhook 响应未包含成功关键字: ' + server.webhookResponse;
      Logger.error(result.message, result.responseBody);
      return result;
    }

    result.success = true;
    result.message = 'Webhook 推送成功';
    Logger.info('Webhook push success');
    return result;
  }

  /** 请求方式字面值 → HTTP 方法枚举；未知值回落 POST */
  private static mapMethod(method: string): http.RequestMethod {
    if (method === 'GET') {
      return http.RequestMethod.GET;
    }
    if (method === 'PUT') {
      return http.RequestMethod.PUT;
    }
    if (method === 'PATCH') {
      return http.RequestMethod.PATCH;
    }
    return http.RequestMethod.POST;
  }

  /**
   * 解析自定义请求头 JSON。
   * @returns 空配置返回 null（不附加）；解析出错返回 undefined（配置错误，调用方整次失败）；
   *          合法 JSON 返回请求头对象（仅收字符串值，非字符串值跳过）。
   */
  private static parseHeaders(
    headerJson: string
  ): Record<string, string> | null | undefined {
    const trimmed: string = headerJson.trim();
    if (trimmed.length === 0) {
      return null;
    }
    try {
      const obj = JSON.parse(trimmed) as Record<string, Object>;
      const headers: Record<string, string> = {};
      const keys = Object.keys(obj);
      for (let i = 0; i < keys.length; i++) {
        const value: Object | undefined = obj[keys[i]];
        if (typeof value === 'string') {
          headers[keys[i]] = value as string;
        }
      }
      return headers;
    } catch (e) {
      Logger.error('Webhook 自定义 Headers 解析失败');
      return undefined;
    }
  }

  /**
   * 批量替换模板标签。transform 决定值的编码方式：
   * GET 模式传 encodeURIComponent、JSON 模式传 escapeJson、表单模式传恒等函数。
   * [timestamp] / [sign] 不经 transform（时间戳为纯数字、sign 已在计算时 URL 编码）。
   */
  private static replaceTags(
    template: string,
    from: string,
    content: string,
    title: string,
    timestamp: string,
    sign: string,
    receiveTime: string,
    verificationCode: string,
    transform: (value: string) => string
  ): string {
    let out: string = template;
    out = out.split('[from]').join(transform(from));
    out = out.split('[content]').join(transform(content));
    out = out.split('[msg]').join(transform(content));
    out = out.split('[org_content]').join(transform(content));
    out = out.split('[title]').join(transform(title));
    out = out.split('[verification_code]').join(transform(verificationCode));
    out = out.split('[card_slot]').join(transform(title));
    out = out.split('[device_mark]').join(transform(WEBHOOK_DEVICE_MARK));
    out = out.split('[app_version]').join(transform(WEBHOOK_APP_VERSION));
    out = out.split('[receive_time]').join(transform(receiveTime));
    out = out.split('[timestamp]').join(timestamp);
    out = out.split('[sign]').join(sign);
    return out;
  }

  /** JSON 字符串转义（保留内部转义、去掉首尾引号），对齐 SmsForwarder 的 escapeJson */
  private static escapeJson(value: string): string {
    const encoded: string = JSON.stringify(value);
    return encoded.length >= 2 ? encoded.substring(1, encoded.length - 1) : encoded;
  }

  /** 当前时间格式化为 yyyy-MM-dd HH:mm:ss（[receive_time] 标签取值） */
  private static formatNow(): string {
    const d: Date = new Date();
    return d.getFullYear() + '-' + WebhookSender.pad2(d.getMonth() + 1) + '-' +
      WebhookSender.pad2(d.getDate()) + ' ' + WebhookSender.pad2(d.getHours()) + ':' +
      WebhookSender.pad2(d.getMinutes()) + ':' + WebhookSender.pad2(d.getSeconds());
  }

  private static pad2(value: number): string {
    return value < 10 ? '0' + value : '' + value;
  }
}
