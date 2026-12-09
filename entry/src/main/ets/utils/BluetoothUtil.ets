import { connection } from '@kit.ConnectivityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from './Logger';

/**
 * 蓝牙模块工具
 *
 * 关键说明（来自官方蓝牙 API 文档）：
 * connection.getPairedDevices() 返回的是【虚拟 MAC 地址】。
 * 出于信息安全，HarmonyOS 不会暴露已配对设备的真实 MAC，而是给每个已配对设备
 * 分配一个虚拟 MAC，且只要保持配对，该虚拟 MAC 不会变更。
 *
 * 这与 NotificationSubscriberExtensionAbility 的 subscribe() 强相关：
 * 系统内部使用这个虚拟 MAC 作为通知路由的键。若我们手填蓝牙设置里看到的
 * "真实 MAC" 去 subscribe，subscribe() 仅校验格式会返回成功，但系统的路由
 * 匹配不上 → onReceiveMessage 永远不触发。
 * 因此订阅地址必须来自蓝牙模块 API（getPairedDevices），而非手动输入。
 */
/**
 * 已配对蓝牙设备信息
 * @property address 系统虚拟 MAC 地址（subscribe 订阅时用的键，非蓝牙设置里看到的真实 MAC）
 * @property name    设备显示名称（如 "HUAWEI WATCH GT"），取不到时为空串
 */
export interface PairedDevice {
  address: string;
  name: string;
}

export class BluetoothUtil {
  /**
   * 获取已配对设备信息（含名称 + 系统虚拟 MAC 地址）。
   * 地址列表来自 getPairedDevices()；设备名称通过 getRemoteDeviceName() 逐个补全，
   * 取不到名称的设备保留空名称（选择器里会回退显示地址）。
   * @returns {address, name} 列表；出错或蓝牙关闭时返回空数组。
   */
  static async getPairedDevicesInfo(): Promise<PairedDevice[]> {
    const result: PairedDevice[] = [];
    try {
      const addresses: Array<string> = connection.getPairedDevices();
      Logger.info(`BluetoothUtil: paired devices = ${JSON.stringify(addresses)}`);
      for (const addr of addresses) {
        let name = '';
        try {
          name = await connection.getRemoteDeviceName(addr);
        } catch (e) {
          // 单个设备取不到名称不影响整体，保留空名称
          Logger.error(`BluetoothUtil: getRemoteDeviceName failed for ${addr}`);
        }
        result.push({ address: addr, name: name });
      }
    } catch (e) {
      const err = e as BusinessError;
      Logger.error(`BluetoothUtil: getPairedDevices failed: ${err.code} - ${err.message}`);
    }
    return result;
  }
}
