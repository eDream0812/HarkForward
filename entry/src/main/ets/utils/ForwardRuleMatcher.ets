import { PushServer } from '../models/PushServer';
import {
  ForwardRule,
  RuleCombineMode,
  RuleCondition,
  RuleField,
  RuleMatchMode
} from '../models/ForwardRule';
import { Logger } from './Logger';

/** 规则匹配输入：通知抽取结果的最小快照 */
export class ForwardRuleInput {
  bundleName: string = '';
  appName: string = '';
  title: string = '';
  body: string = '';
  additionalText: string = '';
}

/** 规则匹配结果：targetServerIds 已按当前可用服务器过滤并去重 */
export class ForwardRuleMatchResult {
  matched: boolean = false;
  targetServerIds: string[] = [];
  matchedRuleNames: string[] = [];
  reason: string = '';
}

/**
 * 通知转发规则匹配引擎。
 *
 * 纯内存计算，不做 IO；扩展进程在发送前调用一次。
 * 多规则命中时取目标服务器并集（用户选择的“多重匹配”语义）。
 */
export class ForwardRuleMatcher {
  static match(
    rules: ForwardRule[],
    input: ForwardRuleInput,
    enabledServers: PushServer[]
  ): ForwardRuleMatchResult {
    const result = new ForwardRuleMatchResult();
    let enabledRuleCount: number = 0;
    const targetIds: string[] = [];
    const enabledServerIds: string[] = [];
    for (let i = 0; i < enabledServers.length; i++) {
      enabledServerIds.push(enabledServers[i].id);
    }

    for (let i = 0; i < rules.length; i++) {
      const rule: ForwardRule = rules[i];
      if (!rule.enabled) {
        continue;
      }
      enabledRuleCount++;
      if (!ForwardRuleMatcher.matchRule(rule, input)) {
        continue;
      }
      result.matchedRuleNames.push(rule.name.length > 0 ? rule.name : '未命名规则');
      if (rule.targetAllServers) {
        for (let s = 0; s < enabledServerIds.length; s++) {
          ForwardRuleMatcher.addUnique(targetIds, enabledServerIds[s]);
        }
      } else {
        for (let s = 0; s < rule.targetServerIds.length; s++) {
          const id: string = rule.targetServerIds[s];
          if (enabledServerIds.indexOf(id) >= 0) {
            ForwardRuleMatcher.addUnique(targetIds, id);
          }
        }
      }
    }

    if (enabledRuleCount === 0) {
      result.reason = '未配置启用的转发规则';
      return result;
    }
    if (result.matchedRuleNames.length === 0) {
      result.reason = '未命中任何转发规则';
      return result;
    }
    if (targetIds.length === 0) {
      result.reason = '命中的规则未指定可用服务器';
      return result;
    }

    result.matched = true;
    result.targetServerIds = targetIds;
    return result;
  }

  /** 规则测试入口：忽略 enabled，只判断条件是否命中（供规则卡片“测试”使用） */
  static testRule(rule: ForwardRule, input: ForwardRuleInput): boolean {
    return ForwardRuleMatcher.matchRule(rule, input);
  }

  private static matchRule(rule: ForwardRule, input: ForwardRuleInput): boolean {
    if (rule.conditions.length === 0) {
      return true;
    }
    const isAny: boolean = rule.combineMode === RuleCombineMode.ANY;
    for (let i = 0; i < rule.conditions.length; i++) {
      const hit: boolean = ForwardRuleMatcher.matchCondition(rule.conditions[i], input);
      if (isAny && hit) {
        return true;
      }
      if (!isAny && !hit) {
        return false;
      }
    }
    return !isAny;
  }

  private static matchCondition(condition: RuleCondition, input: ForwardRuleInput): boolean {
    const pattern: string = condition.value.trim();
    if (pattern.length === 0) {
      return false;
    }
    const haystack: string = ForwardRuleMatcher.fieldValue(condition.field, input);
    if (condition.mode === RuleMatchMode.REGEX) {
      try {
        return new RegExp(pattern, 'i').test(haystack);
      } catch (e) {
        Logger.warn(`规则正则无效，按不匹配处理: ${pattern}`, e);
        return false;
      }
    }

    const source: string = haystack.toLowerCase();
    const needle: string = pattern.toLowerCase();
    if (condition.mode === RuleMatchMode.CONTAINS) {
      return source.indexOf(needle) >= 0;
    }
    if (condition.mode === RuleMatchMode.NOT_CONTAINS) {
      return source.indexOf(needle) < 0;
    }
    if (condition.mode === RuleMatchMode.EQUALS) {
      return source === needle;
    }
    if (condition.mode === RuleMatchMode.NOT_EQUALS) {
      return source !== needle;
    }
    if (condition.mode === RuleMatchMode.STARTS_WITH) {
      return source.startsWith(needle);
    }
    if (condition.mode === RuleMatchMode.ENDS_WITH) {
      return source.endsWith(needle);
    }
    return false;
  }

  private static fieldValue(field: string, input: ForwardRuleInput): string {
    if (field === RuleField.APP_NAME) {
      return input.appName;
    }
    if (field === RuleField.BUNDLE_NAME) {
      return input.bundleName;
    }
    if (field === RuleField.TITLE) {
      return input.title;
    }
    if (field === RuleField.BODY) {
      return input.body;
    }
    if (field === RuleField.ADDITIONAL_TEXT) {
      return input.additionalText;
    }
    return '';
  }

  private static addUnique(list: string[], id: string): void {
    if (id.length > 0 && list.indexOf(id) < 0) {
      list.push(id);
    }
  }
}
