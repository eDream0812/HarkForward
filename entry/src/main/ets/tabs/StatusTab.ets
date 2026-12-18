import { common, abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import {
  notificationExtensionSubscription
} from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppConfig } from '../models/AppConfig';
import { PushServer } from '../models/PushServer';
import { ForwardRule } from '../models/ForwardRule';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { preferences } from '@kit.ArkData';
import { BarkSender } from '../utils/BarkSender';
import { Logger } from '../utils/Logger';
import { LayoutUtil } from '../utils/LayoutUtil';
import { UiUtils } from '../utils/UiUtils';
import { ServerStore } from '../utils/ServerStore';
import { BluetoothUtil } from '../utils/BluetoothUtil';
import { GlassCardModifier } from '../utils/CardStyles';

@ComponentV2
export struct StatusTab {
  @Param isActive: boolean = false;
  @Param scroller: Scroller = new Scroller();
  @Param breakpoint: string = 'sm';
  @Param contentTopPad: number = LayoutUtil.TAB_CONTENT_TOP_PAD;
  @Param refreshTrigger: number = 0;
  @Local appConfig: AppConfig = new AppConfig();
  @Local isAclGranted: boolean = false;
  @Local isForwarding: boolean = false;
  @Local isCheckingPermission: boolean = false;
  @Local isSendingTest: boolean = false;
  @Local testResult: string = '';
  @Local serverStore: ServerStore = ServerStore.getInstance();
  @Event onForwardingChange: (isForwarding: boolean) => void = () => {};

  private context: common.UIAbilityContext | null = null;
  private aclPollTimer: number = -1;
  private configChangeTimer: number = -1;

  /** 玻璃卡片样式——复用 CardStyles 的唯一实现（@Styles 无法跨文件导出） */
  private readonly cardModifier: GlassCardModifier = new GlassCardModifier();

  private atManager: abilityAccessCtrl.AtManager | null = null;

  private onConfigChange = (data: Record<string, preferences.ValueType>): void => {
    if (this.configChangeTimer !== -1) {
      clearTimeout(this.configChangeTimer);
    }
    this.configChangeTimer = setTimeout(() => {
      this.configChangeTimer = -1;
      this.refreshAfterConfigChange();
    }, 100);
  };

  private async refreshAfterConfigChange(): Promise<void> {
    await this.serverStore.reload();
    await this.loadConfig();
  }

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.serverStore.init(this.context!);
    this.loadConfig();
    this.registerPermissionListener();
    this.registerConfigListener();
  }

  aboutToDisappear(): void {
    this.stopAclPolling();
    if (this.configChangeTimer !== -1) {
      clearTimeout(this.configChangeTimer);
      this.configChangeTimer = -1;
    }
    if (this.atManager) {
      try {
        const permList: Array<Permissions> = ['ohos.permission.ACCESS_BLUETOOTH'];
        this.atManager.off('selfPermissionStateChange', permList);
      } catch (e) {
        Logger.debug('Failed to unregister permission listener', e);
      }
      this.atManager = null;
    }
    this.unregisterConfigListener();
  }

  @Monitor('isActive')
  onActiveChange(): void {
    if (this.isActive) {
      this.loadConfig();
    } else {
      this.stopAclPolling();
    }
  }

  @Monitor('refreshTrigger')
  onRefreshTriggerChange(): void {
    this.loadConfig();
  }

  private async loadConfig(): Promise<void> {
    this.appConfig = await PreferencesUtil.getAppConfig(this.context!);
    await this.refreshStatus();
  }

  private async requestBluetoothPermission(): Promise<boolean> {
    if (!this.context) {
      return false;
    }
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const data = await atManager.requestPermissionsFromUser(this.context, ['ohos.permission.ACCESS_BLUETOOTH']);
      return data.authResults.length > 0 && data.authResults[0] === 0;
    } catch (e) {
      Logger.error('requestBluetoothPermission failed', e);
      return false;
    }
  }

  private async authorizeBluetooth(): Promise<void> {
    const granted = await this.requestBluetoothPermission();
    if (!granted) {
      UiUtils.showToast(this.getUIContext(), '未授权蓝牙权限');
      return;
    }
    const devices = await BluetoothUtil.getPairedDevicesInfo();
    if (devices.length === 0) {
      UiUtils.showAlert(
        this.getUIContext(),
        '未找到已配对设备',
        '请到系统「设置 > 蓝牙」开启蓝牙并配对设备后，再回来点击授权。',
        '知道了'
      );
      return;
    }
    const device = devices[0];
    this.appConfig.btAddress = device.address;
    await PreferencesUtil.saveAppConfig(this.appConfig, this.context!);
    UiUtils.showToast(this.getUIContext(),
      '已授权并绑定: ' + (device.name ? device.name : device.address));
  }

  private hasEnabledValidServer(): boolean {
    return this.serverStore.enabledCount > 0;
  }

  private hasBarkEncryptionIncomplete(): boolean {
    return this.serverStore.hasEncryptionIncomplete;
  }

  private async refreshStatus(): Promise<void> {
    this.isCheckingPermission = true;
    try {
      this.isAclGranted = await notificationExtensionSubscription.isUserGranted();
    } catch (e) {
      Logger.warn('Failed to query ACL grant state, assuming not granted', e);
      this.isAclGranted = false;
    }

    try {
      const infos: notificationExtensionSubscription.NotificationExtensionSubscriptionInfo[] =
        await notificationExtensionSubscription.getSubscribeInfo();
      this.isForwarding = infos.length > 0;
    } catch (e) {
      Logger.warn('Failed to query subscribe info, assuming not forwarding', e);
      this.isForwarding = false;
    }

    if (!this.isAclGranted && this.isForwarding) {
      try {
        await notificationExtensionSubscription.unsubscribe();
      } catch (e) {
        Logger.warn('Failed to unsubscribe notifications', e);
      }
      this.isForwarding = false;
    }

    Logger.info(`refreshStatus: acl=${this.isAclGranted}, forwarding=${this.isForwarding}`);
    this.isCheckingPermission = false;
    this.onForwardingChange(this.isForwarding);
  }

  private registerPermissionListener(): void {
    try {
      this.atManager = abilityAccessCtrl.createAtManager();
      const permList: Array<Permissions> = ['ohos.permission.ACCESS_BLUETOOTH'];
      this.atManager.on('selfPermissionStateChange', permList, (info: abilityAccessCtrl.PermissionStateChangeInfo) => {
        if (info.permissionName === 'ohos.permission.ACCESS_BLUETOOTH' &&
          info.change === abilityAccessCtrl.PermissionStateChangeType.PERMISSION_REVOKED_OPER) {
          if (this.isForwarding) {
            this.stopSubscription();
          }
        }
      });
    } catch (e) {
      Logger.warn('Permission listener registration failed', e);
    }
  }

  private registerConfigListener(): void {
    PreferencesUtil.registerChangeListener('status_tab',
      [PreferencesUtil.KEY_APP_CONFIG, PreferencesUtil.KEY_PUSH_SERVERS], this.onConfigChange);
  }

  private unregisterConfigListener(): void {
    PreferencesUtil.unregisterChangeListener('status_tab');
  }

  private async openSubscriptionSettings(): Promise<void> {
    try {
      await notificationExtensionSubscription.openSubscriptionSettings(this.context!);
      Logger.info('Subscription settings promise resolved, polling ACL status...');
      this.pollAclStatus();
    } catch (e) {
      const error = e as BusinessError;
      Logger.error(`Failed to open subscription settings: ${error.code} - ${error.message}`);
      UiUtils.showAlert(
        this.getUIContext(),
        '提示',
        `无法打开通知授权设置: ${error.message}`
      );
    }
  }

  private pollAclStatus(): void {
    this.stopAclPolling();
    const oldAclGranted: boolean = this.isAclGranted;
    let attempts: number = 0;
    const maxAttempts: number = 60;
    const intervalMs: number = 1000;

    this.aclPollTimer = setInterval((): void => {
      attempts++;
      notificationExtensionSubscription.isUserGranted().then((granted: boolean) => {
        if (granted !== oldAclGranted || attempts >= maxAttempts) {
          this.stopAclPolling();
          this.refreshStatus();
        }
      }).catch((): void => {
        Logger.debug('ACL status poll attempt failed');
        if (attempts >= maxAttempts) {
          this.stopAclPolling();
          this.refreshStatus();
        }
      });
    }, intervalMs);
  }

  private stopAclPolling(): void {
    if (this.aclPollTimer !== -1) {
      clearInterval(this.aclPollTimer);
      this.aclPollTimer = -1;
    }
  }

  private async startSubscription(): Promise<void> {
    await this.loadConfig();

    if (!this.hasEnabledValidServer()) {
      UiUtils.showAlert(
        this.getUIContext(),
        '配置不完整',
        '请先前往「转发」页添加并启用至少一个推送服务器',
        '知道了'
      );
      return;
    }

    if (!this.appConfig.btAddress || this.appConfig.btAddress.length === 0) {
      UiUtils.showAlert(
        this.getUIContext(),
        '未完成蓝牙授权',
        '请先在首页点击「授权访问蓝牙设备用于监听通知」完成授权。',
        '知道了'
      );
      return;
    }

    if (this.hasBarkEncryptionIncomplete()) {
      UiUtils.showAlert(
        this.getUIContext(),
        '加密配置不完整',
        '请前往「转发」页的服务器配置完成加密推送设置后再开启转发',
        '知道了'
      );
      return;
    }

    const rules: ForwardRule[] = await PreferencesUtil.getForwardRules(this.context!);
    let enabledRules: number = 0;
    for (let i = 0; i < rules.length; i++) {
      if (rules[i].enabled) {
        enabledRules++;
      }
    }
    if (enabledRules === 0) {
      UiUtils.showAlert(
        this.getUIContext(),
        '未配置转发规则',
        '当前没有任何启用的转发规则，开启后所有通知都会被过滤。请先在「转发」页创建并启用至少一条规则。',
        '知道了'
      );
      return;
    }

    try {
      const infos: notificationExtensionSubscription.NotificationExtensionSubscriptionInfo[] = [
        {
          addr: this.appConfig.btAddress,
          type: notificationExtensionSubscription.SubscribeType.BLUETOOTH
        }
      ];

      Logger.info(`Calling subscribe() with bluetooth addr: ${this.appConfig.btAddress}`);
      await notificationExtensionSubscription.subscribe(infos);
      this.isForwarding = true;
      this.onForwardingChange(true);
      Logger.info('Subscription started');
      // 持久化转发意图：应用更新后系统会清订阅，启动时据此自愈重订阅
      this.appConfig.forwardingEnabled = true;
      PreferencesUtil.saveAppConfig(this.appConfig, this.context!).catch((e: Error) => {
        Logger.warn('Failed to persist forwarding intent (start)', e.message);
      });

      UiUtils.showAlert(
        this.getUIContext(),
        '订阅成功',
        '通知订阅已启动，系统通知将自动转发到您的推送服务器',
        '确定'
      );
    } catch (e) {
      const error = e as BusinessError;
      Logger.error(`Failed to start subscription: ${error.code} - ${error.message}`);
      UiUtils.showAlert(
        this.getUIContext(),
        '订阅失败',
        `错误码: ${error.code}\n${error.message}`,
        '确定'
      );
    }
  }

  private async stopSubscription(): Promise<void> {
    try {
      await notificationExtensionSubscription.unsubscribe();
      this.isForwarding = false;
      this.onForwardingChange(false);
      Logger.info('Subscription stopped');
    } catch (e) {
      const error = e as BusinessError;
      Logger.error(`Failed to stop subscription: ${error.code} - ${error.message}`);
    }
    // 用户主动停止：无论 unsubscribe 成败，意图都记为关闭（自愈不得重开）
    this.appConfig.forwardingEnabled = false;
    PreferencesUtil.saveAppConfig(this.appConfig, this.context!).catch((e: Error) => {
      Logger.warn('Failed to persist forwarding intent (stop)', e.message);
    });
  }

  private async sendTestPush(): Promise<void> {
    const enabledServers = this.serverStore.getEnabledServers();
    if (enabledServers.length === 0) {
      UiUtils.showAlert(
        this.getUIContext(),
        '配置不完整',
        '请先配置并启用至少一个推送服务器',
        '确定'
      );
      return;
    }

    this.isSendingTest = true;
    this.testResult = '发送中...';

    try {
      let successCount = 0;
      let failMessages: string[] = [];
      for (let i = 0; i < enabledServers.length; i++) {
        const result = await BarkSender.testConnection(enabledServers[i]);
        if (result.success) {
          successCount++;
        } else {
          failMessages.push(result.message);
        }
      }
      if (failMessages.length === 0) {
        this.testResult = `测试成功！${successCount} 个服务器均已推送`;
      } else {
        this.testResult = `${successCount} 成功, ${failMessages.length} 失败\n${failMessages.join('\n')}`;
      }
    } catch (e) {
      Logger.error('Test push failed', e);
      this.testResult = `测试失败: ${(e as Error).message}`;
    } finally {
      this.isSendingTest = false;
    }
  }

  build(): void {
    Column() {
      Scroll(this.scroller) {
        Column() {
          Column() {
            this.StatusCard()
            this.ActionButtons()
            this.TestSection()
            this.UsageGuide()
          }
          .width('100%')
          .constraintSize({ maxWidth: LayoutUtil.contentMaxWidth(this.breakpoint) })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding(LayoutUtil.contentPadding(this.breakpoint, this.contentTopPad))
      }
      .layoutWeight(1)
      .clip(false)
      .scrollBar(BarState.Auto)
      .scrollBarWidth(4)
      .scrollBarColor($r('app.color.text_disabled'))
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
  }

  @Builder
  StatusCard(): void {
    Column() {
      Row() {
        Row().width(10).height(10).borderRadius(5)
          .backgroundColor(this.isForwarding ? $r('app.color.success') : $r('app.color.text_disabled'))
          .margin({ right: 12 })
        Column() {
          Text(this.isForwarding ? '运行中' : '未运行')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          if (this.hasEnabledValidServer()) {
            Text(`${this.serverStore.enabledCount} 个服务器已启用`)
              .fontSize(13)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 2 })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(this.hasEnabledValidServer() ? '已配置' : '未配置')
          .fontSize(12)
          .fontColor(this.hasEnabledValidServer() ? $r('app.color.success') : $r('app.color.danger'))
          .padding({ left: 10, right: 10, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(this.hasEnabledValidServer() ? $r('app.color.success_light') : $r('app.color.danger_light'))
      }
      .width('100%')
      .padding(16)
      .attributeModifier(this.cardModifier)
    }
    .width('100%')
    .margin({ bottom: 12 })
  }

  @Builder
  ActionButtons(): void {
    Column() {
      Button(this.isAclGranted ? '已授权通知访问' : '授权通知访问')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(48)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .backgroundColor(this.isAclGranted ? $r('app.color.primary_tint') : $r('app.color.primary'))
        .fontColor(this.isAclGranted ? $r('app.color.primary') : $r('app.color.on_primary'))
        .margin({ bottom: 10 })
        .enabled(!this.isForwarding && !this.isCheckingPermission)
        .opacity((!this.isForwarding && !this.isCheckingPermission) ? 1 : 0.7)
        .onClick(() => {
          this.openSubscriptionSettings();
        })

      this.BluetoothAuthCard()

      Button(this.isForwarding ? '停止转发' : '开始转发')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(48)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .backgroundColor(this.isForwarding ? $r('app.color.danger') : $r('app.color.success'))
        .fontColor($r('app.color.on_primary'))
        .enabled(this.isAclGranted)
        .opacity(this.isAclGranted ? 1 : 0.5)
        .onClick(() => {
          if (this.isForwarding) {
            this.stopSubscription();
          } else {
            this.startSubscription();
          }
        })
    }
    .width('100%')
    .margin({ bottom: 12 })
  }

  @Builder
  BluetoothAuthCard(): void {
    Column() {
      Text('订阅蓝牙设备（必填）')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .textAlign(TextAlign.Center)
      Button('授权访问蓝牙设备用于监听通知')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(44)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary'))
        .fontColor($r('app.color.on_primary'))
        .margin({ top: 12 })
        .enabled(!this.isForwarding)
        .opacity(this.isForwarding ? 0.5 : 1)
        .onClick(() => { this.authorizeBluetooth(); })
      Row() {
        Text('授权状态：')
          .fontSize(13)
          .fontColor($r('app.color.text_tertiary'))
        Text(this.appConfig.btAddress.length > 0 ? `已授权（${this.appConfig.btAddress}）` : '未授权')
          .fontSize(13)
          .fontColor(this.appConfig.btAddress.length > 0 ? $r('app.color.success') : $r('app.color.danger'))
          .fontWeight(FontWeight.Medium)
          .fontFamily('monospace')
      }
      .width('100%')
      .margin({ top: 10 })
    }
    .width('100%')
    .padding(16)
    .margin({ bottom: 10 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  TestSection(): void {
    Column() {
      Row() {
        Text('测试推送')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        if (this.isSendingTest) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color($r('app.color.primary'))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('向所有已启用的推送服务器发送测试推送，验证配置是否正确')
        .fontSize(13)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ top: 6 })

      Button('发送测试推送')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(40)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary_tint'))
        .fontColor($r('app.color.primary'))
        .margin({ top: 12 })
        .enabled(!this.isSendingTest && this.hasEnabledValidServer())
        .opacity((!this.isSendingTest && this.hasEnabledValidServer()) ? 1 : 0.5)
        .onClick(() => {
          this.sendTestPush();
        })

      if (this.testResult.length > 0) {
        Row() {
          Row().width(6).height(6).borderRadius(3)
            .backgroundColor(this.testResult.startsWith('测试成功') ? $r('app.color.success') : $r('app.color.danger'))
            .margin({ right: 6 })
          Text(this.testResult)
            .fontSize(13)
            .fontColor(this.testResult.startsWith('测试成功') ? $r('app.color.success') : $r('app.color.danger'))
        }
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding(16)
    .margin({ bottom: 12 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  UsageGuide(): void {
    Column() {
      Text('使用说明')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .margin({ bottom: 12 })

      this.GuideStep('1', '点击「授权通知访问」，在系统设置中允许应用读取通知')
      this.GuideStep('2', '点击「授权访问蓝牙设备用于监听通知」，绑定已配对的蓝牙设备')
      this.GuideStep('3', '前往「转发」页添加并启用推送服务器（支持 Bark、ntfy、钉钉、飞书、企业微信、Webhook 等）')
      this.GuideStep('4', '在「转发」页新建应用通知、短信或通话规则，只有命中规则的内容才会被转发')
      this.GuideStep('5', '回到本页点击「发送测试推送」，验证服务器配置是否正确')
      this.GuideStep('6', '点击「开始转发」启动通知监听')
    }
    .width('100%')
    .padding(16)
    .attributeModifier(this.cardModifier)
  }

  @Builder
  GuideStep(num: string, text: string): void {
    Row() {
      Text(num)
        .fontSize(12)
        .fontColor($r('app.color.primary'))
        .fontWeight(FontWeight.Bold)
        .width(22)
        .height(22)
        .textAlign(TextAlign.Center)
        .borderRadius(11)
        .backgroundColor($r('app.color.primary_tint'))
        .margin({ right: 12 })
      Text(text)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ top: 8, bottom: 8 })
  }
}
