/**
 * 玻璃卡片样式——跨文件复用的唯一实现。
 *
 * **为什么不用 @Styles**：ArkTS 的 `@Styles` 只能在**定义它的文件内**使用，
 * 连全局 @Styles 也不能 export。历史上因此把同一段样式在 StatusTab / SettingsTab
 * 各抄了一份：改圆角或模糊风格要改两处，漏一处两个页面观感就不一致，且编译期零报错。
 *
 * `AttributeModifier` 是可以导出、可以跨文件复用的官方机制，故样式本体收在这里。
 * 用法：`.attributeModifier(this.cardModifier)`（组件内持一个实例复用即可）。
 */
export class GlassCardModifier implements AttributeModifier<CommonAttribute> {
  /** 卡片圆角——与列表项、按钮的视觉语言保持一致 */
  private readonly radius: number;

  constructor(radius: number = 16) {
    this.radius = radius;
  }

  applyNormalAttribute(instance: CommonAttribute): void {
    instance
      .backgroundColor($r('app.color.surface'))
      .backgroundBlurStyle(BlurStyle.COMPONENT_THIN, {
        colorMode: ThemeColorMode.SYSTEM,
        adaptiveColor: AdaptiveColor.DEFAULT,
        scale: 1.0
      })
      .borderRadius(this.radius);
  }
}
