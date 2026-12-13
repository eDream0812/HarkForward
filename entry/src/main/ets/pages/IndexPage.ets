import { HdsNavigation, HdsNavigationTitleMode, HdsTabs, HdsTabsController, hdsMaterial, ScrollEffectType, IconStyleMode, TextStyleMode, BottomBuilderShowType, TitleBarContentOptions, HdsNavigationTitleBarOptions, HdsNavigationMenuContentOptions } from '@kit.UIDesignKit';
import { ItemRestriction, LengthMetrics, SegmentButton, SegmentButtonOptions, SegmentButtonTextItem, display, window, ComponentContent, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { StatusTab } from '../tabs/StatusTab';
import { ForwardTab } from '../tabs/ForwardTab';
import { HistoryTab } from '../tabs/HistoryTab';
import { SettingsTab } from '../tabs/SettingsTab';
import { PreferencesUtil } from '../utils/PreferencesUtil';
import { UiUtils, MaterialConfig } from '../utils/UiUtils';
import { Logger } from '../utils/Logger';
import { FILTER_OPTIONS, FILTER_INDEX_ALL, FILTER_INDEX_SUCCESS, FILTER_INDEX_FAILED, FILTER_INDEX_FILTERED } from '../utils/Labels';
import { LayoutUtil } from '../utils/LayoutUtil';
import { AppUpdateUtil } from '../utils/AppUpdateUtil';

class WelcomeParams {
  countdown: number = 5;
  onOpenDoc: () => void = () => {};
  onDismiss: () => void = () => {};

  constructor(countdown: number, onOpenDoc: () => void, onDismiss: () => void) {
    this.countdown = countdown;
    this.onOpenDoc = onOpenDoc;
    this.onDismiss = onDismiss;
  }
}

@Builder
function welcomeContentBuilder(params: WelcomeParams): void {
  Column() {
    Text('欢迎使用HarkForward')
      .fontSize(20)
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.text_primary'))
      .width('100%')
    Text('欢迎下载使用本app，请一定要阅读使用文档，使用文档可在设置页底部再次查看。')
      .fontSize(14)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
      .lineHeight(22)
      .margin({ top: 12 })
    Button('查看使用文档')
      .type(ButtonType.Capsule)
      .width('100%')
      .height(44)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .backgroundColor($r('app.color.primary'))
      .fontColor($r('app.color.on_primary'))
      .margin({ top: 20 })
      .onClick(() => { params.onOpenDoc(); })
    Button(params.countdown > 0 ? `我已阅读，不再弹出 (${params.countdown}s)` : '我已阅读，不再弹出')
      .type(ButtonType.Capsule)
      .width('100%')
      .height(44)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .backgroundColor($r('app.color.divider'))
      .fontColor(params.countdown > 0 ? $r('app.color.text_disabled') : $r('app.color.danger'))
      .margin({ top: 10 })
      .enabled(params.countdown <= 0)
      .onClick(() => { params.onDismiss(); })
  }
  .width(320)
  .padding(24)
  .borderRadius(24)
  .backgroundColor($r('app.color.sheet_bg'))
  .alignItems(HorizontalAlign.Start)
}

/**
 * 历史页分段筛选栏的配置。
 *
 * 材质可用时（API 26+、设备支持、用户开启沉浸光感）改用系统材质：
 * 背景必须置为透明，材质才不会被组件的实色背景挡住；文字用系统语义色
 * font_primary 配合材质的 colorInvert，实现随背景自动反色。
 * 任一条件不满足则完全保持原来的实色样式（低版本不会出现「没有背景」）。
 */
function buildFilterOptions(): SegmentButtonOptions {
  const buttons: ItemRestriction<SegmentButtonTextItem> = [
    { text: FILTER_OPTIONS[FILTER_INDEX_ALL] },
    { text: FILTER_OPTIONS[FILTER_INDEX_SUCCESS] },
    { text: FILTER_OPTIONS[FILTER_INDEX_FAILED] },
    { text: FILTER_OPTIONS[FILTER_INDEX_FILTERED] }
  ] as ItemRestriction<SegmentButtonTextItem>;
  const material = MaterialConfig.segment();
  if (material) {
    return SegmentButtonOptions.tab({
      buttons: buttons,
      backgroundColor: Color.Transparent,
      fontColor: $r('sys.color.font_primary'),
      selectedBackgroundColor: $r('app.color.primary'),
      selectedFontColor: $r('app.color.on_primary'),
      backgroundSystemMaterial: material
    });
  }
  return SegmentButtonOptions.tab({
    buttons: buttons,
    selectedBackgroundColor: $r('app.color.primary'),
    selectedFontColor: $r('app.color.on_primary'),
  });
}

@Component
struct SegmentFilterBar {
  @Prop filterIndex: number = 0;
  onFilterChange: (index: number) => void = () => {};
  @State filterOptions: SegmentButtonOptions = buildFilterOptions();
  @State @Watch('onSelectedIndexesChanged') localSelectedIndexes: number[] = [0];
  private lastNotifiedIndex: number = -1;

  aboutToAppear(): void {
    this.lastNotifiedIndex = this.filterIndex;
    this.localSelectedIndexes = [this.filterIndex];
  }

  onSelectedIndexesChanged(): void {
    if (this.localSelectedIndexes.length === 0) {
      return;
    }
    const idx: number = this.localSelectedIndexes[0];
    if (idx === this.lastNotifiedIndex) {
      return;
    }
    this.lastNotifiedIndex = idx;
    this.onFilterChange(idx);
  }

  build() {
    Row() {
      SegmentButton({
        options: this.filterOptions,
        selectedIndexes: this.localSelectedIndexes,
        onItemClicked: (index: number) => {
          this.localSelectedIndexes = [index];
        },
        enableStateAnimation: true,
      })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 16, right: 16 })
    .constraintSize({ maxWidth: 500 })
  }
}

@Entry
@ComponentV2
struct IndexPage {
  @Local currentTab: number = 0;
  @Local clearRequested: boolean = false;
  @Local resetRequested: boolean = false;
  @Local refreshTrigger: number = 0;
  @Local isForwarding: boolean = false;
  @Local tabOpacities: number[] = [1, 0, 0, 0];
  @Local tabScales: number[] = [1, 0.96, 0.96, 0.96];
  @Local filterIndex: number = 0;
  @Local historyContentOpacity: number = 1;
  @Local currentBreakpoint: string = 'sm';
  /** 状态栏高度（vp）：标题栏沉浸滚动时，内容需动态让开状态栏 + MINI 标题栏 */
  @Local statusBarHeightVp: number = LayoutUtil.STATUS_BAR_FALLBACK_VP;
  @Local tabMaterialType: hdsMaterial.MaterialType = hdsMaterial.MaterialType.ADAPTIVE;
  @Local barMaskColor: ResourceColor = Color.Transparent.toString();
  @Local barMaskHeight: number = 0;
  /** 底栏背景色：材质生效时透明（由材质提供背景），材质停用时不透明纯色兜底 */
  @Local tabBarBgColor: ResourceColor = Color.Transparent.toString();
  private tabsController: HdsTabsController = new HdsTabsController();
  private scroller0: Scroller = new Scroller();
  private forwardScroller: Scroller = new Scroller();
  private scroller1: Scroller = new Scroller();
  private scroller2: Scroller = new Scroller();
  private screenDensity: number = 1;
  private mainWindow: window.Window | null = null;
  private countdownTimer: number = -1;
  private countdown: number = 5;
  private welcomeContentNode: ComponentContent<WelcomeParams> | null = null;
  private welcomeDialogOptions: promptAction.BaseDialogOptions = {
    alignment: DialogAlignment.Center,
    autoCancel: false,
    isModal: true,
    maskColor: '#66000000'
  };

  private readonly tabTitles: string[] = ['HarkForward', '转发', '转发历史', '设置'];

  aboutToAppear(): void {
    try {
      const disp = display.getDefaultDisplaySync();
      this.screenDensity = disp.densityPixels;
      this.updateBreakpointFromPx(disp.width);
    } catch (e) {
      Logger.debug('Failed to read display metrics, falling back to sm breakpoint', e);
      this.currentBreakpoint = 'sm';
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      window.getLastWindow(ctx).then((win: window.Window) => {
        this.mainWindow = win;
        this.updateStatusBarHeight(win);
        win.on('windowSizeChange', (size: window.Size) => {
          this.updateBreakpointFromPx(size.width);
          this.updateStatusBarHeight(win);
        });
      });
    } catch (e) {
      Logger.debug('Failed to set up window size listener', e);
    }
    this.tabMaterialType = MaterialConfig.tabsMaterialType();
    if (this.tabMaterialType === hdsMaterial.MaterialType.NONE) {
      // 材质停用：必须给悬浮胶囊一个不透明背景，否则底栏会变成"透明无背景"
      this.barMaskColor = $r('app.color.background');
      this.barMaskHeight = LayoutUtil.BAR_MASK_HEIGHT;
      this.tabBarBgColor = $r('app.color.background');
    }
    this.checkWelcome();
  }

  aboutToDisappear(): void {
    if (this.mainWindow) {
      try {
        this.mainWindow.off('windowSizeChange');
      } catch (e) {
        Logger.debug('Failed to unregister window size listener', e);
      }
      this.mainWindow = null;
    }
    if (this.countdownTimer !== -1) {
      clearInterval(this.countdownTimer);
      this.countdownTimer = -1;
    }
    this.closeWelcomeDialog();
  }

  onPageShow(): void {
    this.refreshTrigger++;
    // 页面可见后检查应用市场新版本（须在 onPageShow 触发：
    // aboutToAppear 可能早于 onForeground，不在前台时华为接口会抛 1009400004）。
    // 首启欢迎弹窗还开着时跳过，避免双弹窗叠层；下次启动自然会提示。
    if (!this.welcomeContentNode) {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      AppUpdateUtil.checkAndPrompt(ctx).catch((e: Error) => {
        Logger.error('AppUpdate check failed', e.message);
      });
    }
  }

  private updateStatusBarHeight(win: window.Window): void {
    try {
      const avoidArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const heightVp: number = this.getUIContext().px2vp(avoidArea.topRect.height);
      if (heightVp > 0) {
        this.statusBarHeightVp = heightVp;
      }
    } catch (e) {
      Logger.debug('Failed to read status bar height, using fallback', e);
    }
  }

  private contentTopPadding(): number {
    return this.statusBarHeightVp + LayoutUtil.TITLE_BAR_HEIGHT + LayoutUtil.CONTENT_TOP_GAP;
  }

  private historyContentTopPadding(): number {
    return this.contentTopPadding() + LayoutUtil.BOTTOM_BUILDER_HEIGHT;
  }

  private updateBreakpointFromPx(widthPx: number): void {
    const widthVp: number = widthPx / this.screenDensity;
    if (widthVp >= 1200) this.currentBreakpoint = 'xl';
    else if (widthVp >= 840) this.currentBreakpoint = 'lg';
    else if (widthVp >= 600) this.currentBreakpoint = 'md';
    else this.currentBreakpoint = 'sm';
  }

  private activeScrollers(): Scroller[] {
    if (this.currentTab === 0) return [this.scroller0];
    if (this.currentTab === 1) return [this.forwardScroller];
    if (this.currentTab === 2) return [this.scroller1];
    return [this.scroller2];
  }

  private makeWelcomeParams(): WelcomeParams {
    return new WelcomeParams(
      this.countdown,
      () => { this.openUsageDoc(); },
      () => { this.dismissWelcome(); }
    );
  }

  private async checkWelcome(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const config = await PreferencesUtil.getAppConfig(ctx);
      if (config.welcomeShown) {
        return;
      }
      this.countdown = 5;
      const uiContext = this.getUIContext();
      this.welcomeContentNode = new ComponentContent<WelcomeParams>(
        uiContext, wrapBuilder(welcomeContentBuilder), this.makeWelcomeParams()
      );
      uiContext.getPromptAction().openCustomDialog(this.welcomeContentNode, this.welcomeDialogOptions)
        .then(() => {
          Logger.info('Welcome dialog opened');
        })
        .catch((err: BusinessError) => {
          Logger.error('openCustomDialog failed', err);
        });
      this.countdownTimer = setInterval(() => {
        this.countdown--;
        if (this.welcomeContentNode) {
          this.welcomeContentNode.update(this.makeWelcomeParams());
        }
        if (this.countdown <= 0) {
          clearInterval(this.countdownTimer);
          this.countdownTimer = -1;
        }
      }, 1000);
    } catch (e) {
      Logger.error('checkWelcome failed', e);
    }
  }

  private openUsageDoc(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    UiUtils.openLink(ctx, 'https://www.kdocs.cn/l/cgWjuEKYxnGi');
  }

  private async dismissWelcome(): Promise<void> {
    if (this.countdownTimer !== -1) {
      clearInterval(this.countdownTimer);
      this.countdownTimer = -1;
    }
    this.closeWelcomeDialog();
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const config = await PreferencesUtil.getAppConfig(ctx);
      config.welcomeShown = true;
      await PreferencesUtil.saveAppConfig(config, ctx);
    } catch (e) {
      Logger.error('dismissWelcome failed', e);
    }
  }

  private closeWelcomeDialog(): void {
    if (!this.welcomeContentNode) {
      return;
    }
    const node = this.welcomeContentNode;
    this.welcomeContentNode = null;
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(node)
        .then(() => {
          node.dispose();
          Logger.info('Welcome dialog closed');
        })
        .catch((err: BusinessError) => {
          Logger.error('closeCustomDialog failed', err);
          node.dispose();
        });
    } catch (e) {
      Logger.error('closeWelcomeDialog exception', e);
      node.dispose();
    }
  }

  private switchTab(from: number, to: number): void {
    if (from === to) return;
    this.tabOpacities[to] = 0;
    this.tabScales[to] = 0.96;
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseOut }, () => {
      this.tabOpacities[from] = 0;
      this.tabScales[from] = 0.96;
      this.tabOpacities[to] = 1;
      this.tabScales[to] = 1;
      this.currentTab = to;
    });
  }

  private onFilterClicked(index: number): void {
    if (this.filterIndex !== index) {
      animateToImmediately({ duration: 150 }, () => {
        this.historyContentOpacity = 0;
      });
      setTimeout(() => {
        this.getUIContext().animateTo({ duration: 300 }, () => {
          this.filterIndex = index;
          this.historyContentOpacity = 1;
        });
      }, 150);
    }
  }

  @Builder
  filterBottomBuilder(): void {
    if (this.currentTab === 2) {
      SegmentFilterBar({
        filterIndex: this.filterIndex,
        onFilterChange: (index: number) => {
          this.onFilterClicked(index);
        }
      })
    }
  }

  /**
   * 生成标题栏配置。
   *
   * 只有历史页需要分段筛选栏，因此 bottomBuilder 仅在该 Tab 挂载：
   * 其余 Tab 的标题栏只有 MINI 单行（56vp），滚动渐变模糊的遮罩区也就只有
   * 56 + 32 = 88vp，而不是带筛选栏时的 104 + 32 = 136vp。
   * （HDS 语义：实际遮罩高度 = 标题栏高度 + maskExtraHeight）
   */
  private titleBarOptions(): HdsNavigationTitleBarOptions {
    const menu: HdsNavigationMenuContentOptions = {
      value: this.currentTab === 2 ? [{
        content: {
          icon: $r('sys.symbol.trash'),
          type: IconStyleMode.NORMAL,
          isEnabled: true,
          componentId: 'menu_clear',
          action: () => {
            this.clearRequested = !this.clearRequested;
          }
        }
      }] : this.currentTab === 3 ? [{
        content: {
          icon: $r('sys.symbol.arrow_clockwise'),
          type: IconStyleMode.NORMAL,
          isEnabled: true,
          componentId: 'menu_reset',
          action: () => {
            this.resetRequested = !this.resetRequested;
          }
        }
      }] : [],
      maxCount: 1
    };
    const content: TitleBarContentOptions = {
      title: { mainTitle: this.tabTitles[this.currentTab] },
      menu: menu
    };
    // 历史页才挂筛选栏槽位；其余 Tab 不占这 48vp，标题栏随之变矮
    if (this.currentTab === 2) {
      content.bottomBuilder = {
        builder: (): void => this.filterBottomBuilder(),
        height: LayoutUtil.BOTTOM_BUILDER_HEIGHT,
        showType: BottomBuilderShowType.DIRECTLY_SHOW
      };
    }
    const titleMaterial: hdsMaterial.MaterialType = MaterialConfig.navigationMaterialType();
    const hasMaterial: boolean = titleMaterial !== hdsMaterial.MaterialType.NONE;
    return {
      content: content,
      style: {
        systemMaterialEffect: {
          materialType: titleMaterial,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
        },
        // 内容滚到标题栏下方时启用渐变模糊；材质开启时标题栏保持透明，
        // 由系统材质 + 模糊层叠加出沉浸光感。
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
          blurEffectiveStartOffset: LengthMetrics.vp(0),
          blurEffectiveEndOffset: LengthMetrics.vp(20),
        },
        originalStyle: {
          backgroundStyle: {
            backgroundColor: hasMaterial ? Color.Transparent : $r('app.color.background'),
          },
        },
        scrollEffectStyle: {
          backgroundStyle: {
            backgroundColor: hasMaterial ? Color.Transparent : $r('app.color.background'),
            // 实际遮罩高度 = 标题栏高度 + maskExtraHeight（默认 32）
            maskExtraHeight: 32
          },
        },
      },
      // HdsNavigation 已通过 ignoreLayoutSafeArea 铺满状态栏/手势区：
      // - avoidLayoutSafeArea 必须保持 false，否则标题栏会再叠加一次状态栏高度，整体偏下；
      // - enableComponentSafeArea 必须为 false，内容才能滚到标题栏下方触发渐变模糊；
      //   顶部让位由 IndexPage 根据窗口避让区动态计算后传给各 Tab。
      avoidLayoutSafeArea: false,
      enableComponentSafeArea: false
    };
  }

  build(): void {
    HdsNavigation() {
      HdsTabs({ controller: this.tabsController, index: this.currentTab }) {
        TabContent() {
          StatusTab({ isActive: this.currentTab === 0, scroller: this.scroller0, breakpoint: this.currentBreakpoint, contentTopPad: this.contentTopPadding(), refreshTrigger: this.refreshTrigger, onForwardingChange: (forwarding: boolean) => { this.isForwarding = forwarding; } })
        }
        .tabBar(BottomTabBarStyle.of($r('app.media.ic_status'), '运行')
          .labelStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') })
          .iconStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') }))
        .opacity(this.tabOpacities[0])
        .scale({ x: this.tabScales[0], y: this.tabScales[0] })

        TabContent() {
          ForwardTab({ isActive: this.currentTab === 1, scroller: this.forwardScroller, breakpoint: this.currentBreakpoint, contentTopPad: this.contentTopPadding(), isForwarding: this.isForwarding })
        }
        .tabBar(BottomTabBarStyle.of($r('app.media.ic_forward'), '转发')
          .labelStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') })
          .iconStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') }))
        .opacity(this.tabOpacities[1])
        .scale({ x: this.tabScales[1], y: this.tabScales[1] })

        TabContent() {
          HistoryTab({ isActive: this.currentTab === 2, clearRequested: this.clearRequested, scroller: this.scroller1, filterIndex: this.filterIndex, contentOpacity: this.historyContentOpacity, breakpoint: this.currentBreakpoint, contentTopPad: this.historyContentTopPadding() })
        }
        .tabBar(BottomTabBarStyle.of($r('app.media.ic_history'), '历史')
          .labelStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') })
          .iconStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') }))
        .opacity(this.tabOpacities[2])
        .scale({ x: this.tabScales[2], y: this.tabScales[2] })

        TabContent() {
          SettingsTab({ isActive: this.currentTab === 3, scroller: this.scroller2, breakpoint: this.currentBreakpoint, contentTopPad: this.contentTopPadding(), resetRequested: this.resetRequested, isForwarding: this.isForwarding })
        }
        .tabBar(BottomTabBarStyle.of($r('app.media.ic_settings'), '设置')
          .labelStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') })
          .iconStyle({ selectedColor: $r('app.color.primary'), unselectedColor: $r('app.color.tab_icon_inactive') }))
        .opacity(this.tabOpacities[3])
        .scale({ x: this.tabScales[3], y: this.tabScales[3] })
      }
      .barOverlap(true)
      .scrollable(false)
      .vertical(false)
      .barPosition(BarPosition.End)
      .animationDuration(0)
      .barFloatingStyle({
        barBottomMargin: LayoutUtil.BAR_BOTTOM_MARGIN,
        adaptToHandedness: true,
        gradientMask: {
          maskColor: this.barMaskColor,
          maskHeight: this.barMaskHeight
        },
        systemMaterialEffect: {
          materialType: this.tabMaterialType,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
        }
      })
      .barBackgroundColor(this.tabBarBgColor)
      .onTabBarClick((toIndex: number) => {
        this.switchTab(this.currentTab, toIndex);
      })
    }
    .mode(NavigationMode.Stack)
    .hideBackButton(true)
    .titleMode(HdsNavigationTitleMode.MINI)
    .backgroundColor($r('app.color.background'))
    .bindToScrollable(this.activeScrollers())
    // 让 HdsNavigation 自身铺满状态栏/手势区，标题栏再由 titleBar 安全区选项避让一次；
    // 这样既不会双重让位，也不会让悬浮 Tab 栏悬在安全区上方。
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .titleBar(this.titleBarOptions())
  }
}
