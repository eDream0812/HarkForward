import { BarkMessageParams } from './BarkMessageParams';

/** 单个目标服务器的渲染结果（规则/服务器/全局模板可能不同） */
export class OfflineQueuePayload {
  serverId: string = '';
  title: string = '';
  body: string = '';
  /** true 表示标题仍需 BarkSender 自动加 [应用名] 前缀 */
  prefixAppName: boolean = true;
  /** 渲染时提取到的验证码，补发时供 Webhook Params 的 [verification_code] 使用 */
  verificationCode: string = '';
  /** 已按当前通知渲染的 Bark 扩展参数；旧队列项没有该字段时由发送端按服务器配置回退 */
  barkParams: BarkMessageParams | null = null;

  toObject(): Record<string, Object> {
    const obj: Record<string, Object> = {
      'serverId': this.serverId,
      'title': this.title,
      'body': this.body,
      'prefixAppName': this.prefixAppName,
      'verificationCode': this.verificationCode
    };
    if (this.barkParams !== null) {
      obj['barkParams'] = this.barkParams.toObject();
    }
    return obj;
  }

  static fromObject(obj: Record<string, Object>): OfflineQueuePayload {
    const payload = new OfflineQueuePayload();
    payload.serverId = (obj['serverId'] as string) ?? payload.serverId;
    payload.title = (obj['title'] as string) ?? payload.title;
    payload.body = (obj['body'] as string) ?? payload.body;
    payload.prefixAppName = (obj['prefixAppName'] as boolean) ?? payload.prefixAppName;
    payload.verificationCode = (obj['verificationCode'] as string) ?? payload.verificationCode;
    const rawBarkParams = obj['barkParams'] as Record<string, Object> | undefined;
    if (rawBarkParams !== undefined) {
      payload.barkParams = BarkMessageParams.fromObject(rawBarkParams);
    }
    return payload;
  }
}

/**
 * 离线补发队列项。
 *
 * 熄屏/休眠期间设备侧网络不可用（表现为 DNS 解析失败 2300006），
 * 此时无论重试多少次都发不出去。这类通知会被记入本队列，
 * 待下次有网时（下一条通知唤醒扩展进程、或用户回到前台）自动补发。
 *
 * 注意：本类只承载「重发所需的最小数据 + 队列元信息」，不含 UI 呈现。
 */
export class OfflineQueueItem {
  /** 对应历史记录的 id，用于补发成功后回填状态 */
  recordId: string = '';
  pushTitle: string = '';
  pushBody: string = '';
  appName: string = '';
  /**
   * 待发送的目标服务器 id。
   *
   * write-ahead 之后语义变了：发送前登记**全部**目标服务器，
   * 发送结束由 settle() 收敛为「仍未成功的那部分」，全部成功则整条摘除。
   * 字段名沿用 failedServerIds 是为了兼容已落盘的旧数据。
   */
  failedServerIds: string[] = [];
  /** 入队时间戳（ms） */
  enqueueTime: number = 0;
  /** 已重试次数 */
  retryCount: number = 0;
  /** 过期时间戳（ms），超过则不再补发 */
  expiryTime: number = 0;
  /**
   * 「发送中」标记时间戳（ms），0 表示当前没有流程在发它。
   *
   * write-ahead 的关键字段：发送前先落盘并置位，发送结束再清除。
   * 进程在发送途中被系统回收时，该值会留在磁盘上，
   * 下次 flush 超过 OFFLINE_INFLIGHT_TIMEOUT_MS 后即可判定「上一轮确实中断了」并重发。
   */
  inflightSince: number = 0;
  /** 最早可补发时间戳（ms），0 表示无冷却。条目被保留待补时由 settle 置位，
   *  防止「刚判网络失败 → 同轮 flush 秒级重发」造成的近乎同时双投递。 */
  earliestRetryAt: number = 0;
  /** 按服务器渲染后的标题/正文；旧队列项没有该字段时回退 pushTitle/pushBody */
  payloads: OfflineQueuePayload[] = [];

  static fromRecord(
    recordId: string,
    pushTitle: string,
    pushBody: string,
    appName: string,
    failedServerIds: string[],
    ttlMs: number,
    payloads: OfflineQueuePayload[] = []
  ): OfflineQueueItem {
    const item = new OfflineQueueItem();
    item.recordId = recordId;
    item.pushTitle = pushTitle;
    item.pushBody = pushBody;
    item.appName = appName;
    item.failedServerIds = failedServerIds;
    item.enqueueTime = Date.now();
    item.retryCount = 0;
    item.expiryTime = item.enqueueTime + ttlMs;
    item.inflightSince = 0;
    item.payloads = payloads;
    return item;
  }

  toObject(): Record<string, Object> {
    return {
      'recordId': this.recordId,
      'pushTitle': this.pushTitle,
      'pushBody': this.pushBody,
      'appName': this.appName,
      'failedServerIds': this.failedServerIds,
      'enqueueTime': this.enqueueTime,
      'retryCount': this.retryCount,
      'expiryTime': this.expiryTime,
      'inflightSince': this.inflightSince,
      'earliestRetryAt': this.earliestRetryAt,
      'payloads': OfflineQueueItem.payloadsToObjects(this.payloads)
    };
  }

  private static payloadsToObjects(payloads: OfflineQueuePayload[]): Record<string, Object>[] {
    const out: Record<string, Object>[] = [];
    for (let i = 0; i < payloads.length; i++) {
      out.push(payloads[i].toObject());
    }
    return out;
  }

  static fromObject(obj: Record<string, Object>): OfflineQueueItem {
    const item = new OfflineQueueItem();
    item.recordId = (obj['recordId'] as string) ?? item.recordId;
    item.pushTitle = (obj['pushTitle'] as string) ?? item.pushTitle;
    item.pushBody = (obj['pushBody'] as string) ?? item.pushBody;
    item.appName = (obj['appName'] as string) ?? item.appName;
    item.failedServerIds = (obj['failedServerIds'] as string[]) ?? item.failedServerIds;
    item.enqueueTime = (obj['enqueueTime'] as number) ?? item.enqueueTime;
    item.retryCount = (obj['retryCount'] as number) ?? item.retryCount;
    item.expiryTime = (obj['expiryTime'] as number) ?? item.expiryTime;
    // 旧版本队列项没有该字段，默认 0 即可（视为「无流程在发」）
    item.inflightSince = (obj['inflightSince'] as number) ?? 0;
    // 旧版本队列项没有该字段，默认 0 即可（视为「无冷却，立即可补」）
    item.earliestRetryAt = (obj['earliestRetryAt'] as number) ?? 0;
    const rawPayloads = obj['payloads'] as Object[] | undefined;
    if (rawPayloads && Array.isArray(rawPayloads)) {
      const payloads: OfflineQueuePayload[] = [];
      for (let i = 0; i < rawPayloads.length; i++) {
        payloads.push(OfflineQueuePayload.fromObject(rawPayloads[i] as Record<string, Object>));
      }
      item.payloads = payloads;
    }
    return item;
  }
}
