/**
 * 界面文案与索引契约常量。
 *
 * 集中定义跨文件共用的展示文本与位置契约，避免同一概念在多个文件里
 * 各写一份字面量后静默分叉（历史上过滤选项文案、黑白名单标签均散落多处）。
 */
import { FilterMode } from './Constants';

/**
 * 转发历史过滤选项。
 * **顺序即索引契约**：0=全部 1=已转发 2=转发失败 3=已过滤。
 * IndexPage 的 SegmentFilterBar 按此顺序渲染按钮，HistoryTab 按此索引过滤。
 */
export const FILTER_OPTIONS: string[] = ['全部', '已转发', '转发失败', '已过滤'];

/** 过滤索引：全部 */
export const FILTER_INDEX_ALL: number = 0;
/** 过滤索引：已转发 */
export const FILTER_INDEX_SUCCESS: number = 1;
/** 过滤索引：转发失败 */
export const FILTER_INDEX_FAILED: number = 2;
/** 过滤索引：已过滤 */
export const FILTER_INDEX_FILTERED: number = 3;

/** 过滤模式（黑名单/白名单）的界面显示名 */
export function filterModeLabel(mode: string): string {
  return mode === FilterMode.BLACKLIST ? '黑名单' : '白名单';
}

/** 过滤模式下拉选项（带说明后缀），索引与 SettingsTab.selectedFilterMode 对应 */
export const FILTER_MODE_OPTIONS: string[] = ['黑名单（不转发列表中的应用）', '白名单（只转发列表中的应用）'];

/** 主题模式下拉选项，索引与 SettingsTab.selectedTheme 对应 */
export const THEME_OPTIONS: string[] = ['跟随系统', '浅色', '深色'];

/** 沉浸光感下拉选项，索引与 SettingsTab.selectedMaterial 对应（0=开启 1=关闭） */
export const MATERIAL_OPTIONS: string[] = ['沉浸光感', '关闭'];
