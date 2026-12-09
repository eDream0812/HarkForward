import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';
import { Logger } from '../utils/Logger';

/**
 * 备份/恢复扩展能力。
 *
 * 说明：当前为**占位实现（stub）**——仅记录日志，未执行任何实际的数据备份/恢复。
 * 应用数据（推送服务器 / 全局配置 / 转发历史）由 PreferencesUtil 持久化，
 * 如需支持系统备份与跨设备迁移，需在此实现真正的导出与恢复逻辑。
 */
export default class EntryBackupAbility extends BackupExtensionAbility {
  async onBackup() {
    Logger.info('EntryBackupAbility.onBackup (stub: no actual backup performed)');
    await Promise.resolve();
  }

  async onRestore(bundleVersion: BundleVersion) {
    Logger.info('EntryBackupAbility.onRestore (stub: no actual restore performed)', bundleVersion);
    await Promise.resolve();
  }
}
