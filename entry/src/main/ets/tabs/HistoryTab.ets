import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { NotificationRecord } from '../models/NotificationRecord';
import { RuleType } from '../models/ForwardRule';
import { PushServer } from '../models/PushServer';
import { BarkMessageParams } from '../models/BarkMessageParams';
import { NotificationHistoryManager } from '../utils/NotificationHistoryManager';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { BarkSender, BarkSendResult } from '../utils/BarkSender';
import { MessageTemplate, RenderedMessage, TemplateContext } from '../utils/MessageTemplate';
import { VerificationCodeUtil } from '../utils/VerificationCodeUtil';
import { Logger } from '../utils/Logger';
import { LayoutUtil } from '../utils/LayoutUtil';
import { UiUtils, MaterialConfig } from '../utils/UiUtils';
import {
  FILTER_INDEX_ALL,
  FILTER_INDEX_SUCCESS,
  FILTER_INDEX_FAILED,
  FILTER_INDEX_FILTERED,
  ruleTypeLabel
} from '../utils/Labels';
import { RecordStatus } from '../utils/Constants';

@ComponentV2
export struct HistoryTab {
  @Param isActive: boolean = false;
  @Param clearRequested: boolean = false;
  @Param filterIndex: number = 0;
  @Param contentOpacity: number = 1;
  @Param breakpoint: string = 'sm';
  @Param contentTopPad: number = LayoutUtil.HISTORY_TAB_CONTENT_TOP_PAD;
  @Local records: NotificationRecord[] = [];
  @Local selectedRecord: NotificationRecord | null = null;
  @Local showDetail: boolean = false;
  @Local isRefreshing: boolean = false;
  @Local isResending: boolean = false;
  @Local pullOffset: number = 0;
  @Local filteredRecords: NotificationRecord[] = [];

  @Param scroller: Scroller = new Scroller();
  private context: common.UIAbilityContext | null = null;
  private touchStartY: number = 0;
  private prefsStore: preferences.Preferences | null = null;
  private isLoadingData: boolean = false;

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.loadData();
    this.registerHistoryListener();
  }

  aboutToDisappear(): void {
    this.unregisterHistoryListener();
  }

  @Monitor('isActive')
  onIsActiveChange(): void {
    if (this.isActive) {
      this.loadData();
    }
  }

  @Monitor('clearRequested')
  onClearRequestedChange(): void {
    this.clearHistory();
  }

  @Monitor('filterIndex')
  onFilterIndexChange(): void {
    this.updateFilteredRecords();
  }

  private async reloadFromDisk(): Promise<void> {
    await PreferencesUtil.refreshStore(this.context!);
    await NotificationHistoryManager.load(this.context!);
  }

  private async loadData(): Promise<void> {
    if (this.isLoadingData) {
      return;
    }
    this.isLoadingData = true;
    try {
      await this.reloadFromDisk();
      await NotificationHistoryManager.reclassifyStalePending(this.context!);
      this.records = [...NotificationHistoryManager.getAll()];
      this.updateFilteredRecords();
    } finally {
      this.isLoadingData = false;
    }
  }

  private async registerHistoryListener(): Promise<void> {
    try {
      this.prefsStore = await preferences.getPreferences(this.context!, PreferencesUtil.PREF_NAME);
      this.prefsStore.on('dataChange', [PreferencesUtil.KEY_NOTIFICATION_HISTORY], this.onPrefsChange);
    } catch (e) {
      Logger.error('Failed to register preferences listener', e);
    }
  }

  private unregisterHistoryListener(): void {
    if (this.prefsStore) {
      try {
        this.prefsStore.off('dataChange', [PreferencesUtil.KEY_NOTIFICATION_HISTORY], this.onPrefsChange);
      } catch (e) {
        Logger.debug('Failed to unregister prefs dataChange listener', e);
      }
      this.prefsStore = null;
    }
  }

  private onPrefsChange = (data: Record<string, preferences.ValueType>): void => {
    this.loadData();
  };

  private updateFilteredRecords(): void {
    switch (this.filterIndex) {
      case FILTER_INDEX_SUCCESS:
        this.filteredRecords = this.records.filter((record: NotificationRecord) => record.status === RecordStatus.SUCCESS);
        break;
      case FILTER_INDEX_FAILED:
        // 「未送达」一档：包含彻底失败的，以及网络不可用、仍在离线队列等待补发的
        this.filteredRecords = this.records.filter((record: NotificationRecord) =>
          record.status === RecordStatus.FAILED || record.status === RecordStatus.OFFLINE_QUEUED);
        break;
      case FILTER_INDEX_FILTERED:
        this.filteredRecords = this.records.filter((record: NotificationRecord) => record.status === RecordStatus.FILTERED);
        break;
      case FILTER_INDEX_ALL:
      default:
        this.filteredRecords = [...this.records];
        break;
    }
  }

  private showToast(message: string): void {
    UiUtils.showToast(this.getUIContext(), message);
  }

  private async copyBundleName(bundleName: string): Promise<void> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, bundleName);
      await pasteboard.getSystemPasteboard().setData(data);
      this.showToast('包名已复制');
    } catch (e) {
      Logger.error('Copy bundle name failed', e);
      this.showToast('复制失败');
    }
  }

  private async clearHistory(): Promise<void> {
    UiUtils.showConfirm(
      this.getUIContext(),
      '确认清除',
      '确定要清除所有历史记录吗？此操作不可撤销。',
      '清除',
      (): void => {
        NotificationHistoryManager.clearAll(this.context!).then(() => {
          this.loadData();
          this.showToast('历史已清除');
        });
      },
      true
    );
  }

  private async deleteRecord(id: string): Promise<void> {
    await this.reloadFromDisk();
    await NotificationHistoryManager.deleteRecord(id, this.context!);
    this.showDetail = false;
    this.records = [...NotificationHistoryManager.getAll()];
    this.updateFilteredRecords();
  }

  private showRecordDetail(record: NotificationRecord): void {
    this.selectedRecord = record;
    this.showDetail = true;
  }

  /**
   * 手动重发一条历史通知。
   * 与扩展进程的转发逻辑保持一致：按当前全局/服务器模板渲染，发往所有已启用的服务器。
   * 重发结果回写到同一条历史记录（不新建记录），详情页内实时生效。
   */
  private async resendRecord(record: NotificationRecord): Promise<void> {
    if (this.isResending) {
      return;
    }
    this.isResending = true;
    try {
      await PreferencesUtil.refreshStore(this.context!);
      const appConfig = await PreferencesUtil.getAppConfig(this.context!);
      const servers: PushServer[] = (await PreferencesUtil.getPushServers(this.context!))
        .filter((server: PushServer): boolean => server.isUsable());
      if (servers.length === 0) {
        this.showToast('没有可用的推送服务器');
        return;
      }

      const defaultTitle: string = record.title;
      let defaultBody: string = record.body;
      if (record.additionalText && record.additionalText.length > 0) {
        defaultBody = `${defaultBody}\n${record.additionalText}`;
      }

      const verificationCode: string = record.verificationCode.length > 0
        ? record.verificationCode
        : VerificationCodeUtil.extract(record.body.length > 0 ? record.body : record.title);
      const tasks: Promise<BarkSendResult>[] = [];
      for (let i = 0; i < servers.length; i++) {
        const server: PushServer = servers[i];
        const templateContext = new TemplateContext();
        templateContext.appName = record.appName;
        templateContext.bundleName = record.bundleName;
        templateContext.title = record.title;
        templateContext.body = record.body;
        templateContext.additionalText = record.additionalText;
        templateContext.sender = record.ruleType === RuleType.SMS ? record.title : '';
        templateContext.receiveTime = record.receiveTime;
        templateContext.verificationCode = verificationCode;
        const rendered: RenderedMessage = MessageTemplate.resolve(
          appConfig.titleTemplate,
          appConfig.bodyTemplate,
          server.titleTemplate,
          server.bodyTemplate,
          '',
          '',
          templateContext,
          defaultTitle,
          defaultBody
        );
        tasks.push(
          BarkSender.send(server, rendered.title, rendered.body, record.appName,
            record.ruleType === RuleType.CALL,
            !rendered.titleCustom, verificationCode,
            server.isBark()
              ? BarkMessageParams.fromServer(server, templateContext, rendered.body)
              : null)
        );
      }

      const results: BarkSendResult[] = await Promise.all(tasks);
      let successCount: number = 0;
      let lastError: string = '';
      let firstResponse: string = '';
      for (let i = 0; i < results.length; i++) {
        if (results[i].success) {
          successCount++;
          if (firstResponse.length === 0) {
            firstResponse = results[i].responseBody;
          }
        } else {
          lastError = results[i].message;
        }
      }

      if (successCount > 0) {
        await NotificationHistoryManager.updateRecord(
          record.id,
          RecordStatus.SUCCESS,
          `重发成功（${successCount}/${servers.length} 个服务器）`,
          firstResponse,
          this.context!
        );
        this.showToast(`重发成功（${successCount}/${servers.length}）`);
      } else {
        await NotificationHistoryManager.updateRecord(
          record.id,
          RecordStatus.FAILED,
          lastError.length > 0 ? lastError : '重发失败',
          '',
          this.context!
        );
        this.showToast('重发失败');
      }

      await this.loadData();
      const refreshed: NotificationRecord | undefined =
        this.records.find((item: NotificationRecord): boolean => item.id === record.id);
      if (refreshed !== undefined) {
        this.selectedRecord = refreshed;
      }
    } catch (e) {
      Logger.error('Resend notification failed', e);
      this.showToast('重发失败，请重试');
    } finally {
      this.isResending = false;
    }
  }

  private appNameMaxWidth(): number {
    return this.breakpoint === 'sm' ? 120 : 200;
  }

  private statusMsgMaxWidth(): number {
    return this.breakpoint === 'sm' ? 180 : 300;
  }

  build(): void {
    Column() {
      Scroll(this.scroller) {
        Column() {
          Row() {
            if (this.isRefreshing || this.pullOffset > 0) {
              LoadingProgress()
                .width(20)
                .height(20)
                .color($r('app.color.primary'))
            }
          }
          .width('100%')
          .height(this.isRefreshing ? 36 : this.pullOffset)
          .justifyContent(FlexAlign.Center)

          if (this.filteredRecords.length === 0) {
            Column() {
              Text('暂无转发记录')
                .fontSize(16)
                .fontColor($r('app.color.text_tertiary'))
              Text('收到通知后将在此显示转发记录')
                .fontSize(13)
                .fontColor($r('app.color.text_disabled'))
                .margin({ top: 8 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
            .margin({ top: 80 })
          } else {
            Column({ space: 8 }) {
              ForEach(this.filteredRecords, (record: NotificationRecord) => {
                Column() {
                  this.RecordItem(record)
                }
                .onClick(() => {
                  this.showRecordDetail(record);
                })
              }, (record: NotificationRecord): string => `${record.id}_${record.status}_${record.statusMessage}`)
            }
            .width('100%')
            .constraintSize({ maxWidth: LayoutUtil.contentMaxWidth(this.breakpoint) })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(LayoutUtil.contentPadding(this.breakpoint, this.contentTopPad))
      }
      .layoutWeight(1)
      .align(Alignment.Top)
      .clip(false)
      .edgeEffect(EdgeEffect.Spring)
      .scrollBar(BarState.Auto)
      .scrollBarWidth(4)
      .scrollBarColor($r('app.color.text_disabled'))
      .onTouch((event: TouchEvent) => {
        if (this.isRefreshing) return;
        if (event.type === TouchType.Down) {
          const offset = this.scroller.currentOffset();
          if (offset.yOffset <= 0) {
            this.touchStartY = event.touches[0].y;
          }
        } else if (event.type === TouchType.Move) {
          if (this.scroller.currentOffset().yOffset <= 0) {
            const deltaY = event.touches[0].y - this.touchStartY;
            if (deltaY > 0) {
              this.pullOffset = Math.min(deltaY * 0.5, 80);
            } else {
              this.pullOffset = 0;
            }
          }
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          if (this.pullOffset >= 40) {
            this.isRefreshing = true;
            this.pullOffset = 0;
            this.loadData().then(() => {
              setTimeout(() => {
                this.isRefreshing = false;
              }, 1500);
            }).catch((e: Error) => {
              this.isRefreshing = false;
              Logger.error('Pull-to-refresh failed', e);
              this.showToast('刷新失败，请重试');
            });
          } else {
            this.pullOffset = 0;
          }
        }
      })
      .opacity(this.contentOpacity)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
    .bindSheet(!!this.showDetail, this.DetailSheet(), {
      detents: [SheetSize.MEDIUM],
      showClose: true,
      dragBar: false,
      title: { title: '通知详情' },
      systemMaterial: MaterialConfig.sheet(),
      onDisappear: () => {
        this.showDetail = false;
        this.selectedRecord = null;
      }
    })
  }

  @Builder
  RecordItem(record: NotificationRecord): void {
    Column() {
      Row() {
        Row() {
          Row().width(8).height(8).borderRadius(4)
            .backgroundColor(UiUtils.statusColor(record.status))
          Text(UiUtils.statusText(record.status))
            .fontSize(12)
            .fontColor(UiUtils.statusColor(record.status))
            .fontWeight(FontWeight.Medium)
            .margin({ left: 6 })
        }
        Text(ruleTypeLabel(record.ruleType))
          .fontSize(10)
          .fontColor($r('app.color.primary'))
          .fontWeight(FontWeight.Medium)
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .backgroundColor($r('app.color.primary_tint'))
          .borderRadius(6)
          .margin({ left: 6 })
        Blank()
        Text(record.appName || record.bundleName || '未知应用')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: this.appNameMaxWidth() })
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .backgroundColor($r('app.color.surface_variant'))
          .borderRadius(8)
      }
      .width('100%')

      if (record.title && record.title.length > 0) {
        Text(record.title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 8 })
      }

      Text(record.getSummary())
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 4 })

      Row() {
        Text(record.getFormattedTime())
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
        Blank()
        if (record.statusMessage.length > 0) {
          Text(record.statusMessage)
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: this.statusMsgMaxWidth() })
        }
      }
      .width('100%')
      .margin({ top: 8 })
    }
    .width('100%')
    .padding(14)
    .backgroundColor($r('app.color.surface_glass'))
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN, { colorMode: ThemeColorMode.SYSTEM, adaptiveColor: AdaptiveColor.DEFAULT, scale: 1.0 })
    .borderRadius(12)
  }

  @Builder
  DetailSheet(): void {
    Column() {
      if (this.selectedRecord) {
        Scroll() {
          Column() {
            this.DetailRow('状态', UiUtils.statusText(this.selectedRecord.status), UiUtils.statusColor(this.selectedRecord.status))
            this.DetailRow('类型', ruleTypeLabel(this.selectedRecord.ruleType), $r('app.color.primary'))
            this.DetailRow('来源应用', this.selectedRecord.appName || '未知', $r('app.color.text_primary'))
            this.BundleNameRow(this.selectedRecord.bundleName)
            this.DetailRow('通知标题', this.selectedRecord.title || '-', $r('app.color.text_primary'))
            this.DetailRowMultiLine('通知内容', this.selectedRecord.body || '-', $r('app.color.text_primary'))

            if (this.selectedRecord.additionalText) {
              this.DetailRowMultiLine('附加文本', this.selectedRecord.additionalText, $r('app.color.text_secondary'))
            }

            this.DetailRow('哈希码', this.selectedRecord.hashCode || '-', $r('app.color.text_tertiary'))
            this.DetailRow('接收时间', this.selectedRecord.getFormattedTime(), $r('app.color.text_secondary'))
            this.DetailRow('转发结果', this.selectedRecord.statusMessage || '-', $r('app.color.text_secondary'))

            if (this.selectedRecord.serverResponse) {
              this.DetailRowMultiLine('服务器响应', this.selectedRecord.serverResponse, $r('app.color.text_tertiary'))
            }

            if (this.selectedRecord.isFiltered) {
              this.DetailRowMultiLine('过滤原因', this.selectedRecord.filterReason, $r('app.color.warning'))
            }

          }
          .width('100%')
          .padding({ bottom: 8 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.TopStart)
        Divider().color($r('app.color.divider')).margin({ top: 8 })
        Row({ space: 12 }) {
          Button(this.isResending ? '重发中...' : '重发通知', { buttonStyle: ButtonStyleMode.NORMAL })
            .layoutWeight(1)
            .height(44)
            .enabled(!this.isResending)
            .onClick(() => {
              const record: NotificationRecord | null = this.selectedRecord;
              if (record !== null) {
                this.resendRecord(record);
              }
            })
          Button('删除此记录', { buttonStyle: ButtonStyleMode.EMPHASIZED, role: ButtonRole.ERROR })
            .layoutWeight(1)
            .height(44)
            .onClick(() => {
              const record: NotificationRecord | null = this.selectedRecord;
              if (record !== null) {
                this.deleteRecord(record.id);
              }
            })
        }
        .width('100%')
        .margin({ top: 12 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 16 })
  }

  @Builder
  BundleNameRow(bundleName: string): void {
    Row() {
      Text('应用包名')
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .constraintSize({ minWidth: 72 })
      Text(bundleName.length > 0 ? bundleName : '-')
        .fontSize(14)
        .fontColor($r('app.color.text_secondary'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (bundleName.length > 0) {
        Button('复制', { buttonStyle: ButtonStyleMode.TEXTUAL, controlSize: ControlSize.SMALL })
          .fontColor($r('app.color.warning'))
          .onClick(() => {
            this.copyBundleName(bundleName);
          })
      }
    }
    .width('100%')
    .margin({ top: 8, bottom: 8 })
  }

  @Builder
  DetailRow(label: string, value: string, valueColor: ResourceColor): void {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .constraintSize({ minWidth: 72 })
      Text(value)
        .fontSize(14)
        .fontColor(valueColor)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .margin({ top: 8, bottom: 8 })
  }

  @Builder
  DetailRowMultiLine(label: string, value: string, valueColor: ResourceColor): void {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .constraintSize({ minWidth: 72 })
        .align(Alignment.Top)
      Text(value)
        .fontSize(14)
        .fontColor(valueColor)
        .layoutWeight(1)
        .lineHeight(20)
    }
    .width('100%')
    .margin({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Top)
  }

}
