import { common } from '@kit.AbilityKit';
import { ForwardRule } from '../models/ForwardRule';
import { PreferencesUtil } from './PreferencesUtil';
import { CallForwardUtil } from './CallForwardUtil';
import { Logger } from './Logger';

/**
 * 转发规则 UI 状态单例。
 *
 * 与 ServerStore 同构：只服务主进程页面，扩展进程直接读 Preferences。
 * 每次修改都替换数组引用，确保 ArkUI V2 观察到变化。
 */
@ObservedV2
export class ForwardRuleStore {
  @Trace rules: ForwardRule[] = [];

  private context: common.UIAbilityContext | null = null;
  private static instance: ForwardRuleStore | null = null;

  private constructor() {}

  static getInstance(): ForwardRuleStore {
    if (!ForwardRuleStore.instance) {
      ForwardRuleStore.instance = new ForwardRuleStore();
    }
    return ForwardRuleStore.instance;
  }

  async init(context: common.UIAbilityContext): Promise<void> {
    if (this.context) {
      return;
    }
    this.context = context;
    await this.reload();
  }

  async reload(): Promise<void> {
    if (!this.context) {
      return;
    }
    this.rules = await PreferencesUtil.getForwardRules(this.context);
    Logger.info(`ForwardRuleStore reloaded: ${this.rules.length} rules`);
  }

  async addRule(rule: ForwardRule): Promise<void> {
    this.rules = [...this.rules, rule];
    await this.persist();
    await this.reconcileCallForward();
    Logger.info(`ForwardRuleAdded: ${rule.name}, total=${this.rules.length}`);
  }

  async updateRule(rule: ForwardRule): Promise<void> {
    const idx = this.rules.findIndex((r: ForwardRule) => r.id === rule.id);
    if (idx < 0) {
      return;
    }
    const next: ForwardRule[] = [...this.rules];
    next[idx] = rule;
    this.rules = next;
    await this.persist();
    await this.reconcileCallForward();
    Logger.info(`ForwardRuleUpdated: ${rule.name}`);
  }

  async removeRule(id: string): Promise<void> {
    this.rules = this.rules.filter((r: ForwardRule) => r.id !== id);
    await this.persist();
    await this.reconcileCallForward();
    Logger.info(`ForwardRuleRemoved: id=${id}, remaining=${this.rules.length}`);
  }

  async toggleRule(id: string, enabled: boolean): Promise<void> {
    const idx = this.rules.findIndex((r: ForwardRule) => r.id === id);
    if (idx < 0) {
      return;
    }
    const next: ForwardRule[] = [...this.rules];
    const copy: ForwardRule = next[idx].clone();
    copy.enabled = enabled;
    next[idx] = copy;
    this.rules = next;
    await this.persist();
    await this.reconcileCallForward();
    Logger.info(`ForwardRuleToggle: ${copy.name} enabled=${enabled}`);
  }

  private async reconcileCallForward(): Promise<void> {
    if (!this.context) {
      return;
    }
    try {
      await CallForwardUtil.initCallForward(this.context);
    } catch (e) {
      Logger.error('Reconcile call forward failed', e);
    }
  }

  private async persist(): Promise<void> {
    if (!this.context) {
      return;
    }
    try {
      await PreferencesUtil.saveForwardRules(this.rules, this.context);
    } catch (e) {
      Logger.error('ForwardRuleStore.persist failed', e);
    }
  }
}
