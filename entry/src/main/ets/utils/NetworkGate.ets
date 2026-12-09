import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from './Logger';

/**
 * 网络就绪判定结果。
 *
 * ok        是否认为可以发车（有默认网络即可放行，见 validated 说明）
 * validated 是否具备 NET_CAPABILITY_VALIDATED——网络管理与华为云地址成功建连，
 *           等价于 DNS/上网能力可用；未就绪时发出的 HTTP 往往会以 2300006 失败
 * bearer    链路类型（wifi/cellular/ethernet/unknown），用于失败诊断
 * elapsedMs 等待耗时
 */
export class NetReadiness {
  ok: boolean = false;
  validated: boolean = false;
  bearer: string = 'unknown';
  elapsedMs: number = 0;

  constructor(ok: boolean, validated: boolean, bearer: string, elapsedMs: number) {
    this.ok = ok;
    this.validated = validated;
    this.bearer = bearer;
    this.elapsedMs = elapsedMs;
  }

  static optimistic(elapsedMs: number): NetReadiness {
    return new NetReadiness(true, false, 'unknown', elapsedMs);
  }
}

/**
 * 网络就绪等待工具
 *
 * 熄屏/休眠唤醒后，WLAN 可能尚未重新关联，此时立即发起 HTTP 请求
 * 会因 DNS 解析失败而报错（2300006）。本工具在发送前通过事件驱动方式
 * 等待网络就绪并检查连通性验证状态（NET_CAPABILITY_VALIDATED）。
 *
 * 重要：VALIDATED 只能作为「优先等待信号」，不能作为发车前提。
 * 官方文档明确指出——网络管理可能与华为云地址建立连接失败导致不具备该标记位，
 * 但这并不完全代表该网络无法访问互联网。若以它为硬性门槛，
 * 在华为云不可达的网络上会导致「永远不发车」，比现在的失败更糟。
 * 因此超时后一律降级放行（ok=true, validated=false），并把状态交给诊断记录。
 */
export class NetworkGate {
  /**
   * 等待网络就绪并检查连通性验证状态。
   *
   * @param timeoutMs 最长等待时间（毫秒）
   * @returns 就绪结果；API 异常时乐观放行（ok=true）
   */
  static async waitUntilAvailable(timeoutMs: number): Promise<NetReadiness> {
    const startedAt: number = Date.now();

    let handle: connection.NetHandle | null = null;
    try {
      if (connection.hasDefaultNetSync()) {
        handle = connection.getDefaultNetSync();
      }
    } catch (e) {
      Logger.warn('hasDefaultNetSync unavailable, proceeding optimistically');
      return NetReadiness.optimistic(Date.now() - startedAt);
    }

    if (handle === null) {
      // 无默认网络：等事件通知，拿到就绪结果后再判能力
      await NetworkGate.waitForDefaultNet(timeoutMs);
      const afterWait: NetReadiness = await NetworkGate.inspectCapabilities(startedAt);
      return NetworkGate.withOkFallback(afterWait, startedAt);
    }

    const readiness: NetReadiness = await NetworkGate.inspectCapabilities(startedAt);
    if (readiness.validated) {
      return readiness;
    }

    // 有默认网络但尚未通过连通性验证：等一会儿再看，超时则降级放行
    await NetworkGate.waitForValidation(timeoutMs);
    const retried: NetReadiness = await NetworkGate.inspectCapabilities(startedAt);
    return NetworkGate.withOkFallback(retried, startedAt);
  }

  /**
   * 降级放行：只要有默认网络就允许发车（避免因 VALIDATED 缺失而永不发送）。
   */
  private static withOkFallback(readiness: NetReadiness, startedAt: number): NetReadiness {
    const hasNet: boolean = NetworkGate.hasDefaultNet();
    return new NetReadiness(hasNet, readiness.validated, readiness.bearer, Date.now() - startedAt);
  }

  private static hasDefaultNet(): boolean {
    try {
      return connection.hasDefaultNetSync();
    } catch (e) {
      return false;
    }
  }

  /**
   * 读取默认网络的链路类型与连通性验证状态。
   */
  private static async inspectCapabilities(startedAt: number): Promise<NetReadiness> {
    try {
      if (!connection.hasDefaultNetSync()) {
        return new NetReadiness(false, false, 'none', Date.now() - startedAt);
      }
      const handle: connection.NetHandle = connection.getDefaultNetSync();
      if (handle.netId === 0) {
        return new NetReadiness(false, false, 'none', Date.now() - startedAt);
      }
      const caps: connection.NetCapabilities = await connection.getNetCapabilities(handle);
      const capsArray: number[] = NetworkGate.toNumberArray(caps.networkCap);
      const validated: boolean = capsArray.indexOf(connection.NetCap.NET_CAPABILITY_VALIDATED) >= 0;
      const bearer: string = NetworkGate.describeBearer(NetworkGate.toNumberArray(caps.bearerTypes));
      return new NetReadiness(true, validated, bearer, Date.now() - startedAt);
    } catch (e) {
      Logger.debug('inspectCapabilities failed, fallback to optimistic result', e);
      return NetReadiness.optimistic(Date.now() - startedAt);
    }
  }

  /**
   * 归一化能力集合：不同 API 版本下可能为 Set 或 Array，统一转成 number[]。
   */
  private static toNumberArray(value: Set<number> | number[] | undefined): number[] {
    if (!value) {
      return [];
    }
    if (Array.isArray(value)) {
      return value as number[];
    }
    return Array.from(value as Set<number>);
  }

  private static describeBearer(bearerTypes: number[]): string {
    if (bearerTypes.length === 0) {
      return 'unknown';
    }
    if (bearerTypes.indexOf(connection.NetBearType.BEARER_WIFI) >= 0) return 'wifi';
    if (bearerTypes.indexOf(connection.NetBearType.BEARER_CELLULAR) >= 0) return 'cellular';
    if (bearerTypes.indexOf(connection.NetBearType.BEARER_ETHERNET) >= 0) return 'ethernet';
    return 'unknown';
  }

  /** 无默认网络时，等待默认网络出现 */
  private static async waitForDefaultNet(timeoutMs: number): Promise<void> {
    const netConn: connection.NetConnection | null = NetworkGate.createConn();
    if (netConn === null) {
      return;
    }
    await NetworkGate.awaitEvent(netConn, timeoutMs, (conn: connection.NetConnection, done: () => void) => {
      conn.on('netAvailable', (): void => {
        done();
      });
    }, 'netAvailable');
  }

  /** 已连网但尚未完成连通性验证时，等待能力变化 */
  private static async waitForValidation(timeoutMs: number): Promise<void> {
    const netConn: connection.NetConnection | null = NetworkGate.createConn();
    if (netConn === null) {
      return;
    }
    await NetworkGate.awaitEvent(netConn, timeoutMs, (conn: connection.NetConnection, done: () => void) => {
      conn.on('netCapabilitiesChange', (data: connection.NetCapabilityInfo): void => {
        Logger.debug('netCapabilitiesChange observed');
        done();
      });
    }, 'netCapabilitiesChange');
  }

  /**
   * 这里刻意不传 NetSpecifier——createNetConnection(specifier) 会触发系统选网，
   * 存在拉起蜂窝网络的风险；本项目只需要被动监听已有网络的状态。
   */
  private static createConn(): connection.NetConnection | null {
    try {
      return connection.createNetConnection();
    } catch (e) {
      Logger.debug('createNetConnection failed, skip event waiting', e);
      return null;
    }
  }

  /**
   * 事件驱动等待：订阅指定事件，事件到达或超时即返回。
   *
   * 事件名以字面量在调用处写死（on() 的重载参数是字面量类型，不能用变量传参）。
   */
  private static async awaitEvent(
    netConn: connection.NetConnection,
    timeoutMs: number,
    subscribe: (conn: connection.NetConnection, done: () => void) => void,
    eventLabel: string
  ): Promise<void> {
    await new Promise<void>((resolve: () => void) => {
      let done: boolean = false;
      let timer: number = -1;

      const finish = (): void => {
        if (done) {
          return;
        }
        done = true;
        if (timer !== -1) {
          clearTimeout(timer);
        }
        try {
          netConn.unregister((): void => {});
        } catch (e) {
          Logger.debug('netConn unregister failed (may already be unregistered)', e);
        }
        resolve();
      };

      try {
        subscribe(netConn, finish);
      } catch (e) {
        Logger.debug(`netConn.on(${eventLabel}) failed`, e);
      }

      timer = setTimeout((): void => {
        Logger.warn(`Network event [${eventLabel}] not observed within ${timeoutMs}ms`);
        finish();
      }, timeoutMs);

      try {
        netConn.register((err: BusinessError): void => {
          if (err) {
            Logger.debug('netConn register failed', err);
            finish();
          }
        });
      } catch (e) {
        finish();
      }
    });
  }

  /**
   * 异步延时
   *
   * @param ms 延时毫秒数
   */
  static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout((): void => {
        resolve();
      }, ms);
    });
  }
}
