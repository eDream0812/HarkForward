import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { AppConfig } from '../models/AppConfig';
import { CallForwardUtil } from '../utils/CallForwardUtil';
import { GlassCardModifier } from '../utils/CardStyles';
import { ConfigBackup, ConfigBackupData } from '../utils/ConfigBackup';
import { ForwardRuleStore } from '../utils/ForwardRuleStore';
import { Logger } from '../utils/Logger';
import { ConfigImportResult, PreferencesUtil } from '../utils/PreferencesUtil';
import { ServerStore } from '../utils/ServerStore';
import { MaterialConfig, UiUtils } from '../utils/UiUtils';

@ComponentV2
export struct ConfigBackupSection {
  @Param locked: boolean = false;
  @Param isActive: boolean = false;
  @Event onSettingsImported: (config: AppConfig) => void = () => {};

  @Local isBusy: boolean = false;
  @Local showImport: boolean = false;
  @Local applySettings: boolean = false;
  @Local pendingImport: ConfigBackupData | null = null;

  private readonly cardModifier: GlassCardModifier = new GlassCardModifier();
  // 容纳服务器、规则和应用设置三个 Preferences 值，以及导出文件的格式开销。
  private readonly maxFileBytes: number = 64 * 1024 * 1024;
  private importResult: ConfigImportResult | null = null;

  @Builder
  ImportConfirmation(): void {
    Column({ space: 14 }) {
      Text(`将合并 ${this.pendingImport?.servers.length ?? 0} 个服务器和 ` +
        `${this.pendingImport?.rules.length ?? 0} 条转发规则。相同条目将跳过，已有条目会保留。`)
        .fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
      Text('发往全部服务器的规则也会使用合并后可用的服务器。')
        .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 8 }) {
        Checkbox({ name: 'applyBackupSettings' })
          .select(this.applySettings)
          .selectedColor($r('app.color.primary'))
          .enabled(!this.isBusy)
          .onChange((checked: boolean) => { this.applySettings = checked; })
        Text('同时应用备份中的应用设置')
          .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          .onClick(() => {
            if (!this.isBusy) {
              this.applySettings = !this.applySettings;
            }
          })
      }.width('100%')
      Text('包括全局模板、外观、历史保存和运行日志偏好。')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%')
      Row({ space: 12 }) {
        Button('取消')
          .type(ButtonType.Capsule).height(40).layoutWeight(1)
          .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.text_secondary'))
          .enabled(!this.isBusy)
          .onClick(() => { this.showImport = false; })
        Button(this.isBusy ? '导入中…' : '确认导入')
          .type(ButtonType.Capsule).height(40).layoutWeight(1)
          .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
          .enabled(!this.isBusy && !this.locked)
          .onClick(() => { this.importBackup(); })
      }.width('100%')
    }.width('100%').padding({ left: 20, right: 20, bottom: 24, top: 6 })
  }

  build(): void {
    Column() {
      Text('配置备份')
        .fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .width('100%').margin({ bottom: 8 })
      Text('备份转发服务器、规则和应用设置，用于换机或恢复配置。')
        .fontSize(12).fontColor($r('app.color.text_tertiary')).width('100%')
      Row({ space: 12 }) {
        Button('导出配置')
          .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
          .backgroundColor($r('app.color.primary_tint')).fontColor($r('app.color.primary'))
          .enabled(!this.locked && !this.isBusy)
          .onClick(() => { this.confirmExport(); })
        Button('导入配置')
          .type(ButtonType.Capsule).height(38).fontSize(14).layoutWeight(1)
          .backgroundColor($r('app.color.surface_variant')).fontColor($r('app.color.text_secondary'))
          .enabled(!this.locked && !this.isBusy)
          .onClick(() => { this.pickBackup(); })
      }.width('100%').margin({ top: 12 })
    }
    .width('100%').padding(16).margin({ bottom: 12 }).attributeModifier(this.cardModifier)
    .bindSheet(this.showImport, this.ImportConfirmation(), {
      height: SheetSize.FIT_CONTENT,
      showClose: false,
      dragBar: false,
      title: { title: '导入配置' },
      systemMaterial: MaterialConfig.sheet(),
      onWillDismiss: (action: DismissSheetAction) => {
        if (!this.isBusy) {
          action.dismiss();
        }
      },
      onDisappear: () => {
        this.showImport = false;
        this.pendingImport = null;
        if (this.importResult) {
          this.showImportResult(this.importResult);
          this.importResult = null;
        }
      }
    })
  }

  private confirmExport(): void {
    UiUtils.showConfirm(this.getUIContext(), '导出配置',
      '备份包含服务器地址、Token、密码和加密密钥等明文信息。请妥善保管文件，避免分享给他人。',
      '导出', () => { this.exportBackup(); });
  }

  private async exportBackup(): Promise<void> {
    if (this.isBusy || this.locked || !this.isActive) {
      return;
    }
    this.isBusy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const data = await PreferencesUtil.readConfigBackup(context);
      const bytes = new util.TextEncoder().encodeInto(ConfigBackup.stringify(data));
      if (bytes.byteLength > this.maxFileBytes) {
        UiUtils.showToast(this.getUIContext(), '配置备份超过 64 MB');
        return;
      }
      const options = new picker.DocumentSaveOptions();
      const timestamp = new Date().toISOString().split('.')[0].replace(/[:T]/g, '-') + 'Z';
      options.newFileNames = [`harmonysend-config-${timestamp}.json`];
      const uris = await new picker.DocumentViewPicker(context).save(options);
      if (!uris || uris.length === 0) {
        return;
      }
      const file = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        if (fileIo.writeSync(file.fd, bytes.buffer) !== bytes.byteLength) {
          throw new Error('Incomplete config file write');
        }
      } finally {
        fileIo.closeSync(file);
      }
      UiUtils.showToast(this.getUIContext(), '配置已导出');
    } catch (e) {
      Logger.error('Export config backup failed');
      UiUtils.showToast(this.getUIContext(), '配置导出失败');
    } finally {
      this.isBusy = false;
    }
  }

  private async pickBackup(): Promise<void> {
    if (this.isBusy || this.locked || !this.isActive) {
      return;
    }
    this.isBusy = true;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.json'];
      const uris = await new picker.DocumentViewPicker(context).select(options);
      if (!uris || uris.length === 0 || this.locked || !this.isActive) {
        return;
      }
      const file = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY);
      let content: string;
      try {
        const size = fileIo.statSync(file.fd).size;
        if (size > this.maxFileBytes) {
          UiUtils.showToast(this.getUIContext(), '配置文件超过 64 MB');
          return;
        }
        const buffer = new ArrayBuffer(size);
        if (size > 0 && fileIo.readSync(file.fd, buffer) !== size) {
          throw new Error('Incomplete config file read');
        }
        content = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer));
      } finally {
        fileIo.closeSync(file);
      }
      try {
        this.pendingImport = ConfigBackup.parse(content);
      } catch (e) {
        UiUtils.showToast(this.getUIContext(), (e as Error).message);
        return;
      }
      this.applySettings = false;
      this.showImport = true;
    } catch (e) {
      Logger.error('Read config backup failed');
      UiUtils.showToast(this.getUIContext(), '无法读取配置文件');
    } finally {
      this.isBusy = false;
    }
  }

  private async importBackup(): Promise<void> {
    const data = this.pendingImport;
    if (!data || this.isBusy || this.locked || !this.isActive) {
      return;
    }
    this.isBusy = true;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let result: ConfigImportResult;
    try {
      result = await PreferencesUtil.importConfigBackup(data, this.applySettings, context);
    } catch (e) {
      this.isBusy = false;
      Logger.error('Import config backup failed');
      UiUtils.showToast(this.getUIContext(), '配置导入失败');
      return;
    }

    try {
      if (result.appConfig) {
        this.onSettingsImported(result.appConfig);
      }
      await Promise.all([ServerStore.getInstance().reload(), ForwardRuleStore.getInstance().reload()]);
      if (result.merge.addedRules.length > 0) {
        await CallForwardUtil.initCallForward(context);
      }
    } catch (e) {
      Logger.error('Failed to refresh configuration after import');
    } finally {
      this.importResult = result;
      this.isBusy = false;
      this.showImport = false;
    }
  }

  private showImportResult(result: ConfigImportResult): void {
    const merge = result.merge;
    let summary = `服务器新增 ${merge.addedServers.length} 个，跳过 ${merge.skippedServers} 个。\n` +
      `规则新增 ${merge.addedRules.length} 条，跳过 ${merge.skippedRules} 条。`;
    if (merge.missingTargets > 0) {
      summary += `\n已跳过 ${merge.missingTargets} 个备份中缺失的服务器引用。`;
    }
    if (result.appConfig) {
      summary += '\n已应用备份中的应用设置。';
    }
    if (result.materialChanged && deviceInfo.distributionOSApiVersion >= 260000) {
      summary += '\n重新打开应用后，沉浸光感设置将生效。';
    }
    UiUtils.showAlert(this.getUIContext(), '配置导入完成', summary);
  }
}
