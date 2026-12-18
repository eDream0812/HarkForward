import { RecordStatus } from '../utils/Constants';
import { RuleType } from './ForwardRule';

/**
 * 通知转发记录模型
 * 记录每次转发的通知信息
 *
 * 状态文案/颜色不在此处，见 UiUtils.statusText/statusColor。
 * 但本类确实持有两个**格式化方法**（getFormattedTime / getSummary），被 HistoryTab 直接调用——
 * 即「纯数据模型」的约定已被打破。若后续要严格分层，应把这俩方法迁到 UiUtils，
 * 这里只留原始字段（timestamp / title / content）。
 */
export class NotificationRecord {
  /** 唯一 ID */
  id: string = '';

  /** 来源应用包名 */
  bundleName: string = '';

  /** 来源应用显示名称 */
  appName: string = '';

  /** 来源类型：应用通知 / 短信 / 通话，取值见 RuleType */
  ruleType: string = RuleType.APP;

  /** 通知标题 */
  title: string = '';

  /** 通知正文 */
  body: string = '';

  /** 通知附加文本 */
  additionalText: string = '';

  /** 从通知内容中提取到的验证码；未提取到为空串 */
  verificationCode: string = '';

  /** 通知哈希码（系统分配的唯一标识） */
  hashCode: string = '';

  /** 接收时间（毫秒时间戳） */
  receiveTime: number = 0;

  /** 转发状态，取值见 RecordStatus */
  status: string = RecordStatus.PENDING;

  /** 转发结果消息 */
  statusMessage: string = '';

  /** 推送服务器响应（任意渠道通用，非 Bark 专属） */
  serverResponse: string = '';

  /** 是否被过滤（未转发） */
  isFiltered: boolean = false;

  /** 过滤原因 */
  filterReason: string = '';

  constructor() {
    this.id = `${Date.now()}_${Math.random().toString(36).substring(2, 9)}`;
  }

  /**
   * 获取格式化的接收时间字符串
   */
  getFormattedTime(): string {
    if (this.receiveTime === 0) {
      return '';
    }
    const date = new Date(this.receiveTime);
    const year = date.getFullYear();
    const month = String(date.getMonth() + 1).padStart(2, '0');
    const day = String(date.getDate()).padStart(2, '0');
    const hours = String(date.getHours()).padStart(2, '0');
    const minutes = String(date.getMinutes()).padStart(2, '0');
    const seconds = String(date.getSeconds()).padStart(2, '0');
    return `${year}-${month}-${day} ${hours}:${minutes}:${seconds}`;
  }

  /**
   * 获取摘要文本（用于列表显示）
   */
  getSummary(): string {
    if (this.title && this.body) {
      return `${this.title} - ${this.body}`;
    }
    return this.title || this.body || this.additionalText || '(空通知)';
  }

  /**
   * 序列化为普通对象（用于持久化，字段顺序与 fromObject 对称）
   */
  toObject(): Record<string, Object> {
    const obj: Record<string, Object> = {};
    obj['id'] = this.id;
    obj['bundleName'] = this.bundleName;
    obj['appName'] = this.appName;
    obj['ruleType'] = this.ruleType;
    obj['title'] = this.title;
    obj['body'] = this.body;
    obj['additionalText'] = this.additionalText;
    obj['verificationCode'] = this.verificationCode;
    obj['hashCode'] = this.hashCode;
    obj['receiveTime'] = this.receiveTime;
    obj['status'] = this.status;
    obj['statusMessage'] = this.statusMessage;
    obj['serverResponse'] = this.serverResponse;
    obj['isFiltered'] = this.isFiltered;
    obj['filterReason'] = this.filterReason;
    return obj;
  }

  /**
   * 从普通对象构造
   */
  static fromObject(obj: Record<string, Object>): NotificationRecord {
    const record = new NotificationRecord();
    record.id = (obj['id'] as string) ?? record.id;
    record.bundleName = (obj['bundleName'] as string) ?? record.bundleName;
    record.appName = (obj['appName'] as string) ?? record.appName;
    // 旧版本没有来源类型字段，按应用通知兼容读取
    record.ruleType = (obj['ruleType'] as string) ?? record.ruleType;
    record.title = (obj['title'] as string) ?? record.title;
    record.body = (obj['body'] as string) ?? record.body;
    record.additionalText = (obj['additionalText'] as string) ?? record.additionalText;
    record.verificationCode = (obj['verificationCode'] as string) ?? record.verificationCode;
    record.hashCode = (obj['hashCode'] as string) ?? record.hashCode;
    record.receiveTime = (obj['receiveTime'] as number) ?? record.receiveTime;
    record.status = (obj['status'] as string) ?? record.status;
    record.statusMessage = (obj['statusMessage'] as string) ?? record.statusMessage;
    // 兼容旧版本的 barkResponse 键名：新键优先，都没有才回落到默认值
    record.serverResponse = (obj['serverResponse'] as string) ??
      (obj['barkResponse'] as string) ?? record.serverResponse;
    record.isFiltered = (obj['isFiltered'] as boolean) ?? record.isFiltered;
    record.filterReason = (obj['filterReason'] as string) ?? record.filterReason;
    return record;
  }
}
