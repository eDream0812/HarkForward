import { common, OpenLinkOptions } from '@kit.AbilityKit';
import { UIContext, uiMaterial } from '@kit.ArkUI';
import { BusinessError, deviceInfo, Available, SuppressWarnings, SuppressWarningsType } from '@kit.BasicServicesKit';
import { hdsMaterial } from '@kit.UIDesignKit';
import { Logger } from './Logger';
import { RecordStatus } from './Constants';

/**
 * 沉浸光感材质配置（API 26+）。
 * 按官方白名单集中管理：Toggle/Select/bindSheet 这些「可全页面生效」的组件/接口。
 * 可由用户在设置页关闭（关闭时取值方法返回 undefined，组件不设置材质），
 * 标志在 EntryAbility 启动时从配置读入，切换设置后应用强制重启生效。
 * 兼容 API 23（鸿蒙6.1）：材质实例懒构造，取值方法内做版本守卫，低版本返回 undefined。
 */
export class MaterialConfig {
  private static enabled: boolean = true;

  static setEnabled(enabled: boolean): void {
    MaterialConfig.enabled = enabled;
  }

  /** 小尺寸控件材质（Toggle 等）—— REGULAR 档，兼顾可见层次（懒构造） */
  private static controlMaterial: uiMaterial.ImmersiveMaterial | undefined = undefined;

  /** Select 下拉菜单材质 —— THIN 档，轻薄不遮挡内容（懒构造） */
  private static menuMaterial: uiMaterial.ImmersiveMaterial | undefined = undefined;

  /** 触碰 API 26+（uiMaterial）的构造函数，由 @Available 声明最低版本，告警在注解处收敛 */
  @Available({minApiVersion: '26.0.0'})
  @SuppressWarnings({ rules: [SuppressWarningsType.COMPATIBILITY] })
  private static createControlMaterial(): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.REGULAR });
  }

  @Available({minApiVersion: '26.0.0'})
  @SuppressWarnings({ rules: [SuppressWarningsType.COMPATIBILITY] })
  private static createMenuMaterial(): uiMaterial.ImmersiveMaterial {
    // @SuppressWarnings compatibility
    return new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.THIN });
  }

  static control(): uiMaterial.ImmersiveMaterial | undefined {
    if (deviceInfo.distributionOSApiVersion >= 260000) {
      if (!MaterialConfig.enabled) {
        return undefined;
      }
      const cached = MaterialConfig.controlMaterial;
      if (cached) {
        return cached;
      }
      const created = MaterialConfig.createControlMaterial();
      MaterialConfig.controlMaterial = created;
      return created;
    }
    return undefined;
  }

  static menu(): uiMaterial.ImmersiveMaterial | undefined {
    if (deviceInfo.distributionOSApiVersion >= 260000) {
      if (!MaterialConfig.enabled) {
        return undefined;
      }
      const cached = MaterialConfig.menuMaterial;
      if (cached) {
        return cached;
      }
      const created = MaterialConfig.createMenuMaterial();
      MaterialConfig.menuMaterial = created;
      return created;
    }
    return undefined;
  }

  /** 底部悬浮 Sheet 材质（bindSheet 半模态）—— 与控件同用 REGULAR 档，直接复用 */
  static sheet(): uiMaterial.ImmersiveMaterial | undefined {
    return MaterialConfig.control();
  }

  /**
   * 历史页分段筛选栏（SegmentButton）材质。
   *
   * 与 Toggle/Select 的区别在于「浮在标题栏上」而不是嵌在内容卡片里：
   * - ULTRA_THIN：最薄一档，避免一块玻璃压住标题栏；
   * - colorInvert：随背景自动反色，深浅色主题下文字都可读；
   * - interactive：按压缩放反馈，贴合分段按钮的点击手感。
   *
   * 例外：分段按钮的背景由组件自身绘制，材质启用时调用方必须把
   * backgroundColor 设为 Color.Transparent，否则材质被实色挡住看不见。
   */
  private static segmentMaterial: uiMaterial.ImmersiveMaterial | undefined = undefined;

  @Available({minApiVersion: '26.0.0'})
  @SuppressWarnings({ rules: [SuppressWarningsType.COMPATIBILITY] })
  private static createSegmentMaterial(): uiMaterial.ImmersiveMaterial {
    // @SuppressWarnings compatibility
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      colorInvert: true,
      interactive: true,
      lightEffect: { color: undefined }
    });
  }

  static segment(): uiMaterial.ImmersiveMaterial | undefined {
    if (!MaterialConfig.enabled) {
      return undefined;
    }
    if (deviceInfo.distributionOSApiVersion < 260000) {
      return undefined;
    }
    if (!MaterialConfig.isImmersiveSupportedSdk26()) {
      return undefined;
    }
    const cached = MaterialConfig.segmentMaterial;
    if (cached) {
      return cached;
    }
    const created = MaterialConfig.createSegmentMaterial();
    MaterialConfig.segmentMaterial = created;
    return created;
  }

  @Available({minApiVersion: '26.0.0'})
  @SuppressWarnings({ rules: [SuppressWarningsType.COMPATIBILITY] })
  private static isImmersiveSupportedSdk26(): boolean {
    // @SuppressWarnings compatibility
    try {
      return uiMaterial.isImmersiveMaterialSupported();
    } catch (e) {
      Logger.debug('Failed to query immersive material support', e);
      return false;
    }
  }

  /**
   * HdsTabs 底栏材质类型——「该不该用材质」的唯一出口。
   *
   * 返回 NONE 表示不用材质，此时调用方**必须**自行提供实色背景：
   * 材质为 NONE 时悬浮胶囊没有任何背景层，内容会直接透出来（表现为透明无背景）。
   */
  static tabsMaterialType(): hdsMaterial.MaterialType {
    if (!MaterialConfig.enabled) {
      return hdsMaterial.MaterialType.NONE;
    }
    // 鸿蒙6.x（< 26）实测部分机型材质不渲染：统一走实色兜底，与设置页文案一致
    if (deviceInfo.distributionOSApiVersion < 260000) {
      return hdsMaterial.MaterialType.NONE;
    }
    return MaterialConfig.isTabsMaterialSupportedSdk26()
      ? hdsMaterial.MaterialType.ADAPTIVE
      : hdsMaterial.MaterialType.NONE;
  }

  /**
   * 标题栏材质类型。
   *
   * 与底栏不同，标题栏需要「沉浸光感 + 滚动渐变模糊」：
   * 优先 IMMERSIVE，设备不支持时退回 ADAPTIVE，仍不支持则 NONE（调用方用实色兜底）。
   */
  static navigationMaterialType(): hdsMaterial.MaterialType {
    if (!MaterialConfig.enabled || deviceInfo.distributionOSApiVersion < 260000) {
      return hdsMaterial.MaterialType.NONE;
    }
    return MaterialConfig.preferredSdk26MaterialType();
  }

  @Available({minApiVersion: '26.0.0'})
  @SuppressWarnings({ rules: [SuppressWarningsType.COMPATIBILITY] })
  private static preferredSdk26MaterialType(): hdsMaterial.MaterialType {
    // @SuppressWarnings compatibility
    try {
      if (!uiMaterial.isImmersiveMaterialSupported()) {
        return hdsMaterial.MaterialType.NONE;
      }
      const materialTypes: Array<hdsMaterial.MaterialType> = hdsMaterial.getSystemMaterialTypes();
      if (materialTypes.indexOf(hdsMaterial.MaterialType.IMMERSIVE) >= 0) {
        return hdsMaterial.MaterialType.IMMERSIVE;
      }
      if (materialTypes.indexOf(hdsMaterial.MaterialType.ADAPTIVE) >= 0) {
        return hdsMaterial.MaterialType.ADAPTIVE;
      }
    } catch (e) {
      Logger.debug('Failed to query title bar material, falling back to solid', e);
    }
    return hdsMaterial.MaterialType.NONE;
  }

  /**
   * 26+ 设备是否支持 HdsTabs 材质。
   *
   * 以 HDS 侧 hdsMaterial.getSystemMaterialTypes() 为准（判断实际会用到的 ADAPTIVE，
   * 不能只认 IMMERSIVE——设备只返回 [ADAPTIVE] 时材质其实可用）。
   * 低算力档（SMOOTH）不再一刀切停用：ADAPTIVE 本身会按算力自动降级，
   * 强行停用只会让底栏变成"没有背景"。
   */
  @Available({minApiVersion: '26.0.0'})
  @SuppressWarnings({ rules: [SuppressWarningsType.COMPATIBILITY] })
  private static isTabsMaterialSupportedSdk26(): boolean {
    // @SuppressWarnings compatibility
    try {
      if (!uiMaterial.isImmersiveMaterialSupported()) {
        return false;
      }
      const materialTypes: Array<hdsMaterial.MaterialType> = hdsMaterial.getSystemMaterialTypes();
      return materialTypes.indexOf(hdsMaterial.MaterialType.ADAPTIVE) >= 0 ||
        materialTypes.indexOf(hdsMaterial.MaterialType.IMMERSIVE) >= 0;
    } catch (e) {
      Logger.debug('Failed to query material capability, falling back to solid bar', e);
      return false;
    }
  }
}

export class UiUtils {
  static openLink(context: common.UIAbilityContext | null, link: string, onFail?: () => void): void {
    if (!context) return;
    const options: OpenLinkOptions = { appLinkingOnly: false };
    try {
      context.openLink(link, options).catch((err: BusinessError) => {
        Logger.error('openLink failed', err);
        if (onFail) {
          onFail();
        }
      });
    } catch (e) {
      Logger.error('openLink exception', e);
      if (onFail) {
        onFail();
      }
    }
  }

  /**
   * 单按钮提示对话框。
   *
   * 三个 Tab 曾各自 `getUIContext().getPromptAction().showDialog({...})` + 手写 try/catch，
   * 共 8 处逐字重复：改按钮配色、改失败日志都要改 8 处，漏一处观感就不一致。
   * 现在样式与错误处理都只此一份。
   */
  static showAlert(
    uiContext: UIContext,
    title: string,
    message: string,
    buttonText: string = '我知道了'
  ): void {
    try {
      uiContext.getPromptAction().showDialog({
        title: title,
        message: message,
        buttons: [{ text: buttonText, color: $r('app.color.primary') }]
      }).catch((e: Error) => {
        Logger.error('showDialog failed', e);
      });
    } catch (e) {
      Logger.error('showDialog failed', e);
    }
  }

  /**
   * 双按钮确认对话框（取消 + 主操作）。
   *
   * 按钮**顺序即契约**：取消在左（index 0）、主操作在右（index 1），
   * 只有 index===1 才触发 onConfirm——与原各处的判定一致，不要调换顺序。
   *
   * @param danger true 时主按钮用 danger 色（删除/重置/清除这类不可逆操作）；
   *               false 时用 primary 色（去评价这类普通引导）
   * @param cancelText 取消按钮文案，默认「取消」。个别场景用了更柔和的措辞（如「暂时不要」），
   *                   通过此参数保留原文案，避免统一模板时把用户可见文案改掉。
   */
  static showConfirm(
    uiContext: UIContext,
    title: string,
    message: string,
    confirmText: string,
    onConfirm: () => void,
    danger: boolean = false,
    cancelText: string = '取消'
  ): void {
    try {
      uiContext.getPromptAction().showDialog({
        title: title,
        message: message,
        buttons: [
          { text: cancelText, color: $r('app.color.text_tertiary') },
          { text: confirmText, color: danger ? $r('app.color.danger') : $r('app.color.primary') }
        ]
      }).then((result) => {
        if (result.index === 1) {
          onConfirm();
        }
      }).catch((e: Error) => {
        Logger.error('showDialog failed', e);
      });
    } catch (e) {
      Logger.error('showDialog failed', e);
    }
  }

  static showToast(uiContext: UIContext, message: string): void {
    try {
      uiContext.getPromptAction().showToast({ message: message });
    } catch (e) {
      Logger.error('showToast failed', e);
    }
  }

  /**
   * 转发状态 → 状态文案。
   *
   * 状态到「文案 + 颜色」的映射属于 UI 层职责，统一收敛在此，
   * 数据模型（NotificationRecord）不再反向持有展示细节。
   */
  static statusText(status: string): string {
    if (status === RecordStatus.SUCCESS) return '已转发';
    if (status === RecordStatus.FAILED) return '转发失败';
    if (status === RecordStatus.FILTERED) return '已过滤';
    if (status === RecordStatus.PENDING) return '等待中';
    // 网络不可用时已持久化等待补发——不是失败，也不是进程被杀
    if (status === RecordStatus.OFFLINE_QUEUED) return '等待补发';
    return '未知';
  }

  /**
   * 转发状态 → 状态颜色
   */
  static statusColor(status: string): string {
    if (status === RecordStatus.SUCCESS) return '#36D399';
    if (status === RecordStatus.FAILED) return '#FF4D4F';
    if (status === RecordStatus.FILTERED) return '#FFA900';
    if (status === RecordStatus.PENDING) return '#999999';
    if (status === RecordStatus.OFFLINE_QUEUED) return '#FFA900';
    return '#999999';
  }
}
