/**
 * 全局共享常量。
 *
 * 集中定义跨模块复用的数值常量，避免同一语义在多处各持一份
 * （历史上 RunningLock 超时、历史条数上限、stale pending 阈值等散落各处）。
 */
export class AppConstants {
  /** 应用自身包名——通知自过滤（防循环转发）、延迟任务注册等场景共用 */
  static readonly APP_BUNDLE_NAME: string = 'com.harmonysendios.bark';

  /** 后台持锁最长时长（ms）——通知处理与推送发送流程共用。
   *  需覆盖 5 次重试最坏耗时（HTTP 超时 ×5 + 退避 15s），取 2 分钟。 */
  static readonly LOCK_TIMEOUT_MS: number = 120000;

  /**
   * 熄屏唤醒后首帧等待网络就绪的超时（ms）。
   *
   * 熄屏唤醒时 WLAN 需重新关联并完成连通性验证，此时立即发 HTTP 会因
   * DNS 解析失败报 2300006。3s 实测偏短，取 8s 覆盖大多数重关联场景。
   */
  static readonly NET_WAIT_MS: number = 8000;

  /** 重试间隔内的网络等待（ms）——短于首帧，避免多条重试叠加过久拖垮短命的扩展进程 */
  static readonly RETRY_NET_WAIT_MS: number = 4000;

  // ==================== 离线补发队列 ====================

  /** 离线补发队列单条有效期（ms）——12 小时：熄屏场景补发触发点稀疏
   *  （一次性任务被系统智能调度延迟、回前台才可靠），30 分钟窗口内
   *  夜间积压根本等不到触发，早晨解锁后批量过期。 */
  static readonly OFFLINE_QUEUE_TTL_MS: number = 43200000;

  /** 离线补发队列最大条数——超出后淘汰最早入队的记录（有效期 12h，上限跟涨） */
  static readonly OFFLINE_QUEUE_MAX: number = 100;

  /** 离线补发单次 flush 的总时间预算（ms）——到点即停，剩余条目留待下次。
   *  扩展进程存活窗口有限，flush 必须限时，否则会反过来拖死当前通知的处理。 */
  static readonly FLUSH_BUDGET_MS: number = 20000;

  /**
   * 队列项「发送中」标记的有效期（ms）。
   *
   * 发送前先把队列项标记为 inflight，发送结束后再结算摘除；
   * 若超过该时长仍停在 inflight，说明处理它的进程已被系统回收（真正的中断），
   * 此时 flush 可以安全重发，不会与仍活着的发送流程重复。
   */
  static readonly OFFLINE_INFLIGHT_TIMEOUT_MS: number = 120000;

  /** 补发冷却期（ms）：条目被保留待补后至少间隔该时长才允许 flush 重发——
   *  消除「响应丢失后秒级重发」造成的近乎同时双投递（首个请求可能已到达服务器）。 */
  static readonly OFFLINE_RETRY_COOLDOWN_MS: number = 30000;

  // ==================== 运行日志 ====================

  /** 运行日志单文件大小上限（字节）——超限轮转（run.log → run.log.1），总占用约 2 倍上限 */
  static readonly LOG_FILE_MAX_BYTES: number = 2 * 1024 * 1024;

  /** 运行日志条目保留期（ms）——超过 3 天的条目在清理时删除 */
  static readonly LOG_RETENTION_MS: number = 72 * 3600 * 1000;

  /** 日志清理最小间隔（ms）——标记文件节流，实际清理每 24h 至多一次；
   *  保留期 3 天 + 检查间隔 1 天 = 文件里任何时刻最多约 3~4 天的条目 */
  static readonly LOG_CLEANUP_CHECK_INTERVAL_MS: number = 24 * 3600 * 1000;

  /** 转发历史默认最大条数 */
  static readonly DEFAULT_MAX_HISTORY: number = 500;

  /** 超过该时长仍处于 pending 的记录判为失败（ms）——进程被回收兜底 */
  static readonly STALE_PENDING_MS: number = 60000;
}

/**
 * 过滤模式字面值的唯一真相。
 *
 * 与 RecordStatus 同理：'blacklist' / 'whitelist' 曾在 6 个文件里硬编 11 处，
 * 判定「当前是不是白名单」的规则因此散落各处，改模式语义漏一处就静默走反。
 */
export class FilterMode {
  /** 黑名单：列表内的应用**不**转发 */
  static readonly BLACKLIST: string = 'blacklist';
  /** 白名单：**只**转发列表内的应用 */
  static readonly WHITELIST: string = 'whitelist';
}

/**
 * 主题模式字面值的唯一真相。
 *
 * 取值与 Labels.THEME_OPTIONS 的索引顺序对应（0=跟随系统 1=浅色 2=深色）。
 */
export class ThemeMode {
  static readonly SYSTEM: string = 'system';
  static readonly LIGHT: string = 'light';
  static readonly DARK: string = 'dark';
}

/**
 * 转发状态字面值的唯一真相。
 *
 * 生产侧（ExtAbility）写入、消费侧（历史列表/统计）判定、模型层默认值
 * 全部引用此处，避免同一个字符串在多处各写一份、写错即静默分叉。
 */
export class RecordStatus {
  /** 已接收、尚未出结果 */
  static readonly PENDING: string = 'pending';
  /** 至少一个渠道推送成功 */
  static readonly SUCCESS: string = 'success';
  /** 全部渠道推送失败 */
  static readonly FAILED: string = 'failed';
  /** 被黑白名单规则拦下，未转发 */
  static readonly FILTERED: string = 'filtered';
  /**
   * 网络不可用（DNS 解析失败 2300006 等），已入离线补发队列等待下次有网时重发。
   *
   * 与 PENDING 的区别：PENDING 表示正在发送过程中，超时会被
   * reclassifyStalePending 判为“转发中断（进程被系统回收）”；
   * 而 OFFLINE_QUEUED 是明确知道网络不通、已持久化待发，不应被误标成进程被杀。
   */
  static readonly OFFLINE_QUEUED: string = 'offline_queued';
}
