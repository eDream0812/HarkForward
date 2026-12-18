import { MenuMaterialModifier } from './MaterialModifier';

@ComponentV2
export struct FormField {
  @Param label: string = '';
  @Param placeholder: string = '';
  @Param text: string = '';
  @Param password: boolean = false;
  @Param editable: boolean = true;
  @Param labelMarginTop: Length = 16;
  @Event onChange: (value: string) => void = () => {};

  build(): void {
    Column() {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: this.labelMarginTop, bottom: 6 })
      TextInput({ text: this.text, placeholder: this.placeholder })
        .width('100%')
        .height(44)
        .fontSize(14)
        .backgroundColor($r('app.color.surface_variant'))
        .borderRadius(10)
        .padding({ left: 14, right: 14 })
        .type(this.password ? InputType.Password : InputType.Normal)
        .enabled(this.editable)
        .onChange((value: string) => { this.onChange(value); })
    }
    .width('100%')
  }
}

/**
 * 选择字段：点击整行打开选择面板，用于「应用包名」这类由系统数据填充的值。
 * 手动输入由选择面板内的搜索框承担，避免字段既像输入框又像按钮。
 */
@ComponentV2
export struct FormPickField {
  @Param label: string = '';
  @Param value: string = '';
  @Param placeholder: string = '';
  @Param actionText: string = '选择';
  @Param labelMarginTop: Length = 16;
  @Event onPick: () => void = () => {};

  build(): void {
    Column() {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: this.labelMarginTop, bottom: 6 })
      Row() {
        Text(this.value.length > 0 ? this.value : this.placeholder)
          .fontSize(14)
          .fontColor(this.value.length > 0 ? $r('app.color.text_primary') : $r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(this.actionText)
          .fontSize(13)
          .fontColor($r('app.color.primary'))
          .padding({ left: 8 })
      }
      .width('100%')
      .height(44)
      .backgroundColor($r('app.color.surface_variant'))
      .borderRadius(10)
      .padding({ left: 14, right: 14 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => { this.onPick(); })
    }
    .width('100%')
  }
}

/**
 * 只读字段：用于展示不可编辑的固定值（例如 GGSuper 官方地址）。
 * 与 FormField 的区别仅在使用 Text 而非 TextInput，避免出现「看起来能输入」的错觉。
 */
@ComponentV2
export struct FormStaticField {
  @Param label: string = '';
  @Param value: string = '';
  @Param labelMarginTop: Length = 16;

  build(): void {
    Column() {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: this.labelMarginTop, bottom: 6 })
      Row() {
        Text(this.value)
          .fontSize(14)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .height(44)
      .backgroundColor($r('app.color.surface_variant'))
      .borderRadius(10)
      .padding({ left: 14, right: 14 })
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
  }
}

@ComponentV2
export struct FormSelectField {
  @Param label: string = '';
  @Param options: SelectOption[] = [];
  @Param selected: number = 0;
  @Param value: string = '';
  @Param editable: boolean = true;
  @Event onSelect: (index: number) => void = () => {};

  build(): void {
    Column() {
      Text(this.label)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: 16, bottom: 6 })
      Select(this.options)
        .selected(this.selected)
        .value(this.value)
        .onSelect((index: number) => { this.onSelect(index); })
        .width('100%')
        .height(44)
        .enabled(this.editable)
        .attributeModifier(new MenuMaterialModifier())
    }
    .width('100%')
  }
}

@ComponentV2
export struct FormHint {
  @Param text: string = '';

  build(): void {
    Text(this.text)
      .fontSize(12)
      .fontColor($r('app.color.text_tertiary'))
      .width('100%')
      .margin({ top: 6 })
  }
}

@ComponentV2
export struct FormSubHeading {
  @Param text: string = '';

  build(): void {
    Text(this.text)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary'))
      .width('100%')
      .margin({ top: 16, bottom: 10 })
  }
}
