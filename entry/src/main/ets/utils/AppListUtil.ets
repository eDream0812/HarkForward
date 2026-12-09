import { bundleManager, common } from '@kit.AbilityKit';
import { Logger } from './Logger';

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
}
