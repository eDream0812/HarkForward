import { common } from '@kit.AbilityKit';
import { notificationExtensionSubscription } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppListUtil, AppPickerEntry } from '../utils/AppListUtil';
import { Logger } from '../utils/Logger';
import { UiUtils } from '../utils/UiUtils';

/**
 * 应用包名选择面板。
 *
 * 数据来自通知订阅授权列表（普通应用无法枚举全部已安装应用），
 * 读取失败或为空时回退到通知历史；搜索框同时承担「手动输入包名」。
 */
@ComponentV2
export struct AppPickerPanel {
  @Param selectedValue: string = '';
  @Param initialQuery: string = '';
  @Param useAppName: boolean = false;
  @Event onPick: (bundleName: string, appName: string) => void = () => {};
  @Event onCancel: () => void = () => {};
  @Local entries: AppPickerEntry[] = [];
  @Local keyword: string = '';
  @Local loading: boolean = true;
  @Local statusHint: string = '';

  aboutToAppear(): void {
    this.keyword = this.initialQuery;
    this.loadApps();
  }

  private async loadApps(): Promise<void> {
    this.loading = true;
    this.statusHint = '';
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const granted: AppPickerEntry[] = await AppListUtil.getNotificationGrantedApps(context);
      if (granted.length > 0) {
        this.entries = granted;
      } else {
        this.entries = await AppListUtil.getHistoryApps(context);
        this.statusHint = this.entries.length > 0
          ? '未读取到系统授权应用，已显示通知历史中的应用。'
          : '暂无可选应用：请先授权通知访问，或直接输入包名。';
      }
    } catch (e) {
      const err = e as BusinessError;
      Logger.warn(`读取通知授权应用失败: ${err.code} ${err.message}`, e);
      try {
        this.entries = await AppListUtil.getHistoryApps(context);
        this.statusHint = this.entries.length > 0
          ? '读取系统授权列表失败，已回退到通知历史中的应用。'
          : '读取应用列表失败：请检查通知访问授权，或直接输入包名。';
      } catch (historyError) {
        Logger.error('读取通知历史应用失败', historyError);
        this.entries = [];
        this.statusHint = '读取应用列表失败：请检查通知访问授权，或直接输入包名。';
      }
    } finally {
      this.loading = false;
    }
  }

  private filteredEntries(): AppPickerEntry[] {
    const key: string = this.keyword.trim().toLowerCase();
    if (key.length === 0) {
      return this.entries;
    }
    return this.entries.filter((entry: AppPickerEntry): boolean =>
      entry.appName.toLowerCase().indexOf(key) >= 0 ||
      entry.bundleName.toLowerCase().indexOf(key) >= 0);
  }

  private manualBundleName(): string {
    return this.keyword.trim();
  }

  private isSelected(entry: AppPickerEntry): boolean {
    if (this.useAppName) {
      return entry.appName === this.selectedValue;
    }
    return entry.bundleName === this.selectedValue;
  }

  private emptyHint(): string {
    if (this.entries.length > 0) {
      return '没有匹配的应用，可直接使用搜索框中的包名。';
    }
    return this.statusHint.length > 0 ? this.statusHint : '暂无可选应用。';
  }

  private async openSubscriptionSettings(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      await notificationExtensionSubscription.openSubscriptionSettings(context);
      this.loadApps();
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`打开通知授权设置失败: ${err.code} ${err.message}`, e);
      UiUtils.showAlert(this.getUIContext(), '提示', `无法打开通知授权设置：${err.message}`);
    }
  }

  build(): void {
    Column() {
      Row() {
        Row() {
          Text('返回')
            .fontSize(14)
            .fontColor($r('app.color.primary'))
        }
        .width(48)
        .height(44)
        .alignItems(VerticalAlign.Center)
        .onClick(() => { this.onCancel(); })
        Text('选择应用')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
        Row() {
          Text('刷新')
            .fontSize(14)
            .fontColor($r('app.color.primary'))
        }
        .width(48)
        .height(44)
        .justifyContent(FlexAlign.End)
        .alignItems(VerticalAlign.Center)
        .onClick(() => { this.loadApps(); })
      }
      .width('100%')
      .height(44)
      .alignItems(VerticalAlign.Center)

      TextInput({ text: this.keyword, placeholder: '搜索应用名称或包名' })
        .width('100%')
        .height(42)
        .fontSize(14)
        .backgroundColor($r('app.color.surface_variant'))
        .borderRadius(10)
        .padding({ left: 14, right: 14 })
        .onChange((value: string) => { this.keyword = value; })

      Text('列表为已授权本应用读取通知的应用；也可在搜索框输入任意文本。')
        .fontSize(12)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
        .margin({ top: 8 })

      if (this.statusHint.length > 0) {
        Text(this.statusHint)
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .margin({ top: 6 })
      }

      if (this.loading) {
        Column() {
          LoadingProgress().width(28).height(28)
          Text('正在读取应用...')
            .fontSize(13)
            .fontColor($r('app.color.text_tertiary'))
            .margin({ top: 8 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.filteredEntries().length === 0) {
        Column() {
          Text(this.emptyHint())
            .fontSize(13)
            .fontColor($r('app.color.text_tertiary'))
            .textAlign(TextAlign.Center)
            .width('100%')
          if (this.entries.length === 0) {
            Button('打开通知授权设置')
              .type(ButtonType.Capsule)
              .height(38)
              .fontSize(14)
              .backgroundColor($r('app.color.primary_tint'))
              .fontColor($r('app.color.primary'))
              .margin({ top: 12 })
              .onClick(() => { this.openSubscriptionSettings(); })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ left: 12, right: 12 })
      } else {
        List() {
          ForEach(this.filteredEntries(), (entry: AppPickerEntry) => {
            ListItem() {
              Row() {
                Column() {
                  Text(entry.appName)
                    .fontSize(14)
                    .fontColor($r('app.color.text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text(entry.bundleName)
                    .fontSize(11)
                    .fontColor($r('app.color.text_tertiary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                    .margin({ top: 2 })
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                if (this.isSelected(entry)) {
                  Text('已选')
                    .fontSize(12)
                    .fontColor($r('app.color.primary'))
                    .padding({ left: 8 })
                }
              }
              .width('100%')
              .height(56)
              .padding({ left: 10, right: 10 })
              .alignItems(VerticalAlign.Center)
              .borderRadius(10)
              .backgroundColor(this.isSelected(entry)
                ? $r('app.color.primary_tint')
                : Color.Transparent)
              .onClick(() => { this.onPick(entry.bundleName, entry.appName); })
            }
          }, (entry: AppPickerEntry) => entry.bundleName)
        }
        .width('100%')
        .layoutWeight(1)
        .divider({ strokeWidth: 0.5, color: $r('app.color.divider') })
        .scrollBar(BarState.Auto)
      }

      if (this.manualBundleName().length > 0) {
        Row() {
          Text(`使用「${this.manualBundleName()}」${this.useAppName ? '作为应用名称' : '作为包名'}`)
            .fontSize(14)
            .fontColor($r('app.color.primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .height(42)
        .justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.surface_variant'))
        .borderRadius(21)
        .margin({ top: 10 })
        .onClick(() => { this.onPick(this.manualBundleName(), this.manualBundleName()); })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 4, bottom: 16 })
    .alignItems(HorizontalAlign.Start)
  }
}
