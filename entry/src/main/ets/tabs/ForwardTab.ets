import { common } from '@kit.AbilityKit';
import { AppConfig } from '../models/AppConfig';
import { ForwardRule, RuleCondition } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { ForwardRuleStore } from '../utils/ForwardRuleStore';
import { ServerStore } from '../utils/ServerStore';
import { ForwardRuleInput, ForwardRuleMatcher } from '../utils/ForwardRuleMatcher';
import { BarkSendResult, BarkSender } from '../utils/BarkSender';
import { MessageTemplate, RenderedMessage, TemplateContext } from '../utils/MessageTemplate';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { LayoutUtil } from '../utils/LayoutUtil';
import { UiUtils, MaterialConfig } from '../utils/UiUtils';
import { RuleSheet } from '../components/RuleSheet';
import { ServerManagerSection } from '../components/ServerManagerSection';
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
  @Param contentTopPad: number = LayoutUtil.TAB_CONTENT_TOP_PAD;
  @Param isForwarding: boolean = false;
  @Local ruleStore: ForwardRuleStore = ForwardRuleStore.getInstance();
  @Local serverStore: ServerStore = ServerStore.getInstance();
  @Local rules: ForwardRule[] = [];
  @Local servers: PushServer[] = [];
  @Local showRuleSheet: boolean = false;
  @Local editingRule: ForwardRule | null = null;
  @Local showTestSheet: boolean = false;
  @Local testingRule: ForwardRule | null = null;
  @Local testAppInput: string = '';
  @Local testTitleInput: string = '';
  @Local testContentInput: string = '';
  @Local testResultText: string = '';
  @Local testResultDetail: string = '';
  @Local testResultSuccess: boolean = false;
  @Local isTestingRuleSending: boolean = false;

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

  private async reloadServers(): Promise<void> {
    await this.serverStore.reload();
    this.syncState();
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

  private openRuleTest(rule: ForwardRule): void {
    this.testingRule = rule;
    this.testAppInput = '';
    this.testTitleInput = '';
    this.testContentInput = '';
    this.testResultText = '';
    this.testResultDetail = '';
    this.testResultSuccess = false;
    this.isTestingRuleSending = false;
    this.showTestSheet = true;
  }

  private closeRuleTest(): void {
    this.showTestSheet = false;
    this.testingRule = null;
  }

  private usableTargets(rule: ForwardRule): PushServer[] {
    const targets: PushServer[] = [];
    for (let i = 0; i < this.servers.length; i++) {
      const server: PushServer = this.servers[i];
      if (!server.isUsable()) {
        continue;
      }
      if (rule.targetAllServers || rule.targetServerIds.indexOf(server.id) >= 0) {
        targets.push(server);
      }
    }
    return targets;
  }

  private async runRuleTest(): Promise<void> {
    if (!this.testingRule || this.isTestingRuleSending) {
      return;
    }
    if (this.testTitleInput.trim().length === 0 && this.testContentInput.trim().length === 0) {
        this.testResultSuccess = false;
      this.testResultText = '请输入通知标题或通知内容';
      this.testResultDetail = '测试需要实际发送请求，至少填写标题或内容。';
      return;
    }

    const rule: ForwardRule = this.testingRule;
    const input = new ForwardRuleInput();
    input.appName = this.testAppInput.trim();
    input.bundleName = this.testAppInput.trim();
    input.title = this.testTitleInput;
    input.body = this.testContentInput;
    input.additionalText = '';

    const matched: boolean = ForwardRuleMatcher.testRule(rule, input);
    this.testResultSuccess = false;
    if (!matched) {
      this.testResultText = '规则未命中';
      this.testResultDetail = '输入的应用、标题或内容不满足该规则的匹配条件，不会发送请求。';
      return;
    }
    const targets: PushServer[] = this.usableTargets(rule);
    if (targets.length === 0) {
      this.testResultText = '条件命中，但没有可用目标服务器';
      this.testResultDetail = '请检查规则目标服务器是否已删除或停用。';
      return;
    }
    const names: string[] = [];
    for (let i = 0; i < targets.length; i++) {
      names.push(targets[i].name.length > 0 ? targets[i].name : targets[i].serverUrl);
    }

    this.testResultText = '正在发送测试请求...';
    this.testResultDetail = `目标：${names.join('、')}` + (rule.enabled ? '' : '（规则已停用，本次为手动测试）');
    this.isTestingRuleSending = true;
    try {
      const appConfig: AppConfig = await PreferencesUtil.getAppConfig(this.context!);
      const tasks: Promise<BarkSendResult>[] = [];
      for (let i = 0; i < targets.length; i++) {
        const templateContext = new TemplateContext();
        templateContext.appName = input.appName;
        templateContext.bundleName = input.bundleName;
        templateContext.title = input.title;
        templateContext.body = input.body;
        templateContext.additionalText = '';
        templateContext.ruleName = rule.name;
        templateContext.receiveTime = Date.now();
        const rendered: RenderedMessage = MessageTemplate.resolve(
          appConfig.titleTemplate,
          appConfig.bodyTemplate,
          targets[i].titleTemplate,
          targets[i].bodyTemplate,
          rule.titleTemplate,
          rule.bodyTemplate,
          templateContext,
          input.title,
          input.body
        );
        tasks.push(BarkSender.send(
          targets[i], rendered.title, rendered.body, input.appName, false, !rendered.titleCustom
        ));
      }
      const results: BarkSendResult[] = await Promise.all(tasks);
      let successCount: number = 0;
      const failures: string[] = [];
      for (let i = 0; i < results.length; i++) {
        if (results[i].success) {
          successCount++;
        } else {
          failures.push(`${names[i]}：${results[i].message}`);
        }
      }
      this.testResultSuccess = successCount === targets.length;
      if (successCount === targets.length) {
        this.testResultText = '测试发送成功';
        this.testResultDetail = `已发送到：${names.join('、')}`;
      } else if (successCount > 0) {
        this.testResultText = '部分发送成功';
        this.testResultDetail = `成功 ${successCount}/${targets.length}；失败：${failures.join('；')}`;
      } else {
        this.testResultText = '测试发送失败';
        this.testResultDetail = failures.join('；');
      }
    } catch (e) {
      this.testResultSuccess = false;
      this.testResultText = '测试发送失败';
      this.testResultDetail = (e as Error).message;
    } finally {
      this.isTestingRuleSending = false;
    }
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
            ServerManagerSection({
              locked: this.isForwarding,
              breakpoint: this.breakpoint,
              onChanged: () => { this.reloadServers(); }
            })
            this.RulesSection()
          }
          .width('100%')
          .constraintSize({ maxWidth: LayoutUtil.contentMaxWidth(this.breakpoint) })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .justifyContent(FlexAlign.Start)
        .padding(LayoutUtil.contentPadding(this.breakpoint, this.contentTopPad))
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

      Column()
        .width(0)
        .height(0)
        .bindSheet($$this.showTestSheet, this.RuleTestSheet(), {
          detents: [SheetSize.LARGE],
          showClose: true,
          dragBar: false,
          title: {
            title: '测试转发规则',
            subtitle: this.testingRule !== null
              ? (this.testingRule.name.length > 0 ? this.testingRule.name : '未命名规则')
              : ''
          },
          systemMaterial: MaterialConfig.sheet(),
          onDisappear: () => { this.closeRuleTest(); }
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }

  @Builder
  RulesSection(): void {
    Column() {
      Row() {
        Text('转发规则')
          .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Text(`${this.rules.length} 条 · 启用 ${this.enabledCount()} 条`)
          .fontSize(12).fontColor($r('app.color.text_tertiary'))
      }.width('100%')
      Text('通知只有命中规则才会转发；一条通知可同时命中多条规则，目标服务器取并集并去重。')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6, bottom: 12 })

      if (this.rules.length === 0) {
        Column() {
          Text('还没有转发规则')
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('当前不会转发任何通知。新建一条规则后，命中规则的通知才会发送到指定服务器。')
            .fontSize(13).fontColor($r('app.color.text_tertiary')).textAlign(TextAlign.Center)
            .width('100%').margin({ top: 8 }).lineHeight(20)
        }
        .width('100%')
        .padding(20)
        .borderRadius(10)
        .backgroundColor($r('app.color.surface_variant'))
        .margin({ bottom: 8 })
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
    .padding(16)
    .margin({ bottom: 12 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  RuleTestSheet(): void {
    Column() {
      Scroll() {
        Column() {
          Text('模拟一条通知并检查是否命中当前规则；命中后会实际向规则的目标服务器发送请求。')
            .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').lineHeight(18)

          Text('应用（名称或包名）')
            .fontSize(13).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 16, bottom: 6 })
          TextInput({ text: this.testAppInput, placeholder: '如：短信 / com.ohos.mms' })
            .width('100%').height(44).fontSize(14)
            .backgroundColor($r('app.color.surface_variant')).borderRadius(10)
            .padding({ left: 14, right: 14 })
            .onChange((value: string) => { this.testAppInput = value; })

          Text('通知标题')
            .fontSize(13).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 14, bottom: 6 })
          TextInput({ text: this.testTitleInput, placeholder: '输入通知标题' })
            .width('100%').height(44).fontSize(14)
            .backgroundColor($r('app.color.surface_variant')).borderRadius(10)
            .padding({ left: 14, right: 14 })
            .onChange((value: string) => { this.testTitleInput = value; })

          Text('通知内容')
            .fontSize(13).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 14, bottom: 6 })
          TextArea({ text: this.testContentInput, placeholder: '输入通知内容' })
            .width('100%').height(100).fontSize(14)
            .backgroundColor($r('app.color.surface_variant')).borderRadius(10)
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .onChange((value: string) => { this.testContentInput = value; })

          Button(this.isTestingRuleSending ? '发送中...' : '测试并发送')
            .type(ButtonType.Capsule).width('100%').height(44).fontSize(15).fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
            .enabled(!this.isTestingRuleSending)
            .opacity(this.isTestingRuleSending ? 0.7 : 1)
            .margin({ top: 18 })
            .onClick(() => { this.runRuleTest(); })

          if (this.testResultText.length > 0) {
            Column() {
              Text(this.testResultText)
                .fontSize(14).fontWeight(FontWeight.Medium)
                .fontColor(this.testResultText === '测试发送成功'
                  ? $r('app.color.success')
                  : (this.testResultText === '部分发送成功' ||
                    this.testResultText === '正在发送测试请求...' ||
                    this.testResultText === '条件命中，但没有可用目标服务器'
                    ? $r('app.color.warning')
                    : $r('app.color.danger')))
                .width('100%')
              if (this.testResultDetail.length > 0) {
                Text(this.testResultDetail)
                  .fontSize(12).fontColor($r('app.color.text_tertiary'))
                  .width('100%').margin({ top: 4 }).lineHeight(18)
              }
            }
            .width('100%')
            .padding(12)
            .borderRadius(10)
            .backgroundColor($r('app.color.surface_variant'))
            .margin({ top: 14 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .justifyContent(FlexAlign.Start)
      }
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Start)
    .padding({ left: 20, right: 20, top: 16, bottom: 16 })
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
        Button('测试', { buttonStyle: ButtonStyleMode.NORMAL, controlSize: ControlSize.SMALL })
          .onClick(() => { this.openRuleTest(rule); })
          .margin({ right: 8 })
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
