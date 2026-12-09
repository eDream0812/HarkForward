import { AppConstants, FilterMode, ThemeMode } from '../utils/Constants';
import { Logger } from '../utils/Logger';

@ObservedV2
export class AppConfig {
  @Trace filterMode: string = FilterMode.BLACKLIST;
  @Trace filteredBundles: string[] = [];
  @Trace filteredAppNames: string[] = [];
  @Trace bundleNameMap: Map<string, string> = new Map();
  @Trace includeTitle: boolean = true;
  @Trace includeAppName: boolean = true;
  @Trace saveHistory: boolean = true;
  @Trace maxHistoryCount: number = AppConstants.DEFAULT_MAX_HISTORY;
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
    const mapEntries: string[][] = [];
    this.bundleNameMap.forEach((value: string, key: string) => {
      mapEntries.push([key, value]);
    });
    const bundleNameMapJson = JSON.stringify(mapEntries);
    return `{"filterMode":${JSON.stringify(this.filterMode)},"filteredBundles":${JSON.stringify(this.filteredBundles)},"filteredAppNames":${JSON.stringify(this.filteredAppNames)},"bundleNameMap":${bundleNameMapJson},"includeTitle":${this.includeTitle},"includeAppName":${this.includeAppName},"saveHistory":${this.saveHistory},"maxHistoryCount":${this.maxHistoryCount},"themeMode":${JSON.stringify(this.themeMode)},"immersiveMaterial":${this.immersiveMaterial},"btAddress":${JSON.stringify(this.btAddress)},"forwardingEnabled":${this.forwardingEnabled},"callForwardEnabled":${this.callForwardEnabled},"callNumberEnabled":${this.callNumberEnabled},"smsCodeOnlyEnabled":${this.smsCodeOnlyEnabled},"logEnabled":${this.logEnabled},"welcomeShown":${this.welcomeShown}}`;
  }

  /**
   * 反序列化。**默认值只写在字段初始化一处**——这里统一 `obj.x ?? config.x`,
   * 拿新建实例的默认值兜底，不再逐字段重抄默认值（历史上抄了两份，改一处漏一处即静默分叉）。
   */
  static fromJson(jsonStr: string): AppConfig {
    try {
      const obj = JSON.parse(jsonStr) as AppConfig;
      const config = new AppConfig();
      config.filterMode = obj.filterMode ?? config.filterMode;
      config.filteredBundles = obj.filteredBundles ?? config.filteredBundles;
      config.filteredAppNames = obj.filteredAppNames ?? config.filteredAppNames;
      const rawMap = obj.bundleNameMap;
      if (rawMap) {
        if (Array.isArray(rawMap)) {
          const entries = rawMap as string[][];
          for (const entry of entries) {
            if (entry.length === 2) {
              config.bundleNameMap.set(entry[0], entry[1]);
            }
          }
        }
      }
      config.includeTitle = obj.includeTitle ?? config.includeTitle;
      config.includeAppName = obj.includeAppName ?? config.includeAppName;
      config.saveHistory = obj.saveHistory ?? config.saveHistory;
      config.maxHistoryCount = obj.maxHistoryCount ?? config.maxHistoryCount;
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
