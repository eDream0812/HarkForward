import { common } from '@kit.AbilityKit';
import { ForwardRule, RuleCondition } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { ForwardRuleStore } from '../utils/ForwardRuleStore';
import { ServerStore } from '../utils/ServerStore';
import { LayoutUtil } from '../utils/LayoutUtil';
import { UiUtils } from '../utils/UiUtils';
import { RuleSheet } from '../components/RuleSheet';
import { GlassCardModifier } from '../utils/CardStyles';
import {
  RULE_COMBINE_VALUES,
  ruleFieldLabel,
  ruleModeLabel
} from '../utils/Labels';

@ComponentV2
export struct ForwardTab {
  @Param isActive: boolean = false;
  @Param scroller: Scroller = new Scroller();
  @Param breakpoint: string = 'sm';
  @Local ruleStore: ForwardRuleStore = ForwardRuleStore.getInstance();
  @Local serverStore: ServerStore = ServerStore.getInstance();
  @Local rules: ForwardRule[] = [];
  @Local servers: PushServer[] = [];
  @Local showRuleSheet: boolean = false;
  @Local editingRule: ForwardRule | null = null;

  private context: common.UIAbilityContext | null = null;
  private readonly cardModifier: GlassCardModifier = new GlassCardModifier();

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.serverStore.init(this.context).then(() => {
      this.ruleStore.init(this.context!).then(() => {
        this.syncState();
      });
    });
  }

  @Monitor('isActive')
  onActiveChange(): void {
    if (this.isActive) {
      this.reload();
    }
  }

  private async reload(): Promise<void> {
    await this.serverStore.reload();
    await this.ruleStore.reload();
    this.syncState();
  }

  private syncState(): void {
    this.rules = [...this.ruleStore.rules];
    this.servers = [...this.serverStore.servers];
  }

  private showToast(message: string): void {
    UiUtils.showToast(this.getUIContext(), message);
  }

  private openAddRule(): void {
    this.editingRule = null;
    this.showRuleSheet = true;
  }

  private openEditRule(rule: ForwardRule): void {
    this.editingRule = rule;
    this.showRuleSheet = true;
  }

  private handleRuleSaved(rule: ForwardRule): void {
    if (this.editingRule) {
      this.ruleStore.updateRule(rule).then(() => {
        this.syncState();
        this.showToast('规则已更新');
      });
    } else {
      this.ruleStore.addRule(rule).then(() => {
        this.syncState();
        this.showToast('规则已创建');
      });
    }
    this.showRuleSheet = false;
  }

  private handleSheetClose(): void {
    this.showRuleSheet = false;
    this.editingRule = null;
  }

  private toggleRule(rule: ForwardRule, enabled: boolean): void {
    this.ruleStore.toggleRule(rule.id, enabled).then(() => {
      this.syncState();
    });
  }

  private showDeleteConfirm(rule: ForwardRule): void {
    const name: string = rule.name.length > 0 ? rule.name : '未命名规则';
    UiUtils.showConfirm(
      this.getUIContext(),
      '删除转发规则',
      `确定要删除「${name}」吗？此操作不可撤销。`,
      '删除',
      (): void => {
        this.ruleStore.removeRule(rule.id).then(() => {
          this.syncState();
          this.showToast('已删除');
        });
      },
      true
    );
  }

  private enabledCount(): number {
    let count: number = 0;
    for (let i = 0; i < this.rules.length; i++) {
      if (this.rules[i].enabled) {
        count++;
      }
    }
    return count;
  }

  private conditionSummary(rule: ForwardRule): string {
    if (rule.conditions.length === 0) {
      return '无条件（匹配所有通知）';
    }
    const parts: string[] = [];
    for (let i = 0; i < rule.conditions.length; i++) {
      const cond: RuleCondition = rule.conditions[i];
      parts.push(`${ruleFieldLabel(cond.field)} ${ruleModeLabel(cond.mode)} ${cond.value}`);
    }
    const joiner: string = rule.combineMode === RULE_COMBINE_VALUES[1] ? ' 或 ' : ' 且 ';
    return parts.join(joiner);
  }

  private targetSummary(rule: ForwardRule): string {
    if (rule.targetAllServers) {
      return '全部启用服务器';
    }
    if (rule.targetServerIds.length === 0) {
      return '未指定目标服务器';
    }
    const names: string[] = [];
    for (let i = 0; i < rule.targetServerIds.length; i++) {
      const server: PushServer | null = this.serverStore.getServerById(rule.targetServerIds[i]);
      names.push(server !== null && server.name.length > 0 ? server.name : '已删除服务器');
    }
    return names.join('、');
  }

  build(): void {
    Column() {
      Scroll(this.scroller) {
        Column() {
          Column() {
            this.IntroCard()
            if (this.rules.length === 0) {
              this.EmptyCard()
            } else {
              ForEach(this.rules, (rule: ForwardRule) => {
                this.RuleCard(rule)
              }, (rule: ForwardRule) => rule.toJson())
            }
            Button('+ 新建转发规则')
              .type(ButtonType.Capsule).width('100%').height(44).fontSize(15).fontWeight(FontWeight.Medium)
              .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
              .margin({ top: 4 })
              .onClick(() => { this.openAddRule(); })
          }
          .width('100%')
          .constraintSize({ maxWidth: LayoutUtil.contentMaxWidth(this.breakpoint) })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.Start)
        .padding(LayoutUtil.contentPadding(this.breakpoint, LayoutUtil.TAB_CONTENT_TOP_PAD))
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .clip(false)
      .scrollBar(BarState.Auto)
      .scrollBarWidth(4)
      .scrollBarColor($r('app.color.text_disabled'))
      .edgeEffect(EdgeEffect.Spring)

      RuleSheet({
        show: this.showRuleSheet,
        editingRule: this.editingRule,
        servers: this.servers,
        breakpoint: this.breakpoint,
        onSave: (rule: ForwardRule) => { this.handleRuleSaved(rule); },
        onClose: () => { this.handleSheetClose(); }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  IntroCard(): void {
    Column() {
      Row() {
        Text('转发规则')
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Text(`${this.rules.length} 条 · 启用 ${this.enabledCount()} 条`)
          .fontSize(12).fontColor($r('app.color.text_tertiary'))
      }.width('100%')
      Text('通知只有命中规则才会转发；一条通知可同时命中多条规则，目标服务器取并集并去重。')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
    }
    .width('100%')
    .padding(16)
    .margin({ bottom: 12 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  EmptyCard(): void {
    Column() {
      Text('还没有转发规则')
        .fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('当前不会转发任何通知。新建一条规则后，命中规则的通知才会发送到指定服务器。')
        .fontSize(13).fontColor($r('app.color.text_tertiary')).textAlign(TextAlign.Center)
        .width('100%').margin({ top: 8 }).lineHeight(20)
      Button('新建第一条规则')
        .type(ButtonType.Capsule).height(40).fontSize(14).fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary_tint')).fontColor($r('app.color.primary'))
        .margin({ top: 16 })
        .onClick(() => { this.openAddRule(); })
    }
    .width('100%')
    .padding(24)
    .margin({ bottom: 12 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  RuleCard(rule: ForwardRule): void {
    Column() {
      Row() {
        Column() {
          Row() {
            Text(rule.name.length > 0 ? rule.name : '未命名规则')
              .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text(rule.enabled ? '已启用' : '已停用')
              .fontSize(11).fontColor(rule.enabled ? $r('app.color.success') : $r('app.color.text_tertiary'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(4)
              .backgroundColor(rule.enabled ? $r('app.color.success_light') : $r('app.color.surface_variant'))
              .margin({ left: 8 })
          }.width('100%').alignItems(VerticalAlign.Center)
          Text(rule.combineMode === RULE_COMBINE_VALUES[1] ? '任一条件满足' : '全部条件满足')
            .fontSize(11).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 4 })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: rule.enabled })
          .onChange((isOn: boolean) => { this.toggleRule(rule, isOn); })
      }.width('100%').alignItems(VerticalAlign.Center)

      Text(this.conditionSummary(rule))
        .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
        .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 10 })
      Row() {
        Text('目标：')
          .fontSize(12).fontColor($r('app.color.text_tertiary'))
        Text(this.targetSummary(rule))
          .fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').margin({ top: 6 })

      Row() {
        Button('编辑', { buttonStyle: ButtonStyleMode.NORMAL, controlSize: ControlSize.SMALL })
          .onClick(() => { this.openEditRule(rule); })
          .margin({ right: 8 })
        Button('删除', { buttonStyle: ButtonStyleMode.NORMAL, role: ButtonRole.ERROR, controlSize: ControlSize.SMALL })
          .onClick(() => { this.showDeleteConfirm(rule); })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .margin({ top: 10 })
    }
    .width('100%')
    .padding(14)
    .margin({ bottom: 10 })
    .borderRadius(12)
    .backgroundColor($r('app.color.surface_variant'))
    .opacity(rule.enabled ? 1 : 0.65)
  }
}
