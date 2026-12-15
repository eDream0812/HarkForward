import { common } from '@kit.AbilityKit';
import { PushServer } from '../models/PushServer';
import { ServerSheet } from './ServerSheet';
import { ServerStore } from '../utils/ServerStore';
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
  @Local showServerSheet: boolean = false;
  @Local editingServer: PushServer | null = null;
  @Local isTestingServers: boolean = false;

  private readonly cardModifier: GlassCardModifier = new GlassCardModifier();

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.serverStore.init(context);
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

  build(): void {
    Column() {
      Column() {
        Row() {
          Text('转发服务器')
            .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text(`${this.serverStore.servers.length} 个 · 启用 ${this.serverStore.enabledCount} 个`)
            .fontSize(12).fontColor($r('app.color.text_tertiary'))
        }.width('100%')
        Text('先在这里维护推送目的地，再到下方规则中指定每条规则要发往哪些服务器。')
          .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: 6, bottom: 12 })

        if (this.serverStore.servers.length > 0) {
          ForEach(this.serverStore.servers, (server: PushServer) => {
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
