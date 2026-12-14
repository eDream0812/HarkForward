import { bundleManager, common } from '@kit.AbilityKit';
import { notificationExtensionSubscription } from '@kit.NotificationKit';
import { NotificationHistoryManager } from './NotificationHistoryManager';
import { AppConstants } from './Constants';
import { Logger } from './Logger';

/** 应用选择器条目：应用名称/包名可分别写入规则，二者均用于展示与搜索。 */
export class AppPickerEntry {
  bundleName: string = '';
  appName: string = '';

  constructor(bundleName: string, appName: string) {
    this.bundleName = bundleName;
    this.appName = appName;
  }
}

export class AppListUtil {
  static async resolveAppName(context: common.UIAbilityContext, bundleName: string): Promise<string> {
    try {
      const bundleFlags = bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION;
      const bundleInfo: bundleManager.BundleInfo = await bundleManager.getBundleInfo(bundleName, bundleFlags);
      let label: string = bundleInfo.appInfo.label;
      if (label.startsWith('$string:') && bundleInfo.appInfo.labelId > 0) {
        try {
          label = context.resourceManager.getStringSync(bundleInfo.appInfo.labelId);
        } catch (e) {
          Logger.debug('Failed to resolve app label resource, using bundleName', e);
          label = bundleName;
        }
      }
      if (label.length === 0 || label.startsWith('$string:')) {
        label = bundleName;
      }
      return label;
    } catch (e) {
      Logger.error('resolveAppName failed for ' + bundleName, e);
      return bundleName;
    }
  }

  /**
   * 读取已授权本应用访问通知的应用。
   *
   * 普通应用无法枚举全部已安装应用（getInstalledBundleList 为企业权限），
   * 这里使用通知订阅的公开授权列表——它正好覆盖能产生转发规则目标的应用。
   */
  static async getNotificationGrantedApps(context: common.UIAbilityContext): Promise<AppPickerEntry[]> {
    const infos: notificationExtensionSubscription.GrantedBundleInfo[] =
      await notificationExtensionSubscription.getUserGrantedEnabledBundles();
    const entries: AppPickerEntry[] = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < infos.length; i++) {
      const bundleName: string = (infos[i].bundleName ?? '').trim();
      if (bundleName.length === 0 || seen.has(bundleName)) {
        continue;
      }
      seen.add(bundleName);
      let appName: string = (infos[i].appName ?? '').trim();
      if (appName.length === 0) {
        appName = await AppListUtil.resolveAppName(context, bundleName);
      }
      entries.push(new AppPickerEntry(bundleName, appName));
    }
    AppListUtil.sortEntries(entries);
    return entries;
  }

  /** 授权列表不可用时的兜底：从通知历史里提取出现过的应用。 */
  static async getHistoryApps(context: common.Context): Promise<AppPickerEntry[]> {
    await NotificationHistoryManager.load(context);
    const records = NotificationHistoryManager.getAll();
    const entries: AppPickerEntry[] = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < records.length; i++) {
      const bundleName: string = records[i].bundleName.trim();
      if (bundleName.length === 0 || bundleName === AppConstants.APP_BUNDLE_NAME || seen.has(bundleName)) {
        continue;
      }
      seen.add(bundleName);
      const appName: string = records[i].appName.trim();
      entries.push(new AppPickerEntry(bundleName, appName.length > 0 ? appName : bundleName));
    }
    AppListUtil.sortEntries(entries);
    return entries;
  }

  private static sortEntries(entries: AppPickerEntry[]): void {
    entries.sort((a: AppPickerEntry, b: AppPickerEntry): number => a.appName.localeCompare(b.appName));
  }
}
