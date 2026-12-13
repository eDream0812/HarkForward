import { Logger } from '../utils/Logger';

/**
 * 规则匹配字段字面值的唯一真相。
 *
 * 字段名直接对应通知抽取结果，匹配引擎按 switch 取值，禁止动态属性访问。
 */
export class RuleField {
  static readonly APP_NAME: string = 'appName';
  static readonly BUNDLE_NAME: string = 'bundleName';
  static readonly TITLE: string = 'title';
  static readonly BODY: string = 'body';
  static readonly ADDITIONAL_TEXT: string = 'additionalText';
  /** 短信发送号码（来自短信通知标题） */
  static readonly SENDER: string = 'sender';
  /** 来电号码 */
  static readonly CALLER: string = 'caller';
}

/** 规则来源类型：应用通知 / 短信 / 通话 */
export class RuleType {
  static readonly APP: string = 'app';
  static readonly SMS: string = 'sms';
  static readonly CALL: string = 'call';
}

/** 通话事件类型（规则可多选；空表示全部） */
export class CallEventType {
  static readonly INCOMING: string = 'incoming';
  static readonly OUTGOING: string = 'outgoing';
  static readonly ANSWERED: string = 'answered';
  static readonly HANGUP: string = 'hangup';
  static readonly MISSED: string = 'missed';
}

/** 规则匹配方式字面值的唯一真相（与界面下拉选项顺序解耦） */
export class RuleMatchMode {
  static readonly CONTAINS: string = 'contains';
  static readonly NOT_CONTAINS: string = 'notContains';
  static readonly EQUALS: string = 'equals';
  static readonly NOT_EQUALS: string = 'notEquals';
  static readonly STARTS_WITH: string = 'startsWith';
  static readonly ENDS_WITH: string = 'endsWith';
  static readonly REGEX: string = 'regex';
}

/** 规则内多条件的组合方式 */
export class RuleCombineMode {
  static readonly ALL: string = 'all';
  static readonly ANY: string = 'any';
}

/**
 * 单条匹配条件。
 *
 * id 仅用于 ForEach 键：删除中间条件后避免输入框与数据错绑。
 */
@ObservedV2
export class RuleCondition {
  @Trace id: string = '';
  @Trace field: string = RuleField.BODY;
  @Trace mode: string = RuleMatchMode.CONTAINS;
  @Trace value: string = '';

  constructor() {
    this.id = RuleCondition.generateId();
  }

  static generateId(): string {
    return `cond_${Date.now()}_${Math.floor(Math.random() * 100000)}`;
  }

  toJson(): string {
    return `{"id":${JSON.stringify(this.id)},"field":${JSON.stringify(this.field)},` +
      `"mode":${JSON.stringify(this.mode)},"value":${JSON.stringify(this.value)}}`;
  }

  static fromJson(jsonStr: string): RuleCondition {
    try {
      const obj = JSON.parse(jsonStr) as Record<string, Object>;
      const condition = new RuleCondition();
      condition.id = (obj['id'] as string) ?? condition.id;
      condition.field = (obj['field'] as string) ?? condition.field;
      condition.mode = (obj['mode'] as string) ?? condition.mode;
      condition.value = (obj['value'] as string) ?? condition.value;
      return condition;
    } catch (e) {
      Logger.error('RuleCondition.fromJson 解析失败，返回默认条件', e);
      return new RuleCondition();
    }
  }
}

/**
 * 通知转发规则。
 *
 * 目标服务器支持两种模式：
 * - targetAllServers=true：跟随当前全部可用服务器（新增服务器自动生效）；
 * - targetAllServers=false：只发给 targetServerIds 中仍可用的服务器。
 */
@ObservedV2
export class ForwardRule {
  @Trace id: string = '';
  @Trace name: string = '';
  @Trace enabled: boolean = true;
  @Trace ruleType: string = RuleType.APP;
  @Trace combineMode: string = RuleCombineMode.ALL;
  @Trace conditions: RuleCondition[] = [];
  @Trace targetAllServers: boolean = false;
  @Trace targetServerIds: string[] = [];
  /** 规则级标题模板（优先级最高；空则回退服务器/全局/默认） */
  @Trace titleTemplate: string = '';
  /** 规则级正文模板（优先级最高；空则回退服务器/全局/默认） */
  @Trace bodyTemplate: string = '';
  /** 短信规则专用：命中后只转发平台名 + 验证码 */
  @Trace codeOnly: boolean = false;
  /** 通话规则专用：要转发的事件类型；空表示全部 */
  @Trace callTypes: string[] = [];

  constructor() {
    this.id = ForwardRule.generateId();
  }

  static generateId(): string {
    return `rule_${Date.now()}_${Math.floor(Math.random() * 100000)}`;
  }

  toJson(): string {
    const conditionJsons: string[] = [];
    for (let i = 0; i < this.conditions.length; i++) {
      conditionJsons.push(this.conditions[i].toJson());
    }
    return `{"id":${JSON.stringify(this.id)},"name":${JSON.stringify(this.name)},` +
      `"enabled":${this.enabled},"ruleType":${JSON.stringify(this.ruleType)},` +
      `"combineMode":${JSON.stringify(this.combineMode)},` +
      `"conditions":[${conditionJsons.join(',')}],` +
      `"targetAllServers":${this.targetAllServers},` +
      `"targetServerIds":${JSON.stringify(this.targetServerIds)},` +
      `"titleTemplate":${JSON.stringify(this.titleTemplate)},` +
      `"bodyTemplate":${JSON.stringify(this.bodyTemplate)},` +
      `"codeOnly":${this.codeOnly},"callTypes":${JSON.stringify(this.callTypes)}}`;
  }

  static fromJson(jsonStr: string): ForwardRule {
    try {
      const obj = JSON.parse(jsonStr) as Record<string, Object>;
      const rule = new ForwardRule();
      rule.id = (obj['id'] as string) ?? rule.id;
      rule.name = (obj['name'] as string) ?? rule.name;
      rule.enabled = (obj['enabled'] as boolean) ?? rule.enabled;
      rule.ruleType = (obj['ruleType'] as string) ?? rule.ruleType;
      rule.combineMode = (obj['combineMode'] as string) ?? rule.combineMode;
      rule.targetAllServers = (obj['targetAllServers'] as boolean) ?? rule.targetAllServers;
      rule.targetServerIds = (obj['targetServerIds'] as string[]) ?? rule.targetServerIds;
      rule.titleTemplate = (obj['titleTemplate'] as string) ?? rule.titleTemplate;
      rule.bodyTemplate = (obj['bodyTemplate'] as string) ?? rule.bodyTemplate;
      rule.codeOnly = (obj['codeOnly'] as boolean) ?? rule.codeOnly;
      rule.callTypes = (obj['callTypes'] as string[]) ?? rule.callTypes;

      const rawConditions = obj['conditions'] as Object[] | undefined;
      if (rawConditions && Array.isArray(rawConditions)) {
        const conditions: RuleCondition[] = [];
        for (let i = 0; i < rawConditions.length; i++) {
          conditions.push(RuleCondition.fromJson(JSON.stringify(rawConditions[i])));
        }
        rule.conditions = conditions;
      }
      return rule;
    } catch (e) {
      Logger.error('ForwardRule.fromJson 解析失败，返回空规则', e);
      return new ForwardRule();
    }
  }

  clone(): ForwardRule {
    return ForwardRule.fromJson(this.toJson());
  }
}
