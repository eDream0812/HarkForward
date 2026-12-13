import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { PushServer } from '../models/PushServer';
import { ServerSheet } from './ServerSheet';
import { ServerStore } from '../utils/ServerStore';
import { AssetKeyStore } from '../utils/AssetKeyStore';
import { BarkSender } from '../utils/BarkSender';
import { Logger } from '../utils/Logger';
import { UiUtils } from '../utils/UiUtils';
import { serverTypeDisplayName, serverTypeBadgeColor } from '../utils/ServerTypes';
import { GlassCardModifier } from '../utils/CardStyles';

/**
 * 转发服务器管理。
 *
 * 与「转发规则」同处转发页：先维护推送目的地，再在规则中选择目标。
 */
@ComponentV2
export struct ServerManagerSection {
  @Param locked: boolean = false;
  @Param breakpoint: string = 'sm';
  @Event onChanged: () => void = () => {};
  @Local serverStore: ServerStore = ServerStore.getInstance();
  @Local servers: PushServer[] = [];
  @Local showServerSheet: boolean = false;
  @Local editingServer: PushServer | null = null;
  @Local isTestingServers: boolean = false;

  private context: common.UIAbilityContext | null = null;
  private readonly cardModifier: GlassCardModifier = new GlassCardModifier();

  aboutToAppear(): void {
    this.context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.serverStore.init(this.context).then(() => {
      this.syncServers();
    });
  }

  private syncServers(): void {
    this.servers = [...this.serverStore.servers];
  }

  private showToast(message: string): void {
    UiUtils.showToast(this.getUIContext(), message);
  }

  private openAddServer(): void {
    this.editingServer = null;
    this.showServerSheet = true;
  }

  private openEditServer(server: PushServer): void {
    this.editingServer = server;
    this.showServerSheet = true;
  }

  private async handleServerSaved(server: PushServer): Promise<void> {
    if (this.editingServer) {
      await this.serverStore.updateServer(server);
    } else {
      await this.serverStore.addServer(server);
    }
    this.syncServers();
    this.showServerSheet = false;
    this.showToast(this.editingServer ? '服务器已更新' : '服务器已添加');
    this.editingServer = null;
    this.onChanged();
  }

  private handleServerSheetClose(): void {
    this.showServerSheet = false;
    this.editingServer = null;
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

  private async deleteServer(server: PushServer): Promise<void> {
    await this.serverStore.removeServer(server.id);
    this.syncServers();
    this.showToast('已删除');
    this.onChanged();
  }

  private async testAllServers(): Promise<void> {
    const enabledServers = this.serverStore.getEnabledServers();
    if (enabledServers.length === 0) {
      this.showToast('没有可用的已启用服务器');
      return;
    }
    this.isTestingServers = true;
    try {
      let successCount = 0;
      const failMessages: string[] = [];
      for (let i = 0; i < enabledServers.length; i++) {
        const result = await BarkSender.testConnection(enabledServers[i]);
        if (result.success) {
          successCount++;
        } else {
          failMessages.push(`${enabledServers[i].name || enabledServers[i].serverUrl}: ${result.message}`);
        }
      }
      this.showToast(failMessages.length === 0
        ? `${successCount} 个服务器测试成功！`
        : `${successCount} 成功, ${failMessages.length} 失败: ${failMessages.join('; ')}`);
    } catch (e) {
      Logger.error('Connection test failed', e);
      this.showToast(`测试失败: ${(e as Error).message}`);
    } finally {
      this.isTestingServers = false;
    }
  }

  // ==================== 服务器配置导出/导入（换机备份迁移） ====================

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
        return;
      }
      const file: fileIo.File = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE);
      fileIo.writeSync(file.fd, content);
      fileIo.closeSync(file);
      Logger.info(`Exported ${parts.length} server configs`);
      this.showToast('导出成功');
    } catch (e) {
      Logger.error('Export server configs failed', e);
      this.showToast('导出失败');
    }
  }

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
        return;
      }
      const file: fileIo.File = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY);
      let content: string = '';
      try {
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
      this.onChanged();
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

  private maskSecret(value: string): string {
    if (value.length === 0) {
      return '';
    }
    if (value.length <= 8) {
      return '****';
    }
    return value.substring(0, 4) + '****' + value.substring(value.length - 4);
  }

  private maskedPushUrl(server: PushServer): string {
    const baseUrl = server.serverUrl.endsWith('/')
      ? server.serverUrl.slice(0, -1)
      : server.serverUrl;
    return `${baseUrl}/${this.maskSecret(server.deviceKey)}`;
  }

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

  private pad2Num(value: number): string {
    return value < 10 ? '0' + value.toString() : value.toString();
  }

  build(): void {
    Column() {
      Column() {
        Row() {
          Text('转发服务器')
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text(`${this.servers.length} 个 · 启用 ${this.serverStore.enabledCount} 个`)
            .fontSize(12).fontColor($r('app.color.text_tertiary'))
        }.width('100%')
        Text('先在这里维护推送目的地，再到下方规则中指定每条规则要发往哪些服务器。')
          .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6, bottom: 12 })

        if (this.servers.length > 0) {
          ForEach(this.servers, (server: PushServer) => {
            this.ServerCard(server)
          }, (server: PushServer) => server.toJson())
        } else {
          Column() {
            Text('暂无推送服务器，点击下方添加')
              .fontSize(14).fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding(20)
          .borderRadius(10)
          .backgroundColor($r('app.color.surface_variant'))
          .margin({ bottom: 8 })
        }

        Button('+ 添加服务器')
          .type(ButtonType.Capsule).width('100%').height(44).fontSize(15).fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
          .margin({ top: 4 })
          .enabled(!this.locked)
          .opacity(this.locked ? 0.5 : 1)
          .onClick(() => { this.openAddServer(); })
        Row({ space: 12 }) {
          Button('导出配置')
            .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
            .backgroundColor($r('app.color.primary_tint')).fontColor($r('app.color.primary'))
            .enabled(!this.locked)
            .opacity(this.locked ? 0.5 : 1)
            .onClick(() => { this.exportServersConfig(); })
          Button('导入配置')
            .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
            .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.text_secondary'))
            .enabled(!this.locked)
            .opacity(this.locked ? 0.5 : 1)
            .onClick(() => { this.importServersConfig(); })
        }.width('100%').margin({ top: 8 })
        Button(this.isTestingServers ? '测试中...' : '测试所有已启用服务器')
          .type(ButtonType.Capsule).width('100%').height(38).fontSize(14)
          .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.text_secondary'))
          .margin({ top: 8 })
          .enabled(!this.locked && !this.isTestingServers && this.serverStore.enabledCount > 0)
          .opacity((!this.locked && !this.isTestingServers && this.serverStore.enabledCount > 0) ? 1 : 0.5)
          .onClick(() => { this.testAllServers(); })
      }
      .width('100%')
      .padding(16)
      .margin({ bottom: 12 })
      .attributeModifier(this.cardModifier)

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
  }

  @Builder
  ServerCard(server: PushServer): void {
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
            Text(server.enabled ? '已启用' : '已停用')
              .fontSize(11)
              .fontColor(server.enabled ? Color.White : $r('app.color.text_tertiary'))
              .fontWeight(FontWeight.Medium)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(4)
              .backgroundColor(server.enabled ? $r('app.color.success') : $r('app.color.background'))
              .margin({ right: 8 })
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
          .enabled(!this.locked)
          .opacity(this.locked ? 0.5 : 1)
          .onClick(() => { this.openEditServer(server); })
          .margin({ right: 8 })
        Button('删除', { buttonStyle: ButtonStyleMode.NORMAL, role: ButtonRole.ERROR, controlSize: ControlSize.SMALL })
          .enabled(!this.locked)
          .opacity(this.locked ? 0.5 : 1)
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
  }
}
