import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppConfig } from '../models/AppConfig';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { CallForwardUtil } from '../utils/CallForwardUtil';
import { KeepAliveWorkUtil } from '../utils/KeepAliveWorkUtil';
import { NotificationSubscriptionUtil } from '../utils/NotificationSubscriptionUtil';
import { OfflineQueueManager } from '../utils/OfflineQueueManager';
import { MaterialConfig } from '../utils/UiUtils';
import { Logger } from '../utils/Logger';
import { ThemeMode } from '../utils/Constants';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    PreferencesUtil.init(this.context).then(() => {
      Logger.initFile(this.context);
      Logger.info('PreferencesUtil initialized');
      CallForwardUtil.initCallForward(this.context);
      // 通知订阅自愈：应用更新后系统会清订阅（ACL 保留），意图为开时启动即重订阅
      NotificationSubscriptionUtil.ensureSubscribed(this.context).catch((e: Error) => {
        Logger.warn('Subscription self-heal failed on create', e.message);
      });
      // 无条件每小时保活：冷启动兜底注册（isPersisted 持久化，升级/重装后由这里恢复）
      KeepAliveWorkUtil.ensureScheduled().catch((e: Error) => {
        Logger.warn('Keep-alive ensure failed on create', e.message);
      });
    }).catch((e: Error) => {
      Logger.error('PreferencesUtil init failed', e.message);
    });
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      Logger.error('Failed to set colorMode', err);
    }
    Logger.info('Ability onCreate');
  }

  onDestroy(): void {
    Logger.info('Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    Logger.info('Ability onWindowStageCreate');

    PreferencesUtil.getAppConfig(this.context)
      .then(async (config: AppConfig) => {
        // 消费扩展进程学习的“应用名→包名”结果，把名称条目迁移为包名条目
        await PreferencesUtil.consolidateLearnedNames(config, this.context);
        MaterialConfig.setEnabled(config.immersiveMaterial);
        // 运行日志：按用户配置同步文件日志开关（设置页切换时另行实时同步）
        Logger.setFileEnabled(config.logEnabled);
        let mode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
        if (config.themeMode === ThemeMode.LIGHT) {
          mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
        } else if (config.themeMode === ThemeMode.DARK) {
          mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
        }
        try {
          this.context.getApplicationContext().setColorMode(mode);
        } catch (err) {
          Logger.error('Failed to set colorMode', err);
        }
        Logger.info('Applied theme mode on launch', config.themeMode);
        this.loadMainPage(windowStage);
      })
      .catch((e: Error) => {
        Logger.error('Failed to apply config on launch', e.message);
        this.loadMainPage(windowStage);
      });
  }

  private loadMainPage(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/IndexPage', (err) => {
      if (err.code) {
        Logger.error('Failed to load the content', err);
        return;
      }
      Logger.info('Succeeded in loading the content.');
    });
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    Logger.info('Configuration updated');
  }

  onWindowStageDestroy(): void {
    Logger.info('Ability onWindowStageDestroy');
  }

  onForeground(): void {
    Logger.info('Ability onForeground');
    // 进程可能经历过异常路径导致来电监听丢失，幂等补注册（已激活时为空操作）
    CallForwardUtil.initCallForward(this.context).catch((e: Error) => {
      Logger.warn('Call forward re-init on foreground failed', e.message);
    });
    // 通知订阅自愈（幂等）：回前台补一次，覆盖后台期间被系统清订阅的极端情况
    NotificationSubscriptionUtil.ensureSubscribed(this.context).catch((e: Error) => {
      Logger.warn('Subscription self-heal failed on foreground', e.message);
    });
    // 回到前台时网络通常已恢复，这是补发离线积压通知最可靠的时机
    OfflineQueueManager.flush(this.context).catch((e: Error) => {
      Logger.error('Offline flush on foreground failed', e);
    });
  }
}
