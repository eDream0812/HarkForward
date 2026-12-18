/**
 * 界面文案与索引契约常量。
 *
 * 集中定义跨文件共用的展示文本与位置契约，避免同一概念在多个文件里
 * 各写一份字面量后静默分叉（历史上过滤选项文案、黑白名单标签均散落多处）。
 */
import { CallEventType, RuleCombineMode, RuleField, RuleMatchMode, RuleType } from '../models/ForwardRule';

/**
 * 转发历史过滤选项。
 * **顺序即索引契约**：0=全部 1=已转发 2=转发失败 3=已过滤。
 * IndexPage 的 SegmentFilterBar 按此顺序渲染按钮，HistoryTab 按此索引过滤。
 */
export const FILTER_OPTIONS: string[] = ['全部', '已转发', '转发失败', '已过滤'];

/** 过滤索引：全部 */
export const FILTER_INDEX_ALL: number = 0;
/** 过滤索引：已转发 */
export const FILTER_INDEX_SUCCESS: number = 1;
/** 过滤索引：转发失败 */
export const FILTER_INDEX_FAILED: number = 2;
/** 过滤索引：已过滤 */
export const FILTER_INDEX_FILTERED: number = 3;

/** 主题模式下拉选项，索引与 SettingsTab.selectedTheme 对应 */
export const THEME_OPTIONS: string[] = ['跟随系统', '浅色', '深色'];

/** 沉浸光感下拉选项，索引与 SettingsTab.selectedMaterial 对应（0=开启 1=关闭） */
export const MATERIAL_OPTIONS: string[] = ['沉浸光感', '关闭'];

// ==================== 转发规则 ====================

/** 规则类型值（分段按钮顺序） */
export const RULE_TYPE_VALUES: string[] = [RuleType.APP, RuleType.SMS, RuleType.CALL];

/** 规则类型显示名（分段按钮文案） */
export const RULE_TYPE_OPTIONS: string[] = ['应用', '短信', '通话'];

/** 应用通知规则匹配字段 */
export const RULE_FIELD_VALUES_APP: string[] = [
  RuleField.APP_NAME,
  RuleField.BUNDLE_NAME,
  RuleField.TITLE,
  RuleField.BODY,
  RuleField.ADDITIONAL_TEXT
];

export const RULE_FIELD_OPTIONS_APP: string[] = [
  '应用名称',
  '应用包名',
  '通知标题',
  '通知内容',
  '附加文本'
];

/** 短信规则匹配字段 */
export const RULE_FIELD_VALUES_SMS: string[] = [RuleField.SENDER, RuleField.BODY];
export const RULE_FIELD_OPTIONS_SMS: string[] = ['发送号码', '短信内容'];

/** 通话事件类型值/显示名 */
export const CALL_EVENT_VALUES: string[] = [
  CallEventType.INCOMING,
  CallEventType.OUTGOING,
  CallEventType.ANSWERED,
  CallEventType.HANGUP,
  CallEventType.MISSED
];
export const CALL_EVENT_OPTIONS: string[] = ['来电', '去电', '接通', '挂断', '未接'];

export function callEventLabel(eventType: string): string {
  const idx: number = CALL_EVENT_VALUES.indexOf(eventType);
  return idx >= 0 ? CALL_EVENT_OPTIONS[idx] : eventType;
}

/** 通话规则匹配字段 */
export const RULE_FIELD_VALUES_CALL: string[] = [RuleField.CALLER];
export const RULE_FIELD_OPTIONS_CALL: string[] = ['来电号码'];

/** 兼容旧引用：应用通知的字段集合 */
export const RULE_FIELD_VALUES: string[] = RULE_FIELD_VALUES_APP;
export const RULE_FIELD_OPTIONS: string[] = RULE_FIELD_OPTIONS_APP;

/** 规则匹配方式值（顺序与 RULE_MODE_OPTIONS 对应） */
export const RULE_MODE_VALUES: string[] = [
  RuleMatchMode.CONTAINS,
  RuleMatchMode.NOT_CONTAINS,
  RuleMatchMode.EQUALS,
  RuleMatchMode.NOT_EQUALS,
  RuleMatchMode.STARTS_WITH,
  RuleMatchMode.ENDS_WITH,
  RuleMatchMode.REGEX
];

/** 规则匹配方式显示名 */
export const RULE_MODE_OPTIONS: string[] = [
  '包含',
  '不包含',
  '等于',
  '不等于',
  '以…开头',
  '以…结尾',
  '正则'
];

/** 规则内多条件组合方式值 */
export const RULE_COMBINE_VALUES: string[] = [RuleCombineMode.ALL, RuleCombineMode.ANY];

/** 规则内多条件组合方式显示名 */
export const RULE_COMBINE_OPTIONS: string[] = ['全部条件满足（且）', '任一条件满足（或）'];

export function ruleTypeLabel(ruleType: string): string {
  const idx: number = RULE_TYPE_VALUES.indexOf(ruleType);
  return idx >= 0 ? RULE_TYPE_OPTIONS[idx] : RULE_TYPE_OPTIONS[0];
}

export function ruleTypeIndex(ruleType: string): number {
  const idx: number = RULE_TYPE_VALUES.indexOf(ruleType);
  return idx >= 0 ? idx : 0;
}

export function ruleFieldValuesForType(ruleType: string): string[] {
  if (ruleType === RuleType.SMS) {
    return RULE_FIELD_VALUES_SMS;
  }
  if (ruleType === RuleType.CALL) {
    return RULE_FIELD_VALUES_CALL;
  }
  return RULE_FIELD_VALUES_APP;
}

export function ruleFieldOptionsForType(ruleType: string): string[] {
  if (ruleType === RuleType.SMS) {
    return RULE_FIELD_OPTIONS_SMS;
  }
  if (ruleType === RuleType.CALL) {
    return RULE_FIELD_OPTIONS_CALL;
  }
  return RULE_FIELD_OPTIONS_APP;
}

export function ruleFieldLabel(field: string): string {
  let idx: number = RULE_FIELD_VALUES_APP.indexOf(field);
  if (idx >= 0) {
    return RULE_FIELD_OPTIONS_APP[idx];
  }
  idx = RULE_FIELD_VALUES_SMS.indexOf(field);
  if (idx >= 0) {
    return RULE_FIELD_OPTIONS_SMS[idx];
  }
  idx = RULE_FIELD_VALUES_CALL.indexOf(field);
  if (idx >= 0) {
    return RULE_FIELD_OPTIONS_CALL[idx];
  }
  return field;
}

export function ruleModeLabel(mode: string): string {
  const idx: number = RULE_MODE_VALUES.indexOf(mode);
  return idx >= 0 ? RULE_MODE_OPTIONS[idx] : mode;
}

export function ruleCombineLabel(mode: string): string {
  const idx: number = RULE_COMBINE_VALUES.indexOf(mode);
  return idx >= 0 ? RULE_COMBINE_OPTIONS[idx] : RULE_COMBINE_OPTIONS[0];
}
