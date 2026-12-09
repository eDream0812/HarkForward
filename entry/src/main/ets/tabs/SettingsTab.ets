import { window } from '@kit.ArkUI';
import { abilityAccessCtrl, bundleManager, common, ConfigurationConstant, Want } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { commentManager } from '@kit.AppGalleryKit';
import { AppConfig } from '../models/AppConfig';
import { PushServer } from '../models/PushServer';
import { ServerSheet } from '../components/ServerSheet';
import { FilterMode, ThemeMode } from '../utils/Constants';
import { UiUtils, MaterialConfig } from '../utils/UiUtils';
import { ControlMaterialModifier, MenuMaterialModifier } from '../components/MaterialModifier';
import { deviceInfo } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { BarkSender } from '../utils/BarkSender';
import { Logger } from '../utils/Logger';
import { BluetoothUtil } from '../utils/BluetoothUtil';
import { AppListUtil } from '../utils/AppListUtil';
import { LayoutUtil } from '../utils/LayoutUtil';
import { CallForwardUtil } from '../utils/CallForwardUtil';
import { ServerStore } from '../utils/ServerStore';
import { AssetKeyStore } from '../utils/AssetKeyStore';
import { serverTypeDisplayName, serverTypeBadgeColor } from '../utils/ServerTypes';
import { FILTER_MODE_OPTIONS, THEME_OPTIONS, MATERIAL_OPTIONS } from '../utils/Labels';
import { OPEN_SOURCE_URL } from '../utils/AboutLinks';
import { GlassCardModifier } from '../utils/CardStyles';

@ComponentV2
export struct SettingsTab {
  @Param isActive: boolean = false;
  @Param scroller: Scroller = new Scroller();
  @Param breakpoint: string = 'sm';
  @Param resetRequested: boolean = false;
  @Param isForwarding: boolean = false;
  @Local appConfig: AppConfig = new AppConfig();
  @Local serverStore: ServerStore = ServerStore.getInstance();
  @Local servers: PushServer[] = [];
  @Local isTesting: boolean = false;
  @Local testResult: string = '';
  @Local filterBundleInput: string = '';
  /**
   * 「最大历史记录数」输入框自己的内容。
   *
   * 刻意不让 TextInput 直接绑 `appConfig.maxHistoryCount`：
   * 那样每敲一个字符都会改状态 → 组件重渲染 → 输入框被状态值重建，
   * 既会打断输入，还可能把重建时的旧值回写进配置（表现为改完重启又变回 500）。
   * 输入框内容只由用户输入驱动，解析出的数字再单向落进 appConfig。
   */
  @Local maxHistoryInput: string = '';
  @Local selectedFilterMode: number = 0;
  @Local selectedTheme: number = 0;
  @Local selectedMaterial: number = 0;
  @Local materialUnsupported: boolean = false;
  @Local showFilterList: boolean = false;
  @Local showServerSheet: boolean = false;
  @Local appVersion: string = '';
  @Local editingServer: PushServer | null = null;
  @Local isLoading: boolean = false;

  private context: common.UIAbilityContext | null = null;

  /**
   * 加载配置期间用户已经改动过输入框。
   * `saveAppConfigOnly` 在 isLoading 时会丢弃保存（否则会用半旧状态覆盖磁盘），
   * 被丢弃的改动记在这里，等加载完成后补存，避免用户白改一次。
   */
  private pendingSave: boolean = false;

  private get locked(): boolean { return this.isForwarding; }

  private syncServers(): void {
    this.servers = [...this.serverStore.servers];
  }

  /** 玻璃卡片样式——复用 CardStyles 的唯一实现（@Styles 无法跨文件导出） */
  private readonly cardModifier: GlassCardModifier = new GlassCardModifier();

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (deviceInfo.distributionOSApiVersion < 260000) {
      this.materialUnsupported = true;
    }
    this.serverStore.init(this.context!);
    this.syncServers();
    this.loadConfig();
    this.loadAppVersion();
  }

  @Monitor('isActive')
  onActiveChange(): void {
    if (this.isActive) {
      this.syncServers();
      this.loadConfig();
    }
  }

  @Monitor('resetRequested')
  onResetRequestedChange(): void {
    this.showResetDialog();
  }

  private async loadConfig(): Promise<void> {
    this.isLoading = true;
    this.appConfig = await PreferencesUtil.getAppConfig(this.context!);
    await PreferencesUtil.consolidateLearnedNames(this.appConfig, this.context!);
    // 只在首次（输入框还是空的）用磁盘值初始化：用户已经敲过的内容不能被加载覆盖
    if (this.maxHistoryInput.length === 0) {
      this.maxHistoryInput = this.appConfig.maxHistoryCount.toString();
    }
    this.selectedFilterMode = this.appConfig.filterMode === FilterMode.BLACKLIST ? 0 : 1;
    this.selectedTheme = this.themeToIndex(this.appConfig.themeMode);
    this.selectedMaterial = this.appConfig.immersiveMaterial ? 0 : 1;
    this.isLoading = false;
    // 加载期间被守卫挡下的改动，在这里补存
    if (this.pendingSave) {
      this.pendingSave = false;
      this.saveAppConfigOnly();
    }
  }

  private async loadAppVersion(): Promise<void> {
    try {
      const bundleInfo = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.appVersion = bundleInfo.versionName;
    } catch (e) {
      // 保底显示值；正常情况下总能取到 bundleInfo.versionName
      this.appVersion = '2.3.0';
      Logger.warn('Failed to read bundle version, using fallback', e);
    }
  }

  private themeToIndex(mode: string): number {
    if (mode === ThemeMode.LIGHT) return 1;
    if (mode === ThemeMode.DARK) return 2;
    return 0;
  }

  private indexToTheme(index: number): string {
    return [ThemeMode.SYSTEM, ThemeMode.LIGHT, ThemeMode.DARK][index] ?? ThemeMode.SYSTEM;
  }

  /**
   * 沉浸光感切换：保存后立即关闭应用，用户重新打开完成材质切换。
   * MaterialConfig 标志在 EntryAbility 启动时读入，故必须重启生效。
   */
  private onMaterialSelect(index: number): void {
    const enabled = index === 0;
    if (enabled === this.appConfig.immersiveMaterial) {
      return;
    }
    this.selectedMaterial = index;
    this.appConfig.immersiveMaterial = enabled;
    this.saveAppConfigOnly()
      .then(() => {
        this.context?.terminateSelf().catch((e: Error) => {
          Logger.error('terminateSelf failed', e.message);
        });
      })
      .catch((e: Error) => {
        Logger.error('save material setting failed', e.message);
      });
  }

  private applyColorMode(themeMode: string): void {
    if (!this.context) return;
    let mode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    if (themeMode === ThemeMode.LIGHT) {
      mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    } else if (themeMode === ThemeMode.DARK) {
      mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    try {
      this.context.getApplicationContext().setColorMode(mode);
    } catch (e) {
      Logger.error('applyColorMode failed', e);
    }
    const isDark = mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    const contentColor = isDark ? '#FFFFFF' : '#000000';
    try {
      window.getLastWindow(this.context).then((mainWindow: window.Window) => {
        mainWindow.setWindowSystemBarProperties({
          statusBarColor: '#00000000',
          statusBarContentColor: contentColor,
          navigationBarColor: '#00000000',
          navigationBarContentColor: contentColor
        });
      });
    } catch (e) {
      Logger.error('setWindowSystemBarProperties failed', e);
    }
  }

  private showToast(message: string): void {
    UiUtils.showToast(this.getUIContext(), message);
  }

  private showResetDialog(): void {
    UiUtils.showConfirm(
      this.getUIContext(),
      '重置配置',
      '确定要重置所有配置为默认值吗？此操作不可撤销。',
      '重置',
      (): void => {
        this.resetConfig();
      },
      true
    );
  }

  private async resetConfig(): Promise<void> {
    await PreferencesUtil.saveAppConfig(new AppConfig(), this.context!);
    await this.serverStore.clear();
    this.appConfig = new AppConfig();
    this.maxHistoryInput = this.appConfig.maxHistoryCount.toString();
    this.selectedFilterMode = 0;
    this.selectedTheme = 0;
    this.selectedMaterial = 0;
    this.filterBundleInput = '';
    this.pendingSave = false;
    this.syncServers();
    this.applyColorMode(ThemeMode.SYSTEM);
    this.showToast('配置已重置');
  }

  private async saveAppConfigOnly(): Promise<void> {
    if (this.isLoading) return;
    try {
      await PreferencesUtil.saveAppConfig(this.appConfig, this.context!);
    } catch (e) {
      Logger.error('saveAppConfigOnly failed', e);
    }
  }

  private async testAllServers(): Promise<void> {
    const enabledServers = this.serverStore.getEnabledServers();
    if (enabledServers.length === 0) {
      this.showToast('没有可用的已启用服务器');
      return;
    }
    this.isTesting = true;
    this.testResult = '';
    try {
      let successCount = 0;
      let failMessages: string[] = [];
      for (let i = 0; i < enabledServers.length; i++) {
        const result = await BarkSender.testConnection(enabledServers[i], this.appConfig);
        if (result.success) {
          successCount++;
        } else {
          failMessages.push(`${enabledServers[i].name || enabledServers[i].serverUrl}: ${result.message}`);
        }
      }
      if (failMessages.length === 0) {
        this.testResult = `${successCount} 个服务器测试成功！`;
      } else {
        this.testResult = `${successCount} 成功, ${failMessages.length} 失败: ${failMessages.join('; ')}`;
      }
      this.showToast(this.testResult);
    } catch (e) {
      Logger.error('Connection test failed', e);
      this.testResult = `测试失败: ${(e as Error).message}`;
      this.showToast(this.testResult);
    } finally {
      this.isTesting = false;
    }
  }

  private async addFilterBundle(): Promise<void> {
    const input = this.filterBundleInput.trim();
    if (input.length === 0) {
      this.showToast('请输入应用名称或包名');
      return;
    }
    if (input.includes('.')) {
      // 含“.”视为包名：与原逻辑一致，添加后解析显示名
      if (this.appConfig.filteredBundles.includes(input)) {
        this.showToast('该应用已在列表中');
        return;
      }
      this.appConfig.filteredBundles.push(input);
      if (!this.appConfig.bundleNameMap.has(input) && this.context) {
        const label = await AppListUtil.resolveAppName(this.context!, input);
        this.appConfig.bundleNameMap.set(input, label);
      }
    } else {
      // 否则视为应用名称：暂不解析包名，转发通知命中时由扩展进程自动学习
      if (this.appConfig.filteredAppNames.includes(input)) {
        this.showToast('该应用名称已在列表中');
        return;
      }
      this.appConfig.filteredAppNames.push(input);
      this.appConfig.filteredAppNames = [...this.appConfig.filteredAppNames];
    }
    this.filterBundleInput = '';
    this.showToast('已添加');
    this.saveAppConfigOnly();
  }

  private removeFilterBundle(bundle: string): void {
    const idx = this.appConfig.filteredBundles.indexOf(bundle);
    if (idx >= 0) {
      this.appConfig.filteredBundles.splice(idx, 1);
      this.appConfig.filteredBundles = [...this.appConfig.filteredBundles];
      this.appConfig.bundleNameMap.delete(bundle);
    }
    this.saveAppConfigOnly();
  }

  private removeFilterAppName(name: string): void {
    const idx = this.appConfig.filteredAppNames.indexOf(name);
    if (idx >= 0) {
      this.appConfig.filteredAppNames.splice(idx, 1);
      this.appConfig.filteredAppNames = [...this.appConfig.filteredAppNames];
    }
    this.saveAppConfigOnly();
  }

  private async requestBluetoothPermission(): Promise<boolean> {
    if (!this.context) return false;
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
      this.showToast('未授权蓝牙权限');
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
    this.saveAppConfigOnly();
    this.showToast('已授权并绑定: ' + (device.name ? device.name : device.address));
  }

  private openAddServer(): void {
    this.editingServer = null;
    this.showServerSheet = true;
  }

  private openEditServer(server: PushServer): void {
    this.editingServer = server;
    this.showServerSheet = true;
  }

  private handleServerSaved(server: PushServer): void {
    if (this.editingServer) {
      this.serverStore.updateServer(server);
    } else {
      this.serverStore.addServer(server);
    }
    this.syncServers();
    this.showToast(this.editingServer ? '服务器已更新' : '服务器已添加');
    this.showServerSheet = false;
  }

  private handleServerSheetClose(): void {
    this.showServerSheet = false;
  }

  private showDeleteConfirm(server: PushServer): void {
    const displayName = server.name || server.serverUrl || '该服务器';
    UiUtils.showConfirm(
      this.getUIContext(),
      '删除服务器',
      `确定要删除「${displayName}」吗？此操作不可撤销。`,
      '删除',
      (): void => {
        this.deleteServer(server);
      },
      true
    );
  }

  private deleteServer(server: PushServer): void {
    this.serverStore.removeServer(server.id);
    this.syncServers();
    this.showToast('已删除');
  }

  // ==================== 服务器配置导出/导入（换机备份迁移） ====================

  /**
   * 导出全部服务器配置。
   *
   * 导出文件是**明文敏感信息**（地址、设备密钥、Token、密码、Bark 加密密钥），
   * 先弹确认框让用户知情，再走系统保存对话框（无需存储权限）。
   */
  private exportServersConfig(): void {
    if (this.servers.length === 0) {
      this.showToast('暂无服务器配置');
      return;
    }
    UiUtils.showConfirm(
      this.getUIContext(),
      '导出服务器配置',
      `将导出 ${this.servers.length} 个服务器的完整配置。文件包含服务器地址、设备密钥、Token、密码、加密密钥等敏感信息（明文），请妥善保管，避免分享给他人。`,
      '导出',
      (): void => {
        this.doExportServersConfig();
      },
      false
    );
  }

  private async doExportServersConfig(): Promise<void> {
    if (!this.context) {
      return;
    }
    try {
      const parts: string[] = [];
      for (let i = 0; i < this.servers.length; i++) {
        const server = this.servers[i];
        const raw: Record<string, Object> = JSON.parse(server.toJson()) as Record<string, Object>;
        // 加密密钥仅内存态、不落盘（真实密钥存 Asset Store Kit）：
        // 导出时按需取出附加到条目上，导入端 fromJson 读到后经既有
        // 保存链路（syncOnSave）自动写回资产库，两侧都不需要额外的密钥搬运代码
        if (server.isBark()) {
          const key: string = await AssetKeyStore.loadKey(server.id);
          if (key.length > 0) {
            raw['encryptionKey'] = key;
          }
        }
        parts.push(JSON.stringify(raw));
      }
      const d = new Date();
      const exportedAt: string = `${d.getFullYear()}-${this.pad2Num(d.getMonth() + 1)}-${this.pad2Num(d.getDate())} ` +
        `${this.pad2Num(d.getHours())}:${this.pad2Num(d.getMinutes())}:${this.pad2Num(d.getSeconds())}`;
      const content: string = `{"app":"harmonysend-server-config","version":1,` +
        `"exportedAt":${JSON.stringify(exportedAt)},"servers":[${parts.join(',')}]}`;
      const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [this.configExportFileName()];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context);
      const uris: string[] = await docPicker.save(saveOptions);
      if (!uris || uris.length === 0) {
        return; // 用户取消保存
      }
      const file: fileIo.File = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE);
      fileIo.writeSync(file.fd, content);
      fileIo.closeSync(file);
      // 只记录数量：导出内容含明文凭据，不进日志（format 脱敏只是兜底）
      Logger.info(`Exported ${parts.length} server configs`);
      this.showToast('导出成功');
    } catch (e) {
      Logger.error('Export server configs failed', e);
      this.showToast('导出失败');
    }
  }

  /** 导出文件名：harmonysend-servers-261030-153000.json */
  private configExportFileName(): string {
    const d = new Date();
    return `harmonysend-servers-${this.pad2Num(d.getFullYear() % 100)}${this.pad2Num(d.getMonth() + 1)}${this.pad2Num(d.getDate())}` +
      `-${this.pad2Num(d.getHours())}${this.pad2Num(d.getMinutes())}${this.pad2Num(d.getSeconds())}.json`;
  }

  private async importServersConfig(): Promise<void> {
    if (!this.context) {
      return;
    }
    try {
      const selectOptions: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      selectOptions.maxSelectNumber = 1;
      selectOptions.fileSuffixFilters = ['.json'];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context);
      const uris: string[] = await docPicker.select(selectOptions);
      if (!uris || uris.length === 0) {
        return; // 用户取消选择
      }
      const file: fileIo.File = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY);
      let content: string = '';
      try {
        // readTextSync 只接受沙箱路径，picker 返回的 URI 必须经 fd 读取
        const stat: fileIo.Stat = fileIo.statSync(file.fd);
        const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
        fileIo.readSync(file.fd, buffer);
        content = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer));
      } finally {
        fileIo.closeSync(file);
      }
      await this.importServersFromJson(content);
    } catch (e) {
      Logger.error('Import server configs failed', e);
      this.showToast('导入失败');
    }
  }

  /**
   * 解析导出文件并追加导入。
   *
   * 语义去重：同类型服务器的身份字段（地址/密钥/Token 等）与现有
   * 或本次已导入的任一服务器一致即视为重复跳过；id 一律重新生成
   * （导出文件里是旧设备的 id，直接沿用可能撞上本机现有服务器）。
   */
  private async importServersFromJson(content: string): Promise<void> {
    let envelope: Record<string, Object>;
    try {
      envelope = JSON.parse(content) as Record<string, Object>;
    } catch (e) {
      this.showToast('文件格式无效');
      return;
    }
    const serversField: Object | undefined = envelope['servers'];
    if (envelope['app'] !== 'harmonysend-server-config' || !Array.isArray(serversField)) {
      this.showToast('文件格式无效');
      return;
    }
    const rawServers: Object[] = serversField as Object[];
    const existingSigs: Set<string> = new Set<string>();
    const current: PushServer[] = this.serverStore.servers;
    for (let i = 0; i < current.length; i++) {
      existingSigs.add(this.serverSignature(current[i]));
    }
    let imported: number = 0;
    let skippedDup: number = 0;
    for (let i = 0; i < rawServers.length; i++) {
      const server: PushServer = PushServer.fromJson(JSON.stringify(rawServers[i]));
      // 畸形条目（fromJson 兜底返回空配置）：既无有效配置又无名称，直接丢弃
      if (!server.isValid() && server.name.length === 0) {
        continue;
      }
      const sig: string = this.serverSignature(server);
      if (existingSigs.has(sig)) {
        skippedDup++;
        continue;
      }
      server.id = PushServer.generateId();
      await this.serverStore.addServer(server);
      existingSigs.add(sig);
      imported++;
    }
    if (imported > 0) {
      this.syncServers();
    }
    Logger.info(`Server config import: imported=${imported} duplicate=${skippedDup} total=${rawServers.length}`);
    if (imported > 0) {
      this.showToast(skippedDup > 0
        ? `导入 ${imported} 个服务器（跳过 ${skippedDup} 个重复）`
        : `导入 ${imported} 个服务器`);
    } else {
      this.showToast(skippedDup > 0 ? '均为重复配置，未导入' : '文件中没有可导入的服务器');
    }
  }

  /** 去重签名：类型 + 各通道的身份字段，与配置无关（改名/改分组不算重复） */
  private serverSignature(server: PushServer): string {
    return [
      server.type,
      server.serverUrl,
      server.deviceKey,
      server.dingtalkSecret,
      server.ggsuperToken,
      server.feishuAppId,
      server.feishuReceiveId,
      server.wecomCorpId,
      server.wecomAgentId
    ].join('|');
  }

  build(): void {
    Column() {
      Column() {
        Scroll(this.scroller) {
          Column() {
            Column() {
              if (this.isForwarding) {
                Row() {
                  Text('转发运行中，部分配置已锁定。停止转发后可修改。')
                    .fontSize(13).fontColor($r('app.color.text_tertiary'))
                    .textAlign(TextAlign.Center)
                    .width('100%')
                }
                .justifyContent(FlexAlign.Center)
                .width('100%')
                .padding(12)
                .borderRadius(10)
                .backgroundColor($r('app.color.surface_variant'))
                .margin({ bottom: 12 })
              }
              this.ThemeSection()
              this.ServerSection()
              this.SubscribeSection()
              this.ContentSection()
              this.CallForwardSection()
              this.LogSection()
              this.FilterSection()
              this.HistorySection()
              this.ActionSection()
              this.AboutSection()
            }
            .width('100%')
            .constraintSize({ maxWidth: LayoutUtil.contentMaxWidth(this.breakpoint) })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding(LayoutUtil.contentPadding(this.breakpoint, LayoutUtil.TAB_CONTENT_TOP_PAD))
        }
        .clip(false)
        .scrollBar(BarState.Auto)
        .scrollBarWidth(4)
        .scrollBarColor($r('app.color.text_disabled'))
        .edgeEffect(EdgeEffect.Spring)
      }
      .layoutWeight(1)

      Column()
        .width(0)
        .height(0)
        .bindSheet($$this.showFilterList, this.FilterListSheet(), {
          detents: [SheetSize.MEDIUM],
          showClose: true,
          dragBar: false,
          title: { title: `${this.appConfig.filterMode === FilterMode.BLACKLIST ? '黑' : '白'}名单应用`, subtitle: `共 ${this.appConfig.filteredBundles.length + this.appConfig.filteredAppNames.length} 个应用` },
          systemMaterial: MaterialConfig.sheet(),
          onDisappear: () => {}
        })

      ServerSheet({
        locked: this.locked,
        breakpoint: this.breakpoint,
        show: this.showServerSheet,
        editingServer: this.editingServer,
        onSave: (server: PushServer) => { this.handleServerSaved(server); },
        onClose: () => { this.handleServerSheetClose(); }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder
  FilterListSheet(): void {
    Column() {
      if (this.appConfig.filteredBundles.length + this.appConfig.filteredAppNames.length > 0) {
        Scroll() {
          Column() {
            ForEach(this.appConfig.filteredBundles, (bundle: string) => {
              Row() {
                Column() {
                  Text(this.appConfig.bundleNameMap.get(bundle) ?? bundle)
                    .fontSize(15).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  Text(bundle)
                    .fontSize(12).fontColor($r('app.color.text_tertiary')).fontFamily('monospace')
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').margin({ top: 2 })
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Button('删除', { buttonStyle: ButtonStyleMode.NORMAL, role: ButtonRole.ERROR, controlSize: ControlSize.SMALL })
                  .onClick(() => { this.removeFilterBundle(bundle); })
              }.width('100%').alignItems(VerticalAlign.Center).padding({ top: 12, bottom: 12 })
              Divider().color($r('app.color.divider')).strokeWidth(0.5)
            }, (bundle: string) => bundle)
            ForEach(this.appConfig.filteredAppNames, (name: string) => {
              Row() {
                // 按名称添加的条目：学习到包名前仅显示名称，学习后迁移为上方“名称+包名”样式
                Text(name)
                  .fontSize(15).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                Button('删除', { buttonStyle: ButtonStyleMode.NORMAL, role: ButtonRole.ERROR, controlSize: ControlSize.SMALL })
                  .onClick(() => { this.removeFilterAppName(name); })
              }.width('100%').alignItems(VerticalAlign.Center).padding({ top: 12, bottom: 12 })
              Divider().color($r('app.color.divider')).strokeWidth(0.5)
            }, (name: string) => 'name:' + name)
          }
          .width('100%')
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.TopStart)
      } else {
        Column() {
          Text('暂无应用').fontSize(15).fontColor($r('app.color.text_tertiary'))
        }.layoutWeight(1).justifyContent(FlexAlign.Center)
      }
    }.padding({ left: 20, right: 20, top: 16, bottom: 16 }).height('100%')
  }

  @Builder
  SectionHeader(title: string): void {
    Text(title)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary'))
      .margin({ bottom: 14 })
  }

  /**
   * 凭据脱敏：保留首尾各 4 位，中间以 **** 代替。
   * 仅用于列表展示防偷窥；编辑表单内仍显示完整值以便修改。
   */
  private maskSecret(value: string): string {
    if (value.length === 0) {
      return '';
    }
    if (value.length <= 8) {
      return '****';
    }
    return value.substring(0, 4) + '****' + value.substring(value.length - 4);
  }

  /** 列表展示用的推送地址：设备凭证部分脱敏 */
  private maskedPushUrl(server: PushServer): string {
    const baseUrl = server.serverUrl.endsWith('/')
      ? server.serverUrl.slice(0, -1)
      : server.serverUrl;
    return `${baseUrl}/${this.maskSecret(server.deviceKey)}`;
  }

  /**
   * 列表展示用的服务器地址：Webhook 类地址本身就带令牌，需脱敏。
   * 钉钉 https://.../robot/send?access_token=xxx、飞书 .../bot/v2/hook/xxx。
   * 其余类型（ntfy 自建等）地址不含凭据，原样展示。
   */
  private maskedServerUrl(server: PushServer): string {
    const url = server.serverUrl;
    if (server.isDingtalk()) {
      const marker = 'access_token=';
      const idx = url.indexOf(marker);
      if (idx >= 0) {
        const end = idx + marker.length;
        return url.substring(0, end) + this.maskSecret(url.substring(end));
      }
      return url;
    }
    if (server.isFeishu()) {
      const marker = '/hook/';
      const idx = url.indexOf(marker);
      if (idx >= 0) {
        const end = idx + marker.length;
        return url.substring(0, end) + this.maskSecret(url.substring(end));
      }
      return url;
    }
    return url;
  }

  @Builder
  ServerSection(): void {
    Column() {
      this.SectionHeader('推送服务器')
      if (this.servers.length > 0) {
        ForEach(this.servers, (server: PushServer) => {
          Column() {
            Row() {
              Column() {
                Row() {
                  Text(serverTypeDisplayName(server.type))
                    .fontSize(11)
                    .fontColor(Color.White)
                    .fontWeight(FontWeight.Medium)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(4)
                    .backgroundColor(serverTypeBadgeColor(server.type))
                    .margin({ right: 8 })
                  if (server.enabled) {
                    Text('已启用')
                      .fontSize(11)
                      .fontColor(Color.White)
                      .fontWeight(FontWeight.Medium)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(4)
                      .backgroundColor($r('app.color.success'))
                      .margin({ right: 8 })
                  } else {
                    Text('已停用')
                      .fontSize(11)
                      .fontColor($r('app.color.text_tertiary'))
                      .fontWeight(FontWeight.Medium)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(4)
                      .backgroundColor($r('app.color.surface_variant'))
                      .margin({ right: 8 })
                  }
                  Text(server.name ||
                    (server.isGgsuper() ? '全能消息官方服务' : this.maskedServerUrl(server)) ||
                    '未命名服务器')
                    .fontSize(15)
                    .fontColor($r('app.color.text_primary'))
                    .fontWeight(FontWeight.Medium)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                if (server.serverUrl) {
                  Text(server.isBark()
                    ? this.maskedPushUrl(server)
                    : server.isGgsuper() && server.ggsuperToken.length > 0
                      ? '全能消息官方服务 · Token ' + this.maskSecret(server.ggsuperToken)
                      : this.maskedServerUrl(server))
                    .fontSize(12)
                    .fontColor($r('app.color.text_tertiary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 4 })
                    .width('100%')
                } else if (server.isFeishuApp() && server.feishuAppId.length > 0) {
                  Text(server.feishuAppId + ' → ' + server.feishuReceiveId)
                    .fontSize(12)
                    .fontColor($r('app.color.text_tertiary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .margin({ top: 4 })
                    .width('100%')
                }
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Row() {
              Button('编辑', { buttonStyle: ButtonStyleMode.NORMAL, controlSize: ControlSize.SMALL })
                .onClick(() => { this.openEditServer(server); })
                .margin({ right: 8 })
              Button('删除', { buttonStyle: ButtonStyleMode.NORMAL, role: ButtonRole.ERROR, controlSize: ControlSize.SMALL })
                .onClick(() => { this.showDeleteConfirm(server); })
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
            .margin({ top: 8 })
          }
          .width('100%')
          .padding(12)
          .borderRadius(10)
          .backgroundColor($r('app.color.surface_variant'))
          .margin({ bottom: 8 })
          .opacity(server.enabled ? 1 : 0.6)
        }, (server: PushServer) => server.toJson())
      } else {
        Column() {
          Text('暂无推送服务器，点击下方添加')
            .fontSize(14)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding(20)
      }

      Button('+ 添加服务器')
        .type(ButtonType.Capsule).width('100%').height(44).fontSize(15).fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
        .margin({ top: 4 })
        .enabled(!this.locked)
        .onClick(() => { this.openAddServer(); })
      Row({ space: 12 }) {
        Button('导出配置')
          .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
          .backgroundColor($r('app.color.primary_tint')).fontColor($r('app.color.primary'))
          .enabled(!this.locked)
          .onClick(() => { this.exportServersConfig(); })
        Button('导入配置')
          .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
          .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.text_secondary'))
          .enabled(!this.locked)
          .onClick(() => { this.importServersConfig(); })
      }.width('100%').margin({ top: 8 })
    }
    .width('100%')
    .padding(16)
    .margin({ bottom: 12 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  SubscribeSection(): void {
    Column() {
      this.SectionHeader('订阅蓝牙设备（必填）')
      Button('授权访问蓝牙设备用于监听通知')
        .type(ButtonType.Capsule)
        .width('100%')
        .height(44)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary'))
        .fontColor($r('app.color.on_primary'))
        .enabled(!this.locked)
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
    .margin({ bottom: 12 })
    .attributeModifier(this.cardModifier)
  }

  @Builder
  ContentSection(): void {
    Column() {
      this.SectionHeader('通知内容配置')
      Row() {
        Text('在标题中附加来源应用名').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.includeAppName })
          .onChange((isOn: boolean) => { this.appConfig.includeAppName = isOn; this.saveAppConfigOnly(); })
          .enabled(!this.locked)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%')
      Divider().color($r('app.color.divider')).margin({ top: 10, bottom: 10 })
      Row() {
        Text('转发通知标题').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.includeTitle })
          .onChange((isOn: boolean) => { this.appConfig.includeTitle = isOn; this.saveAppConfigOnly(); })
          .enabled(!this.locked)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%')
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  @Builder
  CallForwardSection(): void {
    Column() {
      this.SectionHeader('增强功能')
      Row() {
        Text('启用来电提醒').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.callForwardEnabled })
          .onChange((isOn: boolean) => { this.toggleCallForward(isOn); })
          .enabled(!this.locked)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%')
      Text('仅限手机端支持。应用被划掉后台后来电提醒会暂停，收到新通知或重新打开应用后自动恢复')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
      Row() {
        Text('来电提醒显示号码').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.callNumberEnabled })
          .onChange((isOn: boolean) => { this.toggleCallNumber(isOn); })
          .enabled(!this.locked && this.appConfig.callForwardEnabled)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%').margin({ top: 12 })
      Text('开启后来电提醒将附带来电号码')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
      Row() {
        Text('短信验证码精简转发').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.smsCodeOnlyEnabled })
          .onChange((isOn: boolean) => {
            this.appConfig.smsCodeOnlyEnabled = isOn;
            this.saveAppConfigOnly();
          })
          .enabled(!this.locked)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%').margin({ top: 12 })
      Text('开启后，短信通知识别到验证码时只转发平台名与验证码，识别不到则照常转发整条短信')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  private async toggleCallForward(isOn: boolean): Promise<void> {
    if (isOn) {
      const barkServers = this.serverStore.getEnabledBarkServers();
      if (barkServers.length === 0) {
        UiUtils.showAlert(
          this.getUIContext(),
          '配置不完整',
          '请先添加并启用至少一个 Bark 类型的推送服务器',
          '确定'
        );
        this.appConfig.callForwardEnabled = false;
        this.saveAppConfigOnly();
        return;
      }
    }
    this.appConfig.callForwardEnabled = isOn;
    this.saveAppConfigOnly();
    if (isOn) {
      await CallForwardUtil.startCallForward(this.context!);
    } else {
      CallForwardUtil.stopCallForward();
    }
    Logger.info(`Call forward ${isOn ? 'enabled' : 'disabled'}`);
  }

  private async toggleCallNumber(isOn: boolean): Promise<void> {
    // 防御兜底：UI enabled 已挡，这里再拦一次（来电提醒未开时不允许开）
    if (isOn && !this.appConfig.callForwardEnabled) {
      this.appConfig.callNumberEnabled = false;
      this.saveAppConfigOnly();
      return;
    }
    this.appConfig.callNumberEnabled = isOn;
    this.saveAppConfigOnly();
    // 重新决策订阅模式：startCallForward 幂等（已激活时 no-op），
    // 必须先停后启才能在带号码/基础订阅之间切换
    if (this.appConfig.callForwardEnabled) {
      CallForwardUtil.stopCallForward();
      await CallForwardUtil.startCallForward(this.context!);
    }
    Logger.info(`Call number display ${isOn ? 'enabled' : 'disabled'}`);
  }

  @Builder
  LogSection(): void {
    Column() {
      this.SectionHeader('运行日志')
      Row() {
        Text('记录运行日志').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.logEnabled })
          .onChange((isOn: boolean) => { this.toggleRunLog(isOn); })
          .enabled(!this.locked)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%')
      Text('开启后记录转发运行日志，用于问题排查。日志已自动脱敏（通知内容、密钥等敏感信息打码），可放心导出')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
      // 导出/清空不依赖开关状态：关闭开关后仍可导出此前记录的日志
      Row({ space: 12 }) {
        Button('导出日志')
          .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
          .backgroundColor($r('app.color.primary_tint')).fontColor($r('app.color.primary'))
          .enabled(!this.locked)
          .onClick(() => { this.exportRunLog(); })
        Button('清空日志')
          .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
          .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.text_secondary'))
          .enabled(!this.locked)
          .onClick(() => { this.clearRunLog(); })
      }.width('100%').margin({ top: 12 })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  private toggleRunLog(isOn: boolean): void {
    this.appConfig.logEnabled = isOn;
    // 主进程立即生效；通知/保活扩展进程在下一次处理时读到新开关
    Logger.setFileEnabled(isOn);
    this.saveAppConfigOnly();
    if (isOn) {
      // 落一条开启标记，方便确认文件日志已开始工作
      Logger.info('Runtime file log enabled');
    }
  }

  private async exportRunLog(): Promise<void> {
    const content: string = Logger.readLogFile();
    if (content.length === 0) {
      this.showToast('暂无日志');
      return;
    }
    if (!this.context) {
      return;
    }
    try {
      const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [this.runLogFileName()];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context);
      const uris: string[] = await docPicker.save(saveOptions);
      if (!uris || uris.length === 0) {
        return; // 用户取消保存
      }
      const file: fileIo.File = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE);
      fileIo.writeSync(file.fd, content);
      fileIo.closeSync(file);
      this.showToast('导出成功');
    } catch (e) {
      Logger.error('Export run log failed', e);
      this.showToast('导出失败');
    }
  }

  /** 导出文件名：harmonysend-log-20261030-153000.txt */
  private runLogFileName(): string {
    const d = new Date();
    return `harmonysend-log-${d.getFullYear()}${this.pad2Num(d.getMonth() + 1)}${this.pad2Num(d.getDate())}` +
      `-${this.pad2Num(d.getHours())}${this.pad2Num(d.getMinutes())}${this.pad2Num(d.getSeconds())}.txt`;
  }

  private pad2Num(value: number): string {
    return value < 10 ? '0' + value : value.toString();
  }

  private clearRunLog(): void {
    Logger.clearLogFile();
    this.showToast('已清空');
  }

  @Builder
  FilterSection(): void {
    Column() {
      this.SectionHeader('应用过滤')
      Row() {
        Text('过滤模式').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Select([
          { value: FILTER_MODE_OPTIONS[0] },
          { value: FILTER_MODE_OPTIONS[1] }
        ])
          .selected(this.selectedFilterMode)
          .value(FILTER_MODE_OPTIONS[this.selectedFilterMode])
          .onSelect((index: number) => { this.selectedFilterMode = index; this.appConfig.filterMode = index === 0 ? FilterMode.BLACKLIST : FilterMode.WHITELIST; this.saveAppConfigOnly(); })
          .width(LayoutUtil.controlWidth(200, this.breakpoint)).height(38)
          .enabled(!this.locked)
          .attributeModifier(new MenuMaterialModifier())
      }.width('100%')
      Row() {
        TextInput({ text: this.filterBundleInput, placeholder: '输入应用名称或包名' })
          .layoutWeight(1).height(40).fontSize(14)
          .backgroundColor($r('app.color.surface_variant')).borderRadius(10)
          .enabled(!this.locked)
          .onChange((value: string) => { this.filterBundleInput = value; })
        Button('添加')
          .type(ButtonType.Capsule).width(64).height(40).fontSize(14).fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary')).margin({ left: 8 })
          .enabled(!this.locked)
          .onClick(() => { this.addFilterBundle(); })
      }.width('100%').margin({ top: 12 })
      Text('按应用名称添加后，转发通知命中时将自动学习其包名；包名匹配优先于应用名称')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
      Button(`查看${this.appConfig.filterMode === FilterMode.BLACKLIST ? '黑' : '白'}名单应用 (${this.appConfig.filteredBundles.length + this.appConfig.filteredAppNames.length})`)
        .type(ButtonType.Capsule).height(40).fontSize(14).fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
        .width('100%').margin({ top: 12 })
        .enabled(!this.locked)
        .onClick(() => { this.showFilterList = true; })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  @Builder
  ThemeSection(): void {
    Column() {
      this.SectionHeader('外观模式')
      Row() {
        Text('深色模式').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Select([{ value: THEME_OPTIONS[0] }, { value: THEME_OPTIONS[1] }, { value: THEME_OPTIONS[2] }])
          .selected(this.selectedTheme).value(THEME_OPTIONS[this.selectedTheme])
          .onSelect((index: number) => {
            this.selectedTheme = index;
            this.appConfig.themeMode = this.indexToTheme(index);
            this.applyColorMode(this.appConfig.themeMode);
            this.saveAppConfigOnly();
          })
          .width(LayoutUtil.controlWidth(140, this.breakpoint)).height(38)
          .attributeModifier(new MenuMaterialModifier())
      }.width('100%')
      Text('选择「深色」可手动开启深色外观；「跟随系统」则随系统设置自动切换。')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
      Row() {
        Text('沉浸光感').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Select([{ value: MATERIAL_OPTIONS[0] }, { value: MATERIAL_OPTIONS[1] }])
          .selected(this.selectedMaterial).value(MATERIAL_OPTIONS[this.selectedMaterial])
          .onSelect((index: number) => { this.onMaterialSelect(index); })
          .width(LayoutUtil.controlWidth(140, this.breakpoint)).height(38)
          .enabled(!this.materialUnsupported)
          .attributeModifier(new MenuMaterialModifier())
      }.width('100%').margin({ top: 12 })
      Text('开启「沉浸光感」后，控件与背景融为一体，可读性可能变差；鸿蒙6不支持完整沉浸光感效果。切换后应用将立即关闭，请重新打开。')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6 })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }


  @Builder
  HistorySection(): void {
    Column() {
      this.SectionHeader('历史记录')
      Row() {
        Text('保存转发历史').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.appConfig.saveHistory })
          .onChange((isOn: boolean) => { this.appConfig.saveHistory = isOn; this.saveAppConfigOnly(); })
          .enabled(!this.locked)
          .attributeModifier(new ControlMaterialModifier())
      }.width('100%')
      Divider().color($r('app.color.divider')).margin({ top: 10, bottom: 10 })
      Row() {
        Text('最大历史记录数').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        TextInput({ text: this.maxHistoryInput, placeholder: '500' })
          .width(LayoutUtil.controlWidth(100, this.breakpoint)).height(38).fontSize(14).textAlign(TextAlign.End)
          .backgroundColor($r('app.color.surface_variant')).borderRadius(10).type(InputType.Number)
          .enabled(!this.locked)
          .onChange((value: string) => {
            // 先接管输入内容，再解析落库；值没变就不写盘，避免无谓的并发 flush
            this.maxHistoryInput = value;
            const num = parseInt(value);
            if (isNaN(num) || num <= 0 || num === this.appConfig.maxHistoryCount) {
              return;
            }
            this.appConfig.maxHistoryCount = num;
            Logger.info(`maxHistoryCount -> ${num}`);
            if (this.isLoading) {
              this.pendingSave = true;
              return;
            }
            this.saveAppConfigOnly();
          })
      }.width('100%')
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  @Builder
  ActionSection(): void {
    Column() {
      Button('测试所有服务器')
        .type(ButtonType.Capsule).width('100%').height(44).fontSize(15).fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary_tint')).fontColor($r('app.color.primary'))
        .enabled(!this.locked)
        .onClick(() => { this.testAllServers(); })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  @Builder
  AboutSection(): void {
    Column() {
      this.SectionHeader('关于')
      Row() {
        Text('版本号').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.appVersion).fontSize(14).fontColor($r('app.color.text_tertiary'))
      }.width('100%').height(48)
      Divider().color($r('app.color.divider'))
      Row() {
        Text('使用文档').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.text_tertiary')])
      }.width('100%').height(48).onClick(() => {
        this.openUsageDoc();
      })
      Divider().color($r('app.color.divider'))
      Row() {
        Text('反馈邮箱').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.text_tertiary')])
      }.width('100%').height(48).onClick(() => {
        this.showEmailDialog();
      })
      Divider().color($r('app.color.divider'))
      Row() {
        Text('QQ 反馈群').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.text_tertiary')])
      }.width('100%').height(48).onClick(() => {
        this.openQQGroup();
      })
      Divider().color($r('app.color.divider'))
      Row() {
        Text('喜欢HarkForward吗？').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.text_tertiary')])
      }.width('100%').height(48).onClick(() => {
        this.showRateDialog();
      })
      Divider().color($r('app.color.divider'))
      Row() {
        Text('隐私协议').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.text_tertiary')])
      }.width('100%').height(48).onClick(() => {
        this.openPrivacyAgreement();
      })
      Divider().color($r('app.color.divider'))
      Row() {
        Text('开源说明').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([$r('app.color.text_tertiary')])
      }.width('100%').height(48).onClick(() => {
        this.openOpenSourceDoc();
      })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
  }

  private showEmailDialog(): void {
    UiUtils.showAlert(this.getUIContext(), '反馈邮箱', 'wangjum29@gmail.com', '确定');
  }

  private openQQGroup(): void {
    if (!this.context) return;
    const mqqapiUri: string = 'mqqapi://card/show_pslcard?src_type=app&version=1&uin=1063640471&card_type=group&wSourceSubID=1027&authSig=cF3S72ksSnkMXCpnAddJlAp0jJ71zQTBrzbIwV0pG/6Z8f0/Nzt+PYU+I2Jl0XX0';
    const webLink: string = 'https://qm.qq.com/q/PmnQIxpDaM';
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: mqqapiUri
    };
    this.context.startAbility(want).then(() => {
      Logger.info('QQ group card opened via mqqapi');
    }).catch(() => {
      Logger.error('mqqapi startAbility failed, fallback to web link');
      this.openLinkFallback(webLink);
    });
  }

  private showRateDialog(): void {
    // 非危险操作：主按钮用 primary 色（区别于删除/重置/清除的 danger 色）
    UiUtils.showConfirm(
      this.getUIContext(),
      '喜欢HarkForward吗？',
      '感谢你支持HarkForward，你的好评是我不断更新的动力。\n如有任何问题请先查询使用文档，还有问题请发送邮件或加入反馈群，我会尽快解答疑问！',
      '去评价',
      (): void => {
        this.openCommentDialog();
      },
      false,
      '暂时不要'
    );
  }

  private openCommentDialog(): void {
    if (!this.context) return;
    const want: Want = {
      action: 'ohos.want.action.appdetail',
      uri: 'store://appgallery.huawei.com/app/detail?id=com.harmonysendios.bark&action=write-review'
    };
    this.context.startAbility(want).then(() => {
      Logger.info('AppGallery review page opened');
    }).catch(() => {
      Logger.error('AppGallery review startAbility failed, fallback to showCommentDialog');
      try {
        commentManager.showCommentDialog(this.context!).then(() => {
          Logger.info('showCommentDialog succeeded');
        }).catch(() => {
          Logger.error('showCommentDialog also failed');
          this.showToast('无法打开评价页面');
        });
      } catch (e) {
        Logger.error('showCommentDialog exception', e);
        this.showToast('无法打开评价页面');
      }
    });
  }

  private openLinkFallback(link: string): void {
    UiUtils.openLink(this.context, link, () => {
      this.showToast('无法打开链接');
    });
  }

  private openPrivacyAgreement(): void {
    this.openLinkFallback('https://agreement-drcn.hispace.dbankcloud.cn/index.html?lang=zh&agreementId=2013808344388639040');
  }

  private openUsageDoc(): void {
    this.openLinkFallback('https://www.kdocs.cn/l/cgWjuEKYxnGi');
  }

  /** 开源说明：跳转金山文档 */
  private openOpenSourceDoc(): void {
    this.openLinkFallback(OPEN_SOURCE_URL);
  }
}
