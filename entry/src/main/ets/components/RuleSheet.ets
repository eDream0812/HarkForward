import { ForwardRule, RuleCondition, RuleField, RuleType } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { MaterialConfig, UiUtils } from '../utils/UiUtils';
import {
  CALL_EVENT_OPTIONS,
  CALL_EVENT_VALUES,
  RULE_COMBINE_OPTIONS,
  RULE_COMBINE_VALUES,
  RULE_MODE_OPTIONS,
  RULE_MODE_VALUES,
  RULE_TYPE_OPTIONS,
  RULE_TYPE_VALUES,
  ruleCombineLabel,
  ruleFieldOptionsForType,
  ruleFieldValuesForType,
  ruleTypeIndex
} from '../utils/Labels';
import { ControlMaterialModifier } from './MaterialModifier';
import { FormField, FormHint, FormPickField, FormSelectField, FormSubHeading } from './FormFields';
import { TemplateEditor } from './TemplateEditor';
import { AppPickerPanel } from './AppPickerPanel';

@ComponentV2
export struct RuleSheet {
  @Param show: boolean = false;
  @Param editingRule: ForwardRule | null = null;
  @Param servers: PushServer[] = [];
  @Param breakpoint: string = 'sm';
  @Param defaultRuleType: string = RuleType.APP;
  @Event onSave: (rule: ForwardRule) => void = () => {};
  @Event onClose: () => void = () => {};
  @Local draft: ForwardRule = new ForwardRule();
  @Local pickerConditionId: string = '';

  @Monitor('show')
  onShowChange(): void {
    this.pickerConditionId = '';
    if (this.show) {
      this.draft = this.editingRule ? this.editingRule.clone() : new ForwardRule();
      if (!this.editingRule) {
        this.draft.ruleType = this.defaultRuleType;
      }
    }
  }

  build(): void {
    Column()
      .width(0)
      .height(0)
      .bindSheet(this.show, this.SheetContent(), {
        detents: [SheetSize.LARGE],
        showClose: true,
        dragBar: false,
        title: {
          title: this.pickerConditionId.length > 0
            ? '选择应用'
            : (this.editingRule ? '编辑转发规则' : '新建转发规则'),
          subtitle: this.pickerConditionId.length > 0
            ? '点击应用写入匹配值'
            : ruleCombineLabel(this.draft.combineMode)
        },
        systemMaterial: MaterialConfig.sheet(),
        onDisappear: () => { this.onClose(); }
      })
  }

  @Builder
  SheetContent(): void {
    Column() {
      if (this.pickerConditionId.length > 0) {
        AppPickerPanel({
          selectedValue: this.pickerSelectedValue(),
          initialQuery: '',
          useAppName: this.pickerUsesAppName(),
          onPick: (bundleName: string, appName: string) => { this.applyPickedApp(bundleName, appName); },
          onCancel: () => { this.closeAppPicker(); }
        })
      } else {
        this.RuleForm()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  RuleForm(): void {
    Column() {
      Scroll() {
        Column() {
          FormField({
            label: '规则名称（可选）', placeholder: '如：短信验证码',
            text: this.draft.name, password: false, labelMarginTop: 0,
            onChange: (value: string) => { this.draft.name = value; }
          })
          FormSelectField({
            label: '规则类型',
            options: this.ruleTypeOptions(),
            selected: ruleTypeIndex(this.draft.ruleType),
            value: RULE_TYPE_OPTIONS[ruleTypeIndex(this.draft.ruleType)],
            onSelect: (index: number) => { this.changeRuleType(RULE_TYPE_VALUES[index] ?? RuleType.APP); }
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
            FormHint({ text: this.emptyConditionHint() })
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
                selected: ruleFieldValuesForType(this.draft.ruleType).indexOf(condition.field),
                value: ruleFieldOptionsForType(this.draft.ruleType)[
                  ruleFieldValuesForType(this.draft.ruleType).indexOf(condition.field)
                ],
                onSelect: (fieldIndex: number) => {
                  const values: string[] = ruleFieldValuesForType(this.draft.ruleType);
                  condition.field = values[fieldIndex] ?? values[0];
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
              if (this.draft.ruleType === RuleType.APP &&
                (condition.field === RuleField.APP_NAME || condition.field === RuleField.BUNDLE_NAME)) {
                FormPickField({
                  label: '匹配值', value: condition.value,
                  placeholder: condition.field === RuleField.APP_NAME ? '点击选择应用名称' : '点击选择应用包名',
                  actionText: '选择应用',
                  onPick: () => { this.openAppPicker(condition); }
                })
              } else {
                FormField({
                  label: '匹配值', placeholder: this.valuePlaceholder(condition.mode),
                  text: condition.value, password: false,
                  onChange: (value: string) => { condition.value = value; }
                })
              }
              Divider().color($r('app.color.divider')).margin({ top: 14 })
            }
            .width('100%')
          }, (condition: RuleCondition) => condition.id)

          Button('+ 添加条件')
            .type(ButtonType.Capsule).width('100%').height(42).fontSize(14).fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.primary'))
            .margin({ top: 12 })
            .onClick(() => { this.addCondition(); })
          if (this.draft.ruleType === RuleType.CALL) {
            FormSubHeading({ text: '通话事件' })
            FormHint({ text: '不选表示转发全部通话事件；可多选。' })
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(CALL_EVENT_OPTIONS, (label: string, index: number) => {
                Text(label)
                  .fontSize(13)
                  .fontColor(this.isCallEventSelected(CALL_EVENT_VALUES[index])
                    ? $r('app.color.primary')
                    : $r('app.color.text_secondary'))
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .margin({ right: 8, bottom: 8 })
                  .borderRadius(14)
                  .backgroundColor(this.isCallEventSelected(CALL_EVENT_VALUES[index])
                    ? $r('app.color.primary_tint')
                    : $r('app.color.surface_variant'))
                  .onClick(() => { this.toggleCallEvent(CALL_EVENT_VALUES[index]); })
              }, (label: string) => label)
            }
            .width('100%')
            .margin({ top: 4 })
          }

          if (this.draft.ruleType === RuleType.SMS) {
            Row() {
              Text('只转发验证码').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.draft.codeOnly })
                .onChange((isOn: boolean) => { this.draft.codeOnly = isOn; })
                .attributeModifier(new ControlMaterialModifier())
            }.width('100%').height(48).alignItems(VerticalAlign.Center)
            FormHint({ text: '命中短信后尝试提取验证码，只转发平台名与验证码；识别不到则照常转发全文。' })
          }

          FormSubHeading({ text: '自定义消息模板' })
          TemplateEditor({
            title: this.draft.titleTemplate,
            body: this.draft.bodyTemplate,
            templateType: this.draft.ruleType,
            fieldKey: 'rule',
            onTitleChange: (value: string) => { this.draft.titleTemplate = value; },
            onBodyChange: (value: string) => { this.draft.bodyTemplate = value; }
          })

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
              FormHint({ text: '暂无推送服务器，请先在「转发」页上方添加服务器。' })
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
    const labels: string[] = ruleFieldOptionsForType(this.draft.ruleType);
    const options: SelectOption[] = [];
    for (let i = 0; i < labels.length; i++) {
      options.push({ value: labels[i] });
    }
    return options;
  }

  private ruleTypeOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < RULE_TYPE_OPTIONS.length; i++) {
      options.push({ value: RULE_TYPE_OPTIONS[i] });
    }
    return options;
  }

  private emptyConditionHint(): string {
    if (this.draft.ruleType === RuleType.SMS) {
      return '未添加条件：本规则会匹配所有短信。建议按发送号码或内容限定。';
    }
    if (this.draft.ruleType === RuleType.CALL) {
      return '未添加条件：本规则会匹配选中的通话事件（未选事件则全部）。建议按来电号码限定。';
    }
    return '未添加条件：本规则会匹配所有应用通知。建议至少添加一个条件。';
  }

  private changeRuleType(ruleType: string): void {
    if (this.draft.ruleType === ruleType) {
      return;
    }
    this.draft.ruleType = ruleType;
    this.draft.conditions = [];
    this.draft.codeOnly = false;
    this.draft.callTypes = [];
  }

  private defaultFieldForType(ruleType: string): string {
    if (ruleType === RuleType.SMS) {
      return RuleField.SENDER;
    }
    if (ruleType === RuleType.CALL) {
      return RuleField.CALLER;
    }
    return RuleField.BODY;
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

  private pickerSelectedValue(): string {
    const target: RuleCondition | undefined =
      this.draft.conditions.find((condition: RuleCondition): boolean => condition.id === this.pickerConditionId);
    return target ? target.value : '';
  }

  private pickerUsesAppName(): boolean {
    const target: RuleCondition | undefined =
      this.draft.conditions.find((condition: RuleCondition): boolean => condition.id === this.pickerConditionId);
    return target !== undefined && target.field === RuleField.APP_NAME;
  }

  private openAppPicker(condition: RuleCondition): void {
    this.pickerConditionId = condition.id;
  }

  private closeAppPicker(): void {
    this.pickerConditionId = '';
  }

  private applyPickedApp(bundleName: string, appName: string): void {
    const target: RuleCondition | undefined =
      this.draft.conditions.find((condition: RuleCondition): boolean => condition.id === this.pickerConditionId);
    if (target) {
      if (target.field === RuleField.APP_NAME) {
        target.value = appName.length > 0 ? appName : bundleName;
      } else {
        target.value = bundleName;
      }
    }
    this.pickerConditionId = '';
  }

  private addCondition(): void {
    const condition = new RuleCondition();
    condition.field = this.defaultFieldForType(this.draft.ruleType);
    this.draft.conditions = [...this.draft.conditions, condition];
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

  private isCallEventSelected(eventType: string): boolean {
    return this.draft.callTypes.indexOf(eventType) >= 0;
  }

  private toggleCallEvent(eventType: string): void {
    const current: string[] = [...this.draft.callTypes];
    const idx: number = current.indexOf(eventType);
    if (idx >= 0) {
      current.splice(idx, 1);
    } else {
      current.push(eventType);
    }
    this.draft.callTypes = current;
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
