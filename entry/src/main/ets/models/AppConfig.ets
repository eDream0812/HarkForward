import { AppConstants, ThemeMode } from '../utils/Constants';
import { Logger } from '../utils/Logger';

@ObservedV2
export class AppConfig {
  @Trace saveHistory: boolean = true;
  @Trace maxHistoryCount: number = AppConstants.DEFAULT_MAX_HISTORY;
  /** 全局标题模板（空则使用默认标题）；优先级低于服务器/规则模板 */
  @Trace titleTemplate: string = '';
  /** 全局正文模板（空则使用默认正文）；优先级低于服务器/规则模板 */
  @Trace bodyTemplate: string = '';
  @Trace themeMode: string = ThemeMode.SYSTEM;
  @Trace immersiveMaterial: boolean = true;
  @Trace btAddress: string = '';
  /** 转发意图持久化：手动「开始转发」true / 「停止转发」false。
   *  系统订阅会在应用更新后被清除（ACL 授权保留），此标志用于启动时自愈重订阅。 */
  @Trace forwardingEnabled: boolean = false;
  @Trace callForwardEnabled: boolean = false;
  @Trace callNumberEnabled: boolean = false;
  @Trace smsCodeOnlyEnabled: boolean = false;
  /** 运行日志开关：开启后 Logger 把每条日志追加写入 files/logs/run.log（默认关，隐私优先） */
  @Trace logEnabled: boolean = false;
  @Trace welcomeShown: boolean = false;

  toJson(): string {
    return `{"saveHistory":${this.saveHistory},"maxHistoryCount":${this.maxHistoryCount},"titleTemplate":${JSON.stringify(this.titleTemplate)},"bodyTemplate":${JSON.stringify(this.bodyTemplate)},"themeMode":${JSON.stringify(this.themeMode)},"immersiveMaterial":${this.immersiveMaterial},"btAddress":${JSON.stringify(this.btAddress)},"forwardingEnabled":${this.forwardingEnabled},"callForwardEnabled":${this.callForwardEnabled},"callNumberEnabled":${this.callNumberEnabled},"smsCodeOnlyEnabled":${this.smsCodeOnlyEnabled},"logEnabled":${this.logEnabled},"welcomeShown":${this.welcomeShown}}`;
  }

  /**
   * 反序列化。**默认值只写在字段初始化一处**——这里统一 `obj.x ?? config.x`,
   * 拿新建实例的默认值兜底，不再逐字段重抄默认值（历史上抄了两份，改一处漏一处即静默分叉）。
   */
  static fromJson(jsonStr: string): AppConfig {
    try {
      const obj = JSON.parse(jsonStr) as AppConfig;
      const config = new AppConfig();
      config.saveHistory = obj.saveHistory ?? config.saveHistory;
      config.maxHistoryCount = obj.maxHistoryCount ?? config.maxHistoryCount;
      config.titleTemplate = obj.titleTemplate ?? config.titleTemplate;
      config.bodyTemplate = obj.bodyTemplate ?? config.bodyTemplate;
      config.themeMode = obj.themeMode ?? config.themeMode;
      config.immersiveMaterial = obj.immersiveMaterial ?? config.immersiveMaterial;
      config.btAddress = obj.btAddress ?? config.btAddress;
      config.forwardingEnabled = obj.forwardingEnabled ?? config.forwardingEnabled;
      config.callForwardEnabled = obj.callForwardEnabled ?? config.callForwardEnabled;
      config.callNumberEnabled = obj.callNumberEnabled ?? config.callNumberEnabled;
      config.smsCodeOnlyEnabled = obj.smsCodeOnlyEnabled ?? config.smsCodeOnlyEnabled;
      config.logEnabled = obj.logEnabled ?? config.logEnabled;
      config.welcomeShown = obj.welcomeShown ?? config.welcomeShown;
      return config;
    } catch (e) {
      Logger.error('AppConfig.fromJson 解析失败，返回默认配置', e);
      return new AppConfig();
    }
  }
}
