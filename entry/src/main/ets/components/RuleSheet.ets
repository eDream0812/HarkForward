import { ForwardRule, RuleCondition } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { MaterialConfig, UiUtils } from '../utils/UiUtils';
import {
  RULE_COMBINE_OPTIONS,
  RULE_COMBINE_VALUES,
  RULE_FIELD_OPTIONS,
  RULE_FIELD_VALUES,
  RULE_MODE_OPTIONS,
  RULE_MODE_VALUES,
  ruleCombineLabel
} from '../utils/Labels';
import { ControlMaterialModifier } from './MaterialModifier';
import { FormField, FormHint, FormSelectField, FormSubHeading } from './FormFields';

@ComponentV2
export struct RuleSheet {
  @Param show: boolean = false;
  @Param editingRule: ForwardRule | null = null;
  @Param servers: PushServer[] = [];
  @Param breakpoint: string = 'sm';
  @Event onSave: (rule: ForwardRule) => void = () => {};
  @Event onClose: () => void = () => {};
  @Local draft: ForwardRule = new ForwardRule();

  @Monitor('show')
  onShowChange(): void {
    if (this.show) {
      this.draft = this.editingRule ? this.editingRule.clone() : new ForwardRule();
    }
  }

  build(): void {
    Column()
      .width(0)
      .height(0)
      .bindSheet(this.show, this.SheetForm(), {
        detents: [SheetSize.LARGE],
        showClose: true,
        dragBar: false,
        title: {
          title: this.editingRule ? '编辑转发规则' : '新建转发规则',
          subtitle: ruleCombineLabel(this.draft.combineMode)
        },
        systemMaterial: MaterialConfig.sheet(),
        onDisappear: () => { this.onClose(); }
      })
  }

  @Builder
  SheetForm(): void {
    Column() {
      Scroll() {
        Column() {
          FormField({
            label: '规则名称（可选）', placeholder: '如：短信验证码',
            text: this.draft.name, password: false, labelMarginTop: 0,
            onChange: (value: string) => { this.draft.name = value; }
          })
          Row() {
            Text('启用规则').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.draft.enabled })
              .onChange((isOn: boolean) => { this.draft.enabled = isOn; })
              .attributeModifier(new ControlMaterialModifier())
          }.width('100%').height(48).alignItems(VerticalAlign.Center)
          FormSelectField({
            label: '多条件组合方式',
            options: this.combineOptions(),
            selected: this.combineIndex(),
            value: RULE_COMBINE_OPTIONS[this.combineIndex()],
            onSelect: (index: number) => {
              this.draft.combineMode = RULE_COMBINE_VALUES[index] ?? RULE_COMBINE_VALUES[0];
            }
          })

          FormSubHeading({ text: '匹配条件' })
          if (this.draft.conditions.length === 0) {
            FormHint({ text: '未添加条件：本规则会匹配所有通知。建议至少添加一个条件，避免误转发。' })
          }
          ForEach(this.draft.conditions, (condition: RuleCondition, index: number) => {
            Column() {
              Row() {
                Text(`条件 ${index + 1}`)
                  .fontSize(14).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
                  .layoutWeight(1)
                Button('删除', { buttonStyle: ButtonStyleMode.NORMAL, role: ButtonRole.ERROR, controlSize: ControlSize.SMALL })
                  .onClick(() => { this.removeCondition(index); })
              }.width('100%').height(40).alignItems(VerticalAlign.Center)
              FormSelectField({
                label: '匹配字段',
                options: this.fieldOptions(),
                selected: RULE_FIELD_VALUES.indexOf(condition.field),
                value: RULE_FIELD_OPTIONS[RULE_FIELD_VALUES.indexOf(condition.field)],
                onSelect: (fieldIndex: number) => {
                  condition.field = RULE_FIELD_VALUES[fieldIndex] ?? RULE_FIELD_VALUES[0];
                }
              })
              FormSelectField({
                label: '匹配方式',
                options: this.modeOptions(),
                selected: RULE_MODE_VALUES.indexOf(condition.mode),
                value: RULE_MODE_OPTIONS[RULE_MODE_VALUES.indexOf(condition.mode)],
                onSelect: (modeIndex: number) => {
                  condition.mode = RULE_MODE_VALUES[modeIndex] ?? RULE_MODE_VALUES[0];
                }
              })
              FormField({
                label: '匹配值', placeholder: this.valuePlaceholder(condition.mode),
                text: condition.value, password: false,
                onChange: (value: string) => { condition.value = value; }
              })
              Divider().color($r('app.color.divider')).margin({ top: 14 })
            }
            .width('100%')
          }, (condition: RuleCondition) => condition.id)

          Button('+ 添加条件')
            .type(ButtonType.Capsule).width('100%').height(42).fontSize(14).fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.primary'))
            .margin({ top: 12 })
            .onClick(() => { this.addCondition(); })

          FormSubHeading({ text: '自定义消息模板' })
          FormField({
            label: '标题模板（可选）', placeholder: '如：[app] · [title]',
            text: this.draft.titleTemplate, password: false,
            onChange: (value: string) => { this.draft.titleTemplate = value; }
          })
          Text('内容模板（可选）')
            .fontSize(13).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 14, bottom: 6 })
          TextArea({ text: this.draft.bodyTemplate, placeholder: '如：[title]\n[content]' })
            .width('100%').height(90).fontSize(14)
            .backgroundColor($r('app.color.surface_variant')).borderRadius(10)
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .onChange((value: string) => { this.draft.bodyTemplate = value; })
          FormHint({ text: '变量：[app] [bundle] [title] [content] [additional] [time] [rule]，兼容 [msg] [org_content]。优先级：规则模板 > 服务器模板 > 全局模板；留空自动回退。' })

          FormSubHeading({ text: '转发目标' })
          Row() {
            Text('转发到全部已启用服务器').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.draft.targetAllServers })
              .onChange((isOn: boolean) => { this.draft.targetAllServers = isOn; })
              .attributeModifier(new ControlMaterialModifier())
          }.width('100%').height(48).alignItems(VerticalAlign.Center)
          if (this.draft.targetAllServers) {
            FormHint({ text: '当前全部可用服务器都会收到命中本规则的通知；以后新增的服务器也会自动包含。' })
          } else {
            if (this.servers.length === 0) {
              FormHint({ text: '暂无推送服务器，请先到「设置」页添加服务器。' })
            } else {
              ForEach(this.servers, (server: PushServer) => {
                Row() {
                  Column() {
                    Text(server.name.length > 0 ? server.name : server.serverUrl)
                      .fontSize(14).fontColor($r('app.color.text_primary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                    Text(server.type + (server.enabled ? ' · 已启用' : ' · 已停用'))
                      .fontSize(11).fontColor($r('app.color.text_tertiary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').margin({ top: 2 })
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Toggle({ type: ToggleType.Switch, isOn: this.isTargetSelected(server.id) })
                    .onChange((isOn: boolean) => { this.setTarget(server.id, isOn); })
                    .attributeModifier(new ControlMaterialModifier())
                }
                .width('100%')
                .height(56)
                .alignItems(VerticalAlign.Center)
                Divider().color($r('app.color.divider'))
              }, (server: PushServer) => server.id)
              FormHint({ text: '只勾选需要接收本规则命中通知的服务器。' })
            }
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .justifyContent(FlexAlign.Start)
        .padding({ left: 20, right: 20, top: 4, bottom: 16 })
      }
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .edgeEffect(EdgeEffect.Spring)

      Divider().color($r('app.color.divider'))
      Button('保存规则')
        .type(ButtonType.Capsule).width('100%').height(44).fontSize(16).fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
        .margin({ top: 12, bottom: 16 })
        .padding({ left: 20, right: 20 })
        .onClick(() => { this.saveRule(); })
    }
    .width('100%')
    .height('100%')
  }

  private combineOptions(): SelectOption[] {
    return [{ value: RULE_COMBINE_OPTIONS[0] }, { value: RULE_COMBINE_OPTIONS[1] }];
  }

  private fieldOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < RULE_FIELD_OPTIONS.length; i++) {
      options.push({ value: RULE_FIELD_OPTIONS[i] });
    }
    return options;
  }

  private modeOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < RULE_MODE_OPTIONS.length; i++) {
      options.push({ value: RULE_MODE_OPTIONS[i] });
    }
    return options;
  }

  private combineIndex(): number {
    const idx: number = RULE_COMBINE_VALUES.indexOf(this.draft.combineMode);
    return idx >= 0 ? idx : 0;
  }

  private valuePlaceholder(mode: string): string {
    if (mode === 'regex') {
      return '如：验证码\\s*\\d{4,8}';
    }
    return '输入匹配内容';
  }

  private addCondition(): void {
    this.draft.conditions = [...this.draft.conditions, new RuleCondition()];
  }

  private removeCondition(index: number): void {
    const next: RuleCondition[] = [...this.draft.conditions];
    next.splice(index, 1);
    this.draft.conditions = next;
  }

  private isTargetSelected(id: string): boolean {
    return this.draft.targetServerIds.indexOf(id) >= 0;
  }

  private setTarget(id: string, selected: boolean): void {
    const current: string[] = [...this.draft.targetServerIds];
    const idx: number = current.indexOf(id);
    if (selected && idx < 0) {
      current.push(id);
    } else if (!selected && idx >= 0) {
      current.splice(idx, 1);
    }
    this.draft.targetServerIds = current;
  }

  private saveRule(): void {
    for (let i = 0; i < this.draft.conditions.length; i++) {
      const cond: RuleCondition = this.draft.conditions[i];
      if (cond.value.trim().length === 0) {
        UiUtils.showToast(this.getUIContext(), `条件 ${i + 1} 的匹配值不能为空`);
        return;
      }
      if (cond.mode === 'regex') {
        try {
          new RegExp(cond.value.trim());
        } catch (e) {
          UiUtils.showToast(this.getUIContext(), `条件 ${i + 1} 的正则表达式无效`);
          return;
        }
      }
    }
    if (!this.draft.targetAllServers) {
      const validIds: string[] = [];
      for (let i = 0; i < this.draft.targetServerIds.length; i++) {
        const id: string = this.draft.targetServerIds[i];
        if (this.servers.some((s: PushServer) => s.id === id)) {
          validIds.push(id);
        }
      }
      this.draft.targetServerIds = validIds;
      if (validIds.length === 0) {
        UiUtils.showToast(this.getUIContext(), '请至少选择一个目标服务器');
        return;
      }
    }
    this.draft.name = this.draft.name.trim();
    if (this.draft.name.length === 0) {
      this.draft.name = '未命名规则';
    }
    this.onSave(this.draft.clone());
  }
}
