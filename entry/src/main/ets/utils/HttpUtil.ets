import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from './Logger';

/** 统一 HTTP 超时（连接 + 读取），毫秒。
 *  从 10s 压缩到 8s：5 次重试下控制单渠道最坏耗时，避免拖垮扩展进程存活窗口。 */
export const HTTP_TIMEOUT_MS: number = 8000;

/** 单次 HTTP POST 的传输层结果（不含业务语义） */
export interface HttpPostResult {
  /** HTTP 状态码是否 2xx */
  success: boolean;
  responseCode: number;
  responseBody: string;
  /** 传输层错误码；-1 表示无错误 */
  errorCode: number;
  errorMessage: string;
}

/**
 * HTTP 请求统一封装。
 *
 * 收敛原先散落在 BarkSender / DingTalkSender / FeishuSender 中重复 5 遍的
 * `createHttp` + `request` + `finally destroy` + 硬编码 10000 超时 + `200 && < 300` 判定。
 */
export class HttpUtil {
  /** 判定 HTTP 状态码是否成功（2xx） */
  static isHttpSuccess(responseCode: number): boolean {
    return responseCode >= 200 && responseCode < 300;
  }

  /**
   * 发送 POST 请求（JSON 或表单体）。
   *
   * @param url 完整请求地址
   * @param bodyStr 已序列化的请求体字符串
   * @param contentType Content-Type 请求头
   * @param extraHeaders 额外请求头（如 Authorization），可选
   * @param timeoutMs 超时覆盖值（ms），可选；省略时取 HTTP_TIMEOUT_MS
   */
  static async post(
    url: string,
    bodyStr: string,
    contentType: string,
    extraHeaders?: Record<string, string>,
    timeoutMs?: number
  ): Promise<HttpPostResult> {
    const out: HttpPostResult = {
      success: false,
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      errorMessage: ''
    };

    const headers: Record<string, string> = { 'Content-Type': contentType };
    if (extraHeaders) {
      const keys = Object.keys(extraHeaders);
      for (let i = 0; i < keys.length; i++) {
        headers[keys[i]] = extraHeaders[keys[i]];
      }
    }

    const httpRequest = http.createHttp();
    try {
      const response = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: bodyStr,
        connectTimeout: timeoutMs ?? HTTP_TIMEOUT_MS,
        readTimeout: timeoutMs ?? HTTP_TIMEOUT_MS,
        usingCache: false,
        priority: 0,
        expectDataType: http.HttpDataType.STRING
      });

      out.responseCode = response.responseCode;
      out.responseBody = typeof response.result === 'string'
        ? response.result as string
        : JSON.stringify(response.result);
      out.success = HttpUtil.isHttpSuccess(response.responseCode);
      return out;
    } catch (e) {
      const error = e as BusinessError;
      out.success = false;
      out.errorCode = error.code;
      out.errorMessage = HttpUtil.describeNetError(error.code, error.message);
      Logger.error('HTTP POST failed', e);
      return out;
    } finally {
      httpRequest.destroy();
    }
  }

  /**
   * 常见传输层错误码人性化描述：历史记录直接展示给用户，
   * 原始「2300028 - Timeout was reached」对用户不可读。未匹配的码回退原始格式。
   */
  private static describeNetError(code: number, raw: string): string {
    switch (code) {
      case 2300006:
        return `DNS 解析失败（${code}）：网络未就绪或域名有误`;
      case 2300007:
        return `无法连接服务器（${code}）：检查地址端口或网络`;
      case 2300028:
        return `连接超时（${code}）：服务器未在 ${HTTP_TIMEOUT_MS / 1000} 秒内响应，熄屏时系统会冻结后台网络`;
      case 2300052:
        return `网络收发中断（${code}）`;
      case 2300055:
        return `网络连接被重置（${code}）`;
      case 2300056:
        return `网络连接中断（${code}）`;
      default:
        return `${code} - ${raw}`;
    }
  }

  /**
   * 发送任意方法的 HTTP 请求（GET/PUT/PATCH 等）。
   *
   * post() 的泛化版本，供 Webhook（GET/PUT/PATCH）与企业微信 gettoken（GET）使用；
   * 现有 post() 保持不动，避免影响存量调用。
   *
   * @param method HTTP 方法（http.RequestMethod.GET / POST / PUT / PATCH）
   * @param url 完整请求地址
   * @param bodyStr 已序列化的请求体字符串；GET 传空串
   * @param contentType Content-Type 请求头
   * @param extraHeaders 额外请求头（如 Authorization），可选
   * @param timeoutMs 超时覆盖值（ms），可选；省略时取 HTTP_TIMEOUT_MS
   */
  static async request(
    method: http.RequestMethod,
    url: string,
    bodyStr: string,
    contentType: string,
    extraHeaders?: Record<string, string>,
    timeoutMs?: number
  ): Promise<HttpPostResult> {
    const out: HttpPostResult = {
      success: false,
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      errorMessage: ''
    };

    const headers: Record<string, string> = { 'Content-Type': contentType };
    if (extraHeaders) {
      const keys = Object.keys(extraHeaders);
      for (let i = 0; i < keys.length; i++) {
        headers[keys[i]] = extraHeaders[keys[i]];
      }
    }

    const httpRequest = http.createHttp();
    try {
      // GET 请求不携带请求体：extraData 传 undefined
      const options: http.HttpRequestOptions = {
        method: method,
        header: headers,
        connectTimeout: timeoutMs ?? HTTP_TIMEOUT_MS,
        readTimeout: timeoutMs ?? HTTP_TIMEOUT_MS,
        usingCache: false,
        priority: 0,
        expectDataType: http.HttpDataType.STRING
      };
      if (method !== http.RequestMethod.GET && bodyStr.length > 0) {
        options.extraData = bodyStr;
      }
      const response = await httpRequest.request(url, options);

      out.responseCode = response.responseCode;
      out.responseBody = typeof response.result === 'string'
        ? response.result as string
        : JSON.stringify(response.result);
      out.success = HttpUtil.isHttpSuccess(response.responseCode);
      return out;
    } catch (e) {
      const error = e as BusinessError;
      out.success = false;
      out.errorCode = error.code;
      out.errorMessage = HttpUtil.describeNetError(error.code, error.message);
      // 注意：不打完整 URL——gettoken 地址含 corpsecret、Webhook GET 可能含 sign
      Logger.error(`HTTP ${method} failed: ${error.code}`);
      return out;
    } finally {
      httpRequest.destroy();
    }
  }

  /**
   * 读取响应体中的数字业务码字段（如钉钉 errcode、飞书 code）。
   *
   * @returns 字段值；响应体非 JSON、字段缺失或非数字时返回 null
   */
  static parseStatusCode(responseBody: string, field: string): number | null {
    try {
      const obj = JSON.parse(responseBody) as Record<string, Object>;
      const value = obj[field];
      if (typeof value === 'number') {
        return value as number;
      }
      return null;
    } catch (e) {
      Logger.warn(`响应体无法解析为业务码 JSON（字段 ${field}）`);
      return null;
    }
  }

  /**
   * 读取响应体中的字符串字段。
   *
   * 两种「取不到」性质不同，分开处理：
   * - **字段缺失 / 类型不符**：正常流，静默返回 null，由调用方转化为带上下文的错误。
   * - **响应体不是 JSON**（网关返回了 HTML 错误页、空响应等）：异常，必须留一条 debug，
   *   否则「接口挂了但调用方只看到 Invalid token response」时无从判断根因。
   */
  static parseStringField(responseBody: string, field: string): string | null {
    let obj: Record<string, Object>;
    try {
      obj = JSON.parse(responseBody) as Record<string, Object>;
    } catch (e) {
      Logger.debug(`响应体无法解析为 JSON（字段 ${field}）`, e);
      return null;
    }
    const value = obj[field];
    if (typeof value === 'string') {
      return value as string;
    }
    return null;
  }
}
