import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { AppConstants } from './Constants';

/**
 * 全局日志域（hilog domain）。
 *
 * 所有模块统一从此处引用，避免各 Ability 各持一份且取值不一致
 * （历史上 EntryAbility / EntryBackupAbility 用 0x0000，Logger 用 0x0201）。
 */
export const DOMAIN: number = 0x0201;
const TAG = 'HarkForward';

/**
 * 日志工具类
 * 封装 hilog，统一日志格式和域；
 * 「运行日志」开关开启后（setFileEnabled），每条日志同时追加写入应用沙箱
 * files/logs/run.log——主进程与扩展进程共用同一文件（O_APPEND 单次写原子，
 * 行不会交错），跨进程诊断信息汇成一条时间线。
 *
 * 所有日志行（hilog 与文件日志共用）在 format 阶段统一脱敏（sanitize）：
 * 通知内容、密钥、token、用户名、蓝牙地址打码；应用名、包名、流程信息保留。
 */
export class Logger {
  private static logPath: string = '';
  private static oldLogPath: string = '';
  private static cleanupMarkerPath: string = '';
  private static fileEnabled: boolean = false;
  /** 写入计数：每 128 条检查一次轮转（statSync 不便宜，不必每条都查） */
  private static writeCount: number = 0;
  /** 本进程是否正在执行旧日志清理（防重入） */
  private static cleanupInProgress: boolean = false;

  // ==================== 脱敏正则（预编译：每条日志都要跑，不能现编） ====================

  /**
   * JSON 字符串值脱敏：通知内容类 + 凭据类字段。
   * `\\?"` 兼容两种形态：直接内嵌在 msg 里的原始 JSON（"title":"x"）
   * 与经 JSON.stringify(args) 转义后的 JSON（\"title\":\"x\"）。
   */
  private static readonly RE_JSON_SENSITIVE: RegExp =
    /\\?"(title|text|body|longText|briefText|additionalText|subText|message|username|password|ntfyPassword|ntfyToken|dingtalkSecret|feishuAppSecret|wecomSecret|webhookSecret|ggsuperToken|deviceKey|access_token)\\?"\s*:\s*\\?"(?:[^"\\]|\\.)*\\?"/g;
  /** multiline 通知的 lines 数组整体打码 */
  private static readonly RE_LINES_ARRAY: RegExp = /"lines"\s*:\s*\[(?:[^\]\\]|\\.)*\]/g;
  /** Extracted 行（自定义格式）：保留 appName（.+? 非贪婪兼容 appName 含逗号），title/body 打码（[\s\S] 兼容内容含换行） */
  private static readonly RE_EXTRACTED: RegExp = /(Extracted: appName=.+?), title=[\s\S]*, body=[\s\S]*$/;
  /** 「Sending to」行的推送 URL：host 后整体遮蔽（Bark/Hotify deviceKey、ntfy topic、钉钉/飞书/企微 webhook token） */
  private static readonly RE_SENDING_URL: RegExp = /(Sending to \S+: https?:\/\/[^\/\s]+)[^\s]*/g;
  /** 飞书 webhook 的路径 token（/hook/xxx）：错误消息内嵌 URL 时兜底 */
  private static readonly RE_HOOK_PATH: RegExp = /(\/hook\/)[^\s&"']+/gi;
  /** 任意位置的敏感 query 参数值（错误消息内嵌 webhook URL 兜底） */
  private static readonly RE_QUERY_SECRET: RegExp =
    /([?&](?:access_token|token|key|secret|password|sign|signature|credential)=)[^&\s"']*/gi;
  /** ntfy 用户名（明文 kv 格式） */
  private static readonly RE_USERNAME_KV: RegExp = /\busername=[^,\s"']+/g;
  /** 蓝牙 MAC 地址 */
  private static readonly RE_MAC_ADDR: RegExp = /([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/g;

  /**
   * 日志脱敏——hilog 与文件日志共用的唯一收口。
   * 打码：通知内容（JSON 值 / lines 数组 / Extracted 行）、URL 中的 deviceKey/topic/webhook token、
   * 敏感 query 参数、各类密钥字段、ntfy 用户名、蓝牙 MAC。
   * 有意保留（诊断价值所在）：应用名、包名、服务器名、recordId、错误码、流程状态。
   * 多遮无害、少遮有险——宁可把可疑片段一并打码。
   */
  private static sanitize(raw: string): string {
    let line = raw;
    line = line.replace(Logger.RE_JSON_SENSITIVE, '"$1":"***"');
    line = line.replace(Logger.RE_LINES_ARRAY, '"lines":["***"]');
    line = line.replace(Logger.RE_EXTRACTED, '$1, title=***, body=***');
    line = line.replace(Logger.RE_SENDING_URL, '$1/***');
    line = line.replace(Logger.RE_HOOK_PATH, '$1***');
    line = line.replace(Logger.RE_QUERY_SECRET, '$1***');
    line = line.replace(Logger.RE_USERNAME_KV, 'username=***');
    line = line.replace(Logger.RE_MAC_ADDR, '**:**:**:**:**:**');
    return line;
  }

  private static format(msg: string, args: Object[]): string {
    const raw = args.length > 0 ? `${msg} ${JSON.stringify(args)}` : msg;
    return Logger.sanitize(raw);
  }

  /**
   * 初始化日志文件路径（幂等，各进程入口调用）。
   * 失败仅影响文件日志，hilog 输出不受影响。
   */
  static initFile(context: common.Context): void {
    if (Logger.logPath.length > 0) {
      return;
    }
    try {
      const dir: string = context.filesDir + '/logs';
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir);
      }
      Logger.logPath = dir + '/run.log';
      Logger.oldLogPath = dir + '/run.log.1';
      Logger.cleanupMarkerPath = dir + '/.cleanup';
    } catch (e) {
      // 路径初始化失败：文件日志保持静默关闭，不影响业务
    }
    // 旧日志清理与「运行日志」开关无关——开关关闭时旧数据同样要清（隐私）
    Logger.maybeCleanupOldLogs();
  }

  /** 文件日志开关（设置页 / 各扩展进程读取 AppConfig 后同步；关闭时零开销） */
  static setFileEnabled(enabled: boolean): void {
    Logger.fileEnabled = enabled;
  }

  /**
   * 读取全部日志内容（导出用）：轮转旧文件（更早）在前、当前文件在后。
   * @returns 合并后的文本；无日志时返回空字符串。
   */
  static readLogFile(): string {
    let content: string = '';
    if (Logger.oldLogPath.length === 0) {
      return content;
    }
    try {
      if (fileIo.accessSync(Logger.oldLogPath)) {
        content += fileIo.readTextSync(Logger.oldLogPath);
      }
    } catch (e) {
      // 旧文件读取失败不影响当前文件
    }
    try {
      if (fileIo.accessSync(Logger.logPath)) {
        content += fileIo.readTextSync(Logger.logPath);
      }
    } catch (e) {
      // 当前文件读取失败：返回已读到的部分
    }
    return content;
  }

  /** 删除全部日志文件（「清空日志」入口） */
  static clearLogFile(): void {
    if (Logger.logPath.length === 0) {
      return;
    }
    try {
      if (fileIo.accessSync(Logger.logPath)) {
        fileIo.unlinkSync(Logger.logPath);
      }
    } catch (e) {
      // 文件不存在或删除失败均视为已清空
    }
    try {
      if (fileIo.accessSync(Logger.oldLogPath)) {
        fileIo.unlinkSync(Logger.oldLogPath);
      }
    } catch (e) {
      // 同上
    }
  }

  /** 输出 INFO 级别日志 */
  static info(msg: string, ...args: Object[]): void {
    const line = Logger.format(msg, args);
    hilog.info(DOMAIN, TAG, line);
    Logger.appendFile('I', line);
  }

  /** 输出 DEBUG 级别日志 */
  static debug(msg: string, ...args: Object[]): void {
    const line = Logger.format(msg, args);
    hilog.debug(DOMAIN, TAG, line);
    Logger.appendFile('D', line);
  }

  /** 输出 WARN 级别日志 */
  static warn(msg: string, ...args: Object[]): void {
    const line = Logger.format(msg, args);
    hilog.warn(DOMAIN, TAG, line);
    Logger.appendFile('W', line);
  }

  /** 输出 ERROR 级别日志 */
  static error(msg: string, ...args: Object[]): void {
    const line = Logger.format(msg, args);
    hilog.error(DOMAIN, TAG, line);
    Logger.appendFile('E', line);
  }

  /**
   * 追加一行日志到文件。同步写（约 1ms/条）：扩展进程生命周期短，
   * 异步句柄 + 定时 flush 的模式在进程被回收时会丢尾部日志。
   * 任何异常都静默吞掉——日志写盘绝不能反过来影响业务。
   */
  private static appendFile(level: string, line: string): void {
    if (!Logger.fileEnabled || Logger.logPath.length === 0) {
      return;
    }
    try {
      Logger.writeCount++;
      if (Logger.writeCount % 128 === 0) {
        Logger.rotateIfNeeded();
        Logger.maybeCleanupOldLogs();
      }
      // OpenMode 三选一的访问模式必须显式给出：只写 APPEND|CREATE 时
      // 默认按 READ_ONLY 打开（历史 bug：文件能创建但 writeSync 全部失败被吞，
      // run.log 永远 0 字节，导出始终「暂无日志」）
      const file = fileIo.openSync(Logger.logPath,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.APPEND | fileIo.OpenMode.CREATE);
      fileIo.writeSync(file.fd, `${Logger.nowStamp()} ${level} ${line}\n`);
      fileIo.closeSync(file);
    } catch (e) {
      // 静默：写盘失败不影响业务；但同一进程至少用 hilog 报一次，
      // 避免再次出现「文件 0 字节、写失败被吞、排查零线索」
      if (!Logger.writeFailedReported) {
        Logger.writeFailedReported = true;
        hilog.error(DOMAIN, TAG, `File log write failed: ${JSON.stringify(e)}`);
      }
    }
  }

  /** 本进程是否已上报过文件日志写失败（只报一次防刷屏） */
  private static writeFailedReported: boolean = false;

  /** 超过大小上限时轮转：删旧 .1 → run.log 改名 .1，下次写入自动新建 run.log */
  private static rotateIfNeeded(): void {
    try {
      if (!fileIo.accessSync(Logger.logPath)) {
        return;
      }
      const stat = fileIo.statSync(Logger.logPath);
      if (stat.size < AppConstants.LOG_FILE_MAX_BYTES) {
        return;
      }
      if (fileIo.accessSync(Logger.oldLogPath)) {
        fileIo.unlinkSync(Logger.oldLogPath);
      }
      fileIo.renameSync(Logger.logPath, Logger.oldLogPath);
    } catch (e) {
      // 轮转失败：继续写原文件，宁可超限不丢日志
    }
  }

  /**
   * 旧日志清理（惰性触发，标记文件节流）。
   * 实际清理每 LOG_CLEANUP_CHECK_INTERVAL_MS 至多一次；
   * 删除超过 LOG_RETENTION_MS 的条目，文件里任何时刻最多约 3~4 天的记录。
   * 与「运行日志」开关无关——开关关闭时旧数据同样要清（隐私）。
   */
  private static maybeCleanupOldLogs(): void {
    if (Logger.cleanupMarkerPath.length === 0 || Logger.cleanupInProgress) {
      return;
    }
    let lastCleanup: number = 0;
    try {
      if (fileIo.accessSync(Logger.cleanupMarkerPath)) {
        lastCleanup = Number(fileIo.readTextSync(Logger.cleanupMarkerPath));
      }
    } catch (e) {
      // 标记读取失败按从未清理处理
    }
    const now = Date.now();
    if (lastCleanup > 0 && now - lastCleanup < AppConstants.LOG_CLEANUP_CHECK_INTERVAL_MS) {
      return;
    }
    Logger.cleanupInProgress = true;
    try {
      let removed: number = Logger.cleanupExpiredEntries(Logger.oldLogPath, true);
      removed += Logger.cleanupExpiredEntries(Logger.logPath, false);
      // 标记先写：清理报告日志再触发检查时已被节流拦下
      const marker = fileIo.openSync(Logger.cleanupMarkerPath,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC | fileIo.OpenMode.CREATE);
      fileIo.writeSync(marker.fd, now.toString());
      fileIo.closeSync(marker);
      if (removed !== 0) {
        Logger.info('Old log entries cleaned', removed);
      }
    } catch (e) {
      // 清理失败不影响业务；下次触发会重试
    } finally {
      Logger.cleanupInProgress = false;
    }
  }

  /**
   * 删除单个日志文件中超过保留期的条目。
   * @returns 删除的行数；-1 表示整个文件已删除；0 表示无改动
   */
  private static cleanupExpiredEntries(path: string, isRotated: boolean): number {
    if (path.length === 0) {
      return 0;
    }
    try {
      if (!fileIo.accessSync(path)) {
        return 0;
      }
      // 快速路径（仅轮转备份）：最后写入时间已超保留期 → 内容必然全部过期，
      // 整文件删除，免读 2MB。注意 Stat.mtime 单位是秒。
      if (isRotated) {
        const stat = fileIo.statSync(path);
        if (Date.now() - stat.mtime * 1000 >= AppConstants.LOG_RETENTION_MS) {
          fileIo.unlinkSync(path);
          return -1;
        }
      }
      const content: string = fileIo.readTextSync(path);
      const lines: string[] = content.split('\n');
      const keptLines: string[] = [];
      const cutoff: number = Date.now() - AppConstants.LOG_RETENTION_MS;
      let removedCount: number = 0;
      let lastKept: boolean = true;
      for (let i = 0; i < lines.length; i++) {
        const line: string = lines[i];
        // split 结尾产物空串：重写时统一补 \n，跳过避免重复
        if (line.length === 0 && i === lines.length - 1) {
          continue;
        }
        const time: number = Logger.parseLineTimeMs(line);
        if (time >= 0) {
          if (time < cutoff) {
            removedCount++;
            lastKept = false;
            continue;
          }
          lastKept = true;
        } else if (!lastKept) {
          // 续行（多行消息）跟随所属条目一并丢弃
          removedCount++;
          continue;
        }
        keptLines.push(line);
      }
      if (removedCount === 0) {
        return 0;
      }
      if (keptLines.length === 0 && isRotated) {
        // 保留内容为空的轮转备份直接删除；当前文件重写为空（文件本身保留）
        fileIo.unlinkSync(path);
        return -1;
      }
      // 临时文件 + 同目录 rename：原子替换，与并发追加的竞态窗口最小
      const tmpPath: string = path + '.tmp';
      const tmp = fileIo.openSync(tmpPath,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC | fileIo.OpenMode.CREATE);
      fileIo.writeSync(tmp.fd, keptLines.length > 0 ? keptLines.join('\n') + '\n' : '');
      fileIo.closeSync(tmp);
      fileIo.renameSync(tmpPath, path);
      return removedCount;
    } catch (e) {
      // 清理失败：保留原文件，宁可多留不丢日志
      return 0;
    }
  }

  /**
   * 解析行首时间戳 MM-dd HH:mm:ss.SSS（我们自己写的定宽格式，定长下标解析，
   * 无正则捕获组的类型负担）。行首无年份：跨年（12 月看到来年 1 月的行）按去年推断。
   * @returns 毫秒时间戳；非日志行（续行/空行/畸形行）返回 -1
   */
  private static parseLineTimeMs(line: string): number {
    if (line.length < 19 || line.charAt(2) !== '-' || line.charAt(5) !== ' ' ||
      line.charAt(8) !== ':' || line.charAt(11) !== ':' || line.charAt(14) !== '.' ||
      line.charAt(18) !== ' ') {
      return -1;
    }
    const month: number = Logger.digitsAt(line, 0, 2);
    const day: number = Logger.digitsAt(line, 3, 2);
    const hour: number = Logger.digitsAt(line, 6, 2);
    const minute: number = Logger.digitsAt(line, 9, 2);
    const second: number = Logger.digitsAt(line, 12, 2);
    const millis: number = Logger.digitsAt(line, 15, 3);
    if (month < 1 || month > 12 || day < 1 || day > 31 || hour < 0 || hour > 23 ||
      minute < 0 || minute > 59 || second < 0 || second > 59 || millis < 0) {
      return -1;
    }
    const now = new Date();
    const entryMD: number = month * 100 + day;
    const nowMD: number = (now.getMonth() + 1) * 100 + now.getDate();
    const year: number = entryMD > nowMD ? now.getFullYear() - 1 : now.getFullYear();
    return new Date(year, month - 1, day, hour, minute, second, millis).getTime();
  }

  /** 取 line 中 start 起连续 len 个数字字符的数值；任一字符非数字返回 -1 */
  private static digitsAt(line: string, start: number, len: number): number {
    for (let i = start; i < start + len; i++) {
      const c: number = line.charCodeAt(i);
      if (c < 48 || c > 57) {
        return -1;
      }
    }
    return Number(line.substring(start, start + len));
  }

  /** MM-dd HH:mm:ss.SSS（文件日志行首时间戳） */
  private static nowStamp(): string {
    const d = new Date();
    return Logger.pad2(d.getMonth() + 1) + '-' + Logger.pad2(d.getDate()) + ' ' +
      Logger.pad2(d.getHours()) + ':' + Logger.pad2(d.getMinutes()) + ':' +
      Logger.pad2(d.getSeconds()) + '.' + Logger.pad3(d.getMilliseconds());
  }

  private static pad2(value: number): string {
    return value < 10 ? '0' + value : value.toString();
  }

  private static pad3(value: number): string {
    if (value < 10) {
      return '00' + value;
    }
    if (value < 100) {
      return '0' + value;
    }
    return value.toString();
  }
}
