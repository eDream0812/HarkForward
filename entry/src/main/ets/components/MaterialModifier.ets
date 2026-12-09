import { deviceInfo } from '@kit.BasicServicesKit';
import { MaterialConfig } from '../utils/UiUtils';

/**
 * 沉浸光感材质的属性守卫（官方 ArkTS API 兼容性保护·属性模式）。
 * 属性链无法直接包 if 版本判断，统一通过 AttributeModifier 在
 * applyNormalAttribute 内做版本守卫：API 26+ 设置材质，低版本不设置。
 * 修饰器机制 since API 9，鸿蒙6.1 上安全。
 */
export class ControlMaterialModifier implements AttributeModifier<ToggleAttribute> {
  applyNormalAttribute(instance: ToggleAttribute): void {
    if (deviceInfo.distributionOSApiVersion >= 260000) {
      const material = MaterialConfig.control();
      if (material) {
        instance.systemMaterial(material);
      }
    }
  }
}

export class MenuMaterialModifier implements AttributeModifier<SelectAttribute> {
  applyNormalAttribute(instance: SelectAttribute): void {
    if (deviceInfo.distributionOSApiVersion >= 260000) {
      const material = MaterialConfig.menu();
      if (material) {
        instance.menuSystemMaterial(material);
      }
    }
  }
}
