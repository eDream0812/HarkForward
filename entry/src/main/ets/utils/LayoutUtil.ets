/**
 * 响应式布局辅助工具（断点 → 内容宽度/内边距）
 *
 * 断点取值：sm（默认）/ md / lg / xl，映射表集中在此，
 * 避免「同一映射在多个 if 链里各写一份」。
 */

/** 内容区底部留白：给底部 Tab 栏让位 */
const CONTENT_BOTTOM_PAD: number = 80;

/**
 * 悬浮胶囊底栏的几何三件套。
 *
 * 三者是**相关但不同**的量，不要合并成同一个数：
 * - BAR_MASK_HEIGHT(96)：渐变遮罩高度，只在材质停用时给浮栏垫一层不透明背景，
 *   必须比 CONTENT_BOTTOM_PAD(80) 大一些才能盖住浮栏边缘的渐变过渡。
 * - BAR_BOTTOM_MARGIN(28)：浮栏与屏幕底边的距离。
 */
const BAR_MASK_HEIGHT: number = 96;
const BAR_BOTTOM_MARGIN: number = 28;

/**
 * 标题栏 bottomBuilder（历史页筛选栏槽位）的高度。
 * 抽成常量，供 IndexPage 声明 bottomBuilder 高度使用。
 */
const BOTTOM_BUILDER_HEIGHT: number = 48;

/**
 * MINI 标题栏高度（vp）——标题栏沉浸滚动时内容需要自行让开它。
 * 状态栏高度由 IndexPage 从窗口避让区动态读取，不能写死。
 */
const TITLE_BAR_HEIGHT: number = 56;

/** 状态栏高度兜底值（vp）：窗口避让区尚未测量完成时的首帧使用 */
const STATUS_BAR_FALLBACK_VP: number = 40;

/** 内容与标题栏之间的常规视觉间距（vp） */
const CONTENT_TOP_GAP: number = 16;

/** 非历史 Tab 顶部留白兜底值（实际由 IndexPage 传入动态值） */
const TAB_CONTENT_TOP_PAD: number = STATUS_BAR_FALLBACK_VP + TITLE_BAR_HEIGHT + CONTENT_TOP_GAP;

/** 历史页顶部留白兜底值（实际由 IndexPage 传入动态值） */
const HISTORY_TAB_CONTENT_TOP_PAD: number = TAB_CONTENT_TOP_PAD + BOTTOM_BUILDER_HEIGHT;

/** 无断点命中时的横向内边距 */
const DEFAULT_H_PAD: number = 16;

/** 断点 → 内容区最大宽度 */
const CONTENT_WIDTH: Record<string, Length> = {
  'xl': '80%',
  'lg': '85%',
  'md': '90%'
};

/** 断点 → 内容区横向内边距 */
const CONTENT_H_PAD: Record<string, number> = {
  'xl': 40,
  'lg': 32,
  'md': 24
};

/** 断点 → 控件相对基础宽度的增量 */
const CONTROL_EXTRA_WIDTH: Record<string, number> = {
  'xl': 80,
  'lg': 60,
  'md': 40
};

export class LayoutUtil {
  /** 标题栏 bottomBuilder（历史页筛选栏槽位）高度，供 IndexPage 声明高度使用 */
  static readonly BOTTOM_BUILDER_HEIGHT: number = BOTTOM_BUILDER_HEIGHT;
  /** MINI 标题栏高度，供 IndexPage 计算沉浸滚动的顶部留白 */
  static readonly TITLE_BAR_HEIGHT: number = TITLE_BAR_HEIGHT;
  /** 内容与标题栏之间的常规间距 */
  static readonly CONTENT_TOP_GAP: number = CONTENT_TOP_GAP;
  /** 状态栏高度兜底值（窗口避让区尚未就绪时使用） */
  static readonly STATUS_BAR_FALLBACK_VP: number = STATUS_BAR_FALLBACK_VP;
  /** 非历史 Tab 内容区顶部留白基础值——StatusTab / SettingsTab 引用它，不要再各写数字 */
  static readonly TAB_CONTENT_TOP_PAD: number = TAB_CONTENT_TOP_PAD;
  /** 历史页专用顶部留白：非历史基础留白 + bottomBuilder 槽位 + 分段筛选栏额外留白 */
  static readonly HISTORY_TAB_CONTENT_TOP_PAD: number = HISTORY_TAB_CONTENT_TOP_PAD;
  /** 浮栏渐变遮罩高度（仅材质停用时启用） */
  static readonly BAR_MASK_HEIGHT: number = BAR_MASK_HEIGHT;
  /** 浮栏距屏幕底边的间距 */
  static readonly BAR_BOTTOM_MARGIN: number = BAR_BOTTOM_MARGIN;

  /**
   * 根据断点返回内容区最大宽度
   */
  static contentMaxWidth(breakpoint: string): Length {
    return CONTENT_WIDTH[breakpoint] ?? '100%';
  }

  /**
   * 根据断点返回内容区内边距
   *
   * @param breakpoint 当前断点
   * @param topPad 顶部内边距（各 Tab 因标题栏高度不同而异）
   */
  static contentPadding(breakpoint: string, topPad: number): Padding {
    const hPad: number = CONTENT_H_PAD[breakpoint] ?? DEFAULT_H_PAD;
    const padding: Padding = { left: hPad, right: hPad, top: topPad, bottom: CONTENT_BOTTOM_PAD };
    return padding;
  }

  static controlWidth(base: number, breakpoint: string): number {
    return base + (CONTROL_EXTRA_WIDTH[breakpoint] ?? 0);
  }
}
