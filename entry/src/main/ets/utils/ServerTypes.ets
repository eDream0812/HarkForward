/**
 * 推送服务器类型：单一真相
 *
 * SERVER_TYPES 是「支持哪些类型」的唯一来源，ServerSheet 的下拉选项、
 * ServerDraft 的索引换算、ServerStore 的过滤均基于它派生。
 * 新增类型时，只要在此处补一行，并补一张信息表（见下表）即可。
 */
/**
 * 服务器类型字面值的唯一真相。
 *
 * 历史上 'bark' / 'ntfy' 这类裸字符串散落在 6 个文件约 46 处与 `.type === 'xxx'` 硬比较，
 * 新增一种类型要改 46 处、漏一处就静默走错分支（且编译期零报错）。
 * 现在只有本类是真相，其余一律通过 `ServerType.XXX` 或 `isXxxType()` / `server.isXxx()` 引用。
 */
export class ServerType {
  static readonly BARK: string = 'bark';
  static readonly HOTIFY: string = 'hotify';
  static readonly NTFY: string = 'ntfy';
  static readonly DINGTALK: string = 'dingtalk';
  static readonly FEISHU: string = 'feishu';
  static readonly FEISHU_APP: string = 'feishu_app';
  static readonly GGSUPER: string = 'ggsuper';
  static readonly WECOM_ROBOT: string = 'wecom_robot';
  static readonly WECOM_APP: string = 'wecom_app';
  static readonly WEBHOOK: string = 'webhook';
  static readonly EMAIL: string = 'email';
}

/**
 * 类型清单——由 ServerType 派生，**顺序即 ServerDraft 的索引契约**。
 *
 * 索引会被落盘（ServerDraft 按索引存取），所以顺序一旦变动，
 * 已保存的服务器配置会被错位解读成另一种类型。新增类型只能**追加到末尾**。
 */
export const SERVER_TYPES: string[] = [
  ServerType.BARK,
  ServerType.HOTIFY,
  ServerType.NTFY,
  ServerType.DINGTALK,
  ServerType.FEISHU,
  ServerType.FEISHU_APP,
  ServerType.GGSUPER,
  ServerType.WECOM_ROBOT,
  ServerType.WECOM_APP,
  ServerType.WEBHOOK,
  ServerType.EMAIL
];

/** 类型判定谓词——给只持有 type 字符串、没有 PushServer/ServerDraft 实例的调用方用。
 *  PushServer / ServerDraft 各自提供了同义的实例方法（isBark() 等），优先用实例方法。 */
export function isBarkType(type: string): boolean { return type === ServerType.BARK; }
export function isHotifyType(type: string): boolean { return type === ServerType.HOTIFY; }
export function isNtfyType(type: string): boolean { return type === ServerType.NTFY; }
export function isDingtalkType(type: string): boolean { return type === ServerType.DINGTALK; }
export function isFeishuType(type: string): boolean { return type === ServerType.FEISHU; }
export function isFeishuAppType(type: string): boolean { return type === ServerType.FEISHU_APP; }
export function isGgsuperType(type: string): boolean { return type === ServerType.GGSUPER; }
export function isWecomRobotType(type: string): boolean { return type === ServerType.WECOM_ROBOT; }
export function isWecomAppType(type: string): boolean { return type === ServerType.WECOM_APP; }
export function isWebhookType(type: string): boolean { return type === ServerType.WEBHOOK; }
export function isEmailType(type: string): boolean { return type === ServerType.EMAIL; }

/**
 * GGSuper 官方服务地址——该渠道**不接受自建地址**。
 * 选中 ggsuper 类型时 serverUrl 恒为此值，用户只需填 Token；
 * ServerDraft.toServer 与 PushServer.fromJson 是两处强制落点，
 * 用于覆盖历史数据里残留的自定义地址。
 */
export const GGSUPER_OFFICIAL_URL: string = 'http://www.ggsuper.com.cn';

// 以下两张表的**键**只能用字面量（Record 字面量的键不接受常量），
// 它们必须与 ServerType 的取值保持一致——改 ServerType 时同步改这里。
// 值（显示名）则无所谓。

/** 类型 → 显示名。未登记的类型回落到原始 type，不伪装成别的渠道 */
const DISPLAY_NAMES: Record<string, string> = {
  'bark': 'Bark',
  'hotify': 'Hotify',
  'ntfy': 'ntfy',
  'dingtalk': '钉钉',
  'feishu': '飞书',
  'feishu_app': '飞书应用',
  'ggsuper': '全能消息',
  'wecom_robot': '企业微信',
  'wecom_app': '企业微信应用',
  'webhook': 'Webhook',
  'email': '邮箱'
};

/** 类型 → 副标题（用于列表说明） */
const SUBTITLES: Record<string, string> = {
  'bark': 'Bark 推送服务器',
  'hotify': 'Hotify 推送服务器',
  'ntfy': 'ntfy 推送服务器',
  'dingtalk': '钉钉群机器人',
  'feishu': '飞书群机器人',
  'feishu_app': '飞书应用消息',
  'ggsuper': '全能消息推送服务',
  'wecom_robot': '企业微信群机器人',
  'wecom_app': '企业微信自建应用消息',
  'webhook': '通用 Webhook 转发',
  'email': '邮件转发（SMTP）'
};

export function serverTypeDisplayName(type: string): string {
  return DISPLAY_NAMES[type] ?? type;
}

export function serverTypeSubtitle(type: string): string {
  return SUBTITLES[type] ?? '';
}

/**
 * 类型 → 角标色。
 *
 * 保留 if 链而非顶部 Record：$r() 资源引用需保持函数内求值，
 * 避免模块加载期提前解析资源。
 */
export function serverTypeBadgeColor(type: string): ResourceColor {
  if (isBarkType(type)) return $r('app.color.primary');
  if (isHotifyType(type)) return '#FF9800';
  if (isNtfyType(type)) return '#9C27B0';
  if (isDingtalkType(type)) return '#0089FF';
  if (isFeishuType(type)) return '#3370FF';
  if (isGgsuperType(type)) return '#009688';
  if (isWecomRobotType(type)) return '#0082FF';
  if (isWecomAppType(type)) return '#0082FF';
  if (isWebhookType(type)) return '#607D8B';
  if (isEmailType(type)) return '#E91E63';
  return '#5E6DFF';
}

export function serverTypeIndexOf(type: string): number {
  const idx = SERVER_TYPES.indexOf(type);
  return idx >= 0 ? idx : 0;
}
