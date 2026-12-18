import { RuleType } from '../models/ForwardRule';
import { ServerType } from '../utils/ServerTypes';

class TemplateTagDef {
  label: string = '';
  value: string = '';

  constructor(label: string, value: string) {
    this.label = label;
    this.value = value;
  }
}

function tagsForType(templateType: string): TemplateTagDef[] {
  if (templateType === RuleType.SMS) {
    return [
      new TemplateTagDef('发送号码', '[sender]'),
      new TemplateTagDef('短信内容', '[content]'),
      new TemplateTagDef('验证码', '[verification_code]'),
      new TemplateTagDef('时间', '[time]'),
      new TemplateTagDef('规则名', '[rule]')
    ];
  }
  if (templateType === RuleType.CALL) {
    return [
      new TemplateTagDef('来电号码', '[caller]'),
      new TemplateTagDef('通话类型', '[callType]'),
      new TemplateTagDef('时间', '[time]'),
      new TemplateTagDef('规则名', '[rule]')
    ];
  }
  if (templateType === RuleType.APP) {
    return [
      new TemplateTagDef('应用名', '[app]'),
      new TemplateTagDef('包名', '[bundle]'),
      new TemplateTagDef('标题', '[title]'),
      new TemplateTagDef('内容', '[content]'),
      new TemplateTagDef('验证码', '[verification_code]'),
      new TemplateTagDef('附加文本', '[additional]'),
      new TemplateTagDef('时间', '[time]'),
      new TemplateTagDef('规则名', '[rule]')
    ];
  }
  if (templateType === ServerType.WEBHOOK) {
    return [
      new TemplateTagDef('来源应用', '[from]'),
      new TemplateTagDef('内容', '[content]'),
      new TemplateTagDef('消息内容', '[msg]'),
      new TemplateTagDef('原始内容', '[org_content]'),
      new TemplateTagDef('标题', '[title]'),
      new TemplateTagDef('验证码', '[verification_code]'),
      new TemplateTagDef('卡片标题', '[card_slot]'),
      new TemplateTagDef('时间戳', '[timestamp]'),
      new TemplateTagDef('签名', '[sign]'),
      new TemplateTagDef('设备标识', '[device_mark]'),
      new TemplateTagDef('应用版本', '[app_version]'),
      new TemplateTagDef('接收时间', '[receive_time]')
    ];
  }
  // 全局/服务器模板：三种来源共用
  return [
    new TemplateTagDef('应用名', '[app]'),
    new TemplateTagDef('包名', '[bundle]'),
    new TemplateTagDef('标题', '[title]'),
    new TemplateTagDef('内容', '[content]'),
    new TemplateTagDef('验证码', '[verification_code]'),
    new TemplateTagDef('附加文本', '[additional]'),
    new TemplateTagDef('发送号码', '[sender]'),
    new TemplateTagDef('来电号码', '[caller]'),
    new TemplateTagDef('通话类型', '[callType]'),
    new TemplateTagDef('时间', '[time]'),
    new TemplateTagDef('规则名', '[rule]')
  ];
}

@ComponentV2
export struct TemplateTagBar {
  @Param templateType: string = 'all';
  @Param editable: boolean = true;
  @Param hint: string = '点击标签插入到光标处';
  @Event onInsert: (tag: string) => void = () => {};
  @Local tags: TemplateTagDef[] = [];

  aboutToAppear(): void {
    this.tags = tagsForType(this.templateType);
  }

  @Monitor('templateType')
  onTypeChange(): void {
    this.tags = tagsForType(this.templateType);
  }

  build(): void {
    Column() {
      Text(this.hint)
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ bottom: 8 })
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        ForEach(this.tags, (tag: TemplateTagDef) => {
          Text(tag.label)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.primary'))
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(9)
            .border({ width: 1, color: $r('app.color.primary') })
            .backgroundColor($r('app.color.primary_tint'))
            .margin({ right: 8, bottom: 8 })
            .enabled(this.editable)
            .opacity(this.editable ? 1 : 0.5)
            .onClick(() => {
              if (this.editable) {
                this.onInsert(tag.value);
              }
            })
        }, (tag: TemplateTagDef) => tag.value)
      }
      .width('100%')
    }
    .width('100%')
  }
}
