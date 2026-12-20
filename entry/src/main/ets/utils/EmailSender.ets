import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { PushServer } from '../models/PushServer';
import { BarkSendResult } from './BarkSender';
import { Logger } from './Logger';

/** SMTP 应答：状态码 + 原始应答行 */
interface SmtpReply {
  code: number;
  lines: string[];
}

/**
 * 极简 SMTP 客户端会话（465 隐式 SSL）。
 *
 * 只服务于「单封邮件发送」对话：问候 → EHLO → AUTH LOGIN →
 * MAIL FROM → RCPT TO → DATA → 内容 → QUIT。
 * 应答采用事件驱动读取：on('message') 收到的字节入缓冲区，
 * 按 SMTP 多行应答语法（`250-` 续行 / `250 ` 终行）切成完整应答，
 * expect() 从队列取或挂起等待。
 */
class SmtpClient {
  private readonly tls: socket.TLSSocket = socket.constructTLSSocketInstance();
  private readonly decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  /** 未解析完的接收缓冲 */
  private buffer: string = '';
  /** 已解析但尚未被 expect 取走的应答（FIFO） */
  private readonly replyQueue: SmtpReply[] = [];
  /** 挂起中的 expect 的 resolver */
  private pendingResolve: ((reply: SmtpReply) => void) | null = null;
  /** 挂起中的 expect 的 rejector（传输层中断时立即失败，不干等超时） */
  private pendingFail: ((e: Error) => void) | null = null;
  /** connect 之后发生的传输层中断原因（error/close 事件）；链路健康时为 null */
  private transportError: string | null = null;
  /** 是否由我方主动关闭（此时 close/error 事件不算传输中断） */
  private closeRequested: boolean = false;

  connect(host: string, port: number, timeoutMs: number): Promise<void> {
    return new Promise<void>((resolve: () => void, reject: (e: Error) => void) => {
      let settled = false;
      const timer = setTimeout((): void => {
        if (!settled) {
          settled = true;
          reject(new Error(`连接 SMTP 服务器超时（${timeoutMs}ms）`));
        }
      }, timeoutMs);
      // HarmonyOS 的 TLSSocket 要求 connect 前先 bind 创建底层 socket(fd)，
      // 否则 connect 直接失败并报 "no bind socket"。0.0.0.0:0 = 任意本地地址 + 随机端口。
      // 注意：on('message'/'error'/'close') 必须在 bind 成功之后注册，文档明确要求
      // “bind 方法调用成功后，才可调用此方法”；在 bind 之前注册会挂在尚未创建的
      // 底层 tlsSocket 上（日志表现为 bind 时连续 "tlsSocket is null"），
      // 导致服务器问候等下行数据永远收不到，只能等到 expect 超时。
      this.tls.bind({ address: '0.0.0.0', port: 0, family: 1 })
        .then((): Promise<void> => {
          Logger.info(`SMTP bind ok, connecting to ${host}:${port}`);
          this.tls.on('message', (info: socket.SocketMessageInfo): void => {
            this.handleChunk(info.message);
          });
          this.tls.on('error', (err: Error): void => {
            if (!settled) {
              settled = true;
              clearTimeout(timer);
              reject(new Error(`TLS 连接错误: ${err.message}`));
              return;
            }
            // connect 之后出错：立即中断挂起中的 expect，否则只能干等到超时
            this.failTransport(`TLS 传输错误: ${err.message}`);
          });
          this.tls.on('close', (): void => {
            if (!settled) {
              settled = true;
              clearTimeout(timer);
              reject(new Error('SMTP 连接已关闭（连接阶段被关闭）'));
              return;
            }
            this.failTransport('SMTP 连接被服务器关闭');
          });
          return this.tls.connect({
            address: { address: host, port: port, family: 1 },
            secureOptions: {},
            timeout: timeoutMs
          });
        })
        .then((): void => {
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            Logger.info(`SMTP connect ok (TLS 握手完成): ${host}:${port}`);
            resolve();
          }
        })
        .catch((e: BusinessError): void => {
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            reject(new Error(`连接 SMTP 服务器失败: ${e.message}`));
          }
        });
    });
  }

  /**
   * 传输层中断（connect 后的 error/close 事件）：
   * 记录原因并立即 reject 挂起中的 expect——没有这层传播，
   * 服务器断开只会表现为 10 秒后的「等待应答超时」，真实原因被吞掉。
   */
  private failTransport(reason: string): void {
    if (this.closeRequested) {
      return;
    }
    if (this.transportError === null) {
      this.transportError = reason;
    }
    const fail: ((e: Error) => void) | null = this.pendingFail;
    if (fail !== null) {
      this.pendingFail = null;
      this.pendingResolve = null;
      Logger.error(`SMTP 传输中断: ${reason}`);
      fail(new Error(reason));
    } else {
      // 无挂起中的 expect（如 QUIT 后服务器正常断开）：仅 debug 记录
      Logger.debug(`SMTP 连接中断（无挂起等待）: ${reason}`);
    }
  }

  /** 等待下一条完整应答。超时/传输层异常时 reject。 */
  expect(label: string, timeoutMs: number): Promise<SmtpReply> {
    const queued: SmtpReply | undefined = this.replyQueue.shift();
    if (queued !== undefined) {
      return Promise.resolve(queued);
    }
    if (this.transportError !== null) {
      return Promise.reject(new Error(this.transportError));
    }
    return new Promise<SmtpReply>((resolve: (reply: SmtpReply) => void, reject: (e: Error) => void) => {
      const timer = setTimeout((): void => {
        this.pendingResolve = null;
        this.pendingFail = null;
        Logger.error(`SMTP 等待应答超时: ${label}，接收缓冲 ${this.buffer.length} 字节，未消费应答 ${this.replyQueue.length} 条`);
        reject(new Error(`等待 SMTP 应答超时（${label}，${timeoutMs}ms）`));
      }, timeoutMs);
      this.pendingResolve = (reply: SmtpReply): void => {
        clearTimeout(timer);
        resolve(reply);
      };
      this.pendingFail = (e: Error): void => {
        clearTimeout(timer);
        reject(e);
      };
    });
  }

  /** 发送原始数据（不等待应答）。label 仅用于日志，不记录数据内容本身。 */
  async sendRaw(data: string, label: string): Promise<void> {
    Logger.info(`SMTP -> ${label} (${data.length} 字节)`);
    await this.tls.send(data);
  }

  async close(): Promise<void> {
    this.closeRequested = true;
    try {
      this.tls.off('message');
      this.tls.off('error');
      this.tls.off('close');
      await this.tls.close();
    } catch (e) {
      Logger.debug('SMTP client close failed (may already be closed)', JSON.stringify(e));
    }
  }

  /** 日志预览：换行折叠、截断到 120 字符 */
  private static preview(text: string): string {
    const t = text.replace(/\r\n/g, '\\n').replace(/\n/g, '\\n');
    return t.length > 120 ? t.substring(0, 120) + '...' : t;
  }

  private handleChunk(data: ArrayBuffer): void {
    const text = this.decoder.decodeToString(new Uint8Array(data));
    Logger.info(`SMTP <- 收到 ${data.byteLength} 字节: ${SmtpClient.preview(text)}`);
    this.buffer += text;
    // 循环切出缓冲区里所有完整应答
    while (true) {
      const reply: SmtpReply | null = this.extractReply();
      if (reply === null) {
        return;
      }
      if (this.pendingResolve !== null) {
        const resolve: (reply: SmtpReply) => void = this.pendingResolve;
        this.pendingResolve = null;
        this.pendingFail = null;
        resolve(reply);
      } else {
        this.replyQueue.push(reply);
      }
    }
  }

  /**
   * 从缓冲区头部尝试切出一条完整应答。
   * SMTP 应答行格式：`250-...`（续行）/ `250 ...`（终行）；
   * 遇到终行即整条应答完整。缓冲不足（无终行）返回 null，等下一批数据。
   */
  private extractReply(): SmtpReply | null {
    let searchFrom = 0;
    while (true) {
      const nlIdx = this.buffer.indexOf('\n', searchFrom);
      if (nlIdx < 0) {
        return null;
      }
      let line = this.buffer.substring(searchFrom, nlIdx);
      if (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      searchFrom = nlIdx + 1;
      // 终行：三位数字 + 空格
      if (line.length >= 4 && line.charAt(3) === ' ') {
        const code = parseInt(line.substring(0, 3));
        if (!Number.isNaN(code)) {
          const consumed = this.buffer.substring(0, searchFrom);
          this.buffer = this.buffer.substring(searchFrom);
          const lines: string[] = [];
          const rawLines = consumed.split('\n');
          for (let i = 0; i < rawLines.length; i++) {
            let l = rawLines[i];
            if (l.endsWith('\r')) {
              l = l.substring(0, l.length - 1);
            }
            if (l.length > 0) {
              lines.push(l);
            }
          }
          const reply: SmtpReply = { code: code, lines: lines };
          return reply;
        }
      }
    }
  }
}

/**
 * Email（SMTP）转发发送器——465 隐式 SSL 专用。
 *
 * HarmonyOS 无 Jakarta Mail，用 @ohos.net.socket 的 TLSSocket 手写
 * 极简 SMTP 对话（参照 SmsForwarder 的邮件转发思路做减法）：
 * - AUTH LOGIN 授权码登录
 * - 中文主题/昵称走 MIME encoded-word（base64），正文整体 base64
 *   （76 字符/行折行，天然规避 DATA 阶段的点填充问题）
 * - 不支持 STARTTLS 587 / 附件 / S/MIME 加密
 *
 * 常用邮箱 host 预设见 HOST_PRESETS，由 ServerSheet 在用户填写发件
 * 邮箱时调用 suggestHost 自动回填。
 */
export class EmailSender {
  private static readonly DEFAULT_PORT: number = 465;
  /** 单步应答等待（含连接）超时 */
  private static readonly STEP_TIMEOUT_MS: number = 10000;

  /** 常用邮箱后缀 → SMTP host 预设（端口一律 465 SSL） */
  private static readonly HOST_PRESETS: Record<string, string> = {
    'qq.com': 'smtp.qq.com',
    'foxmail.com': 'smtp.qq.com',
    'exmail.qq.com': 'smtp.exmail.qq.com',
    '163.com': 'smtp.163.com',
    '126.com': 'smtp.126.com',
    'yeah.net': 'smtp.yeah.net',
    'sina.com': 'smtp.sina.com',
    'sina.cn': 'smtp.sina.cn',
    '139.com': 'smtp.139.com',
    '189.cn': 'smtp.189.cn',
    'gmail.com': 'smtp.gmail.com'
  };

  /** 按发件邮箱后缀推荐 SMTP host；未知后缀返回空串 */
  static suggestHost(email: string): string {
    const addr = email.trim().toLowerCase();
    const atIdx = addr.lastIndexOf('@');
    if (atIdx < 0 || atIdx === addr.length - 1) {
      return '';
    }
    const domain = addr.substring(atIdx + 1);
    const host = EmailSender.HOST_PRESETS[domain];
    return host ?? '';
  }

  /** 解析收件人列表：中英文逗号分隔，去空白，忽略空项 */
  static parseRecipients(mailTo: string): string[] {
    const parts = mailTo.split(/[,，]/);
    const out: string[] = [];
    for (let i = 0; i < parts.length; i++) {
      const t = parts[i].trim();
      if (t.length > 0) {
        out.push(t);
      }
    }
    return out;
  }

  static async send(server: PushServer, title: string, body: string): Promise<BarkSendResult> {
    const result: BarkSendResult = {
      success: false,
      message: '',
      responseCode: -1,
      responseBody: '',
      errorCode: -1,
      offlineEligible: false
    };

    const host = server.mailHost.trim();
    const portStr = server.mailPort.trim();
    const portVal = parseInt(portStr);
    const port = Number.isNaN(portVal) || portVal <= 0 ? EmailSender.DEFAULT_PORT : portVal;
    const from = server.mailFrom.trim();
    const recipients = EmailSender.parseRecipients(server.mailTo);

    if (host.length === 0 || from.length === 0 || server.mailAuthCode.length === 0 || recipients.length === 0) {
      result.message = '邮件转发失败：SMTP 配置不完整';
      Logger.error(result.message);
      return result;
    }

    Logger.info(`Sending email via ${host}:${port} to ${recipients.length} recipient(s)`);

    const client = new SmtpClient();
    try {
      await client.connect(host, port, EmailSender.STEP_TIMEOUT_MS);

      let reply = await client.expect('服务器问候', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 220) {
        return EmailSender.failByReply(result, reply, '服务器问候');
      }

      await client.sendRaw('EHLO HarmonyClient\r\n', 'EHLO');
      reply = await client.expect('EHLO', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 250) {
        return EmailSender.failByReply(result, reply, 'EHLO');
      }

      await client.sendRaw('AUTH LOGIN\r\n', 'AUTH LOGIN');
      reply = await client.expect('AUTH LOGIN', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 334) {
        return EmailSender.failByReply(result, reply, 'AUTH LOGIN');
      }

      await client.sendRaw(EmailSender.b64(from) + '\r\n', '发件人(base64)');
      reply = await client.expect('发件人校验', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 334) {
        return EmailSender.failByReply(result, reply, '发件人校验');
      }

      await client.sendRaw(EmailSender.b64(server.mailAuthCode) + '\r\n', '授权码(base64)');
      reply = await client.expect('授权码校验', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 235) {
        if (reply.code === 535) {
          result.message = '邮件转发失败：授权码错误（535），请确认使用邮箱授权码而非登录密码';
          result.responseCode = reply.code;
          Logger.error(result.message);
          return result;
        }
        return EmailSender.failByReply(result, reply, '授权码校验');
      }

      await client.sendRaw(`MAIL FROM:<${from}>\r\n`, 'MAIL FROM');
      reply = await client.expect('MAIL FROM', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 250) {
        return EmailSender.failByReply(result, reply, 'MAIL FROM');
      }

      for (let i = 0; i < recipients.length; i++) {
        await client.sendRaw(`RCPT TO:<${recipients[i]}>\r\n`, `RCPT TO <${recipients[i]}>`);
        reply = await client.expect(`RCPT TO (${recipients[i]})`, EmailSender.STEP_TIMEOUT_MS);
        if (reply.code !== 250) {
          return EmailSender.failByReply(result, reply, `RCPT TO (${recipients[i]})`);
        }
      }

      await client.sendRaw('DATA\r\n', 'DATA');
      reply = await client.expect('DATA', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 354) {
        return EmailSender.failByReply(result, reply, 'DATA');
      }

      const message = EmailSender.buildMessage(server, title, body, recipients);
      await client.sendRaw(message + '\r\n.\r\n', '邮件内容');
      reply = await client.expect('邮件内容提交', EmailSender.STEP_TIMEOUT_MS);
      if (reply.code !== 250) {
        return EmailSender.failByReply(result, reply, '邮件内容提交');
      }

      // QUIT 尽力而为：服务器可能直接回 221 关闭，失败不影响发送结果
      client.sendRaw('QUIT\r\n', 'QUIT').catch((): void => {
      });

      result.success = true;
      result.message = `已发送到 ${recipients.length} 个收件人`;
      Logger.info(`Email sent: ${result.message}`);
      return result;
    } catch (e) {
      const msg = e instanceof Error ? e.message : JSON.stringify(e);
      result.success = false;
      result.message = `邮件转发失败：${msg}`;
      // 传输层错误（连接/超时/TLS）：网络恢复后可重试，允许进离线队列
      result.offlineEligible = true;
      Logger.error(result.message);
      return result;
    } finally {
      await client.close();
    }
  }

  /** SMTP 状态码不符：填失败结果（配置类错误，不进离线队列） */
  private static failByReply(result: BarkSendResult, reply: SmtpReply, label: string): BarkSendResult {
    result.success = false;
    result.responseCode = reply.code;
    const lastLine = reply.lines.length > 0 ? reply.lines[reply.lines.length - 1] : '';
    result.message = `邮件转发失败（${label}）：SMTP ${reply.code} ${lastLine}`;
    Logger.error(result.message);
    return result;
  }

  /** UTF-8 文本 → base64 */
  private static b64(text: string): string {
    const encoder = new util.TextEncoder();
    const bytes = encoder.encodeInto(text);
    return new util.Base64Helper().encodeToStringSync(bytes);
  }

  /** MIME encoded-word：`=?UTF-8?B?...?=`（中文主题/昵称防乱码） */
  private static encodedWord(text: string): string {
    return `=?UTF-8?B?${EmailSender.b64(text)}?=`;
  }

  /** base64 正文按 76 字符/行折行（MIME 规范；base64 字符集不含点号，天然规避点填充） */
  private static wrapBase64(b64Str: string): string {
    const lines: string[] = [];
    for (let i = 0; i < b64Str.length; i += 76) {
      lines.push(b64Str.substring(i, i + 76));
    }
    return lines.length > 0 ? lines.join('\r\n') : '';
  }

  /** RFC 5322 日期头，如 `Tue, 15 Dec 2026 18:30:00 +0800` */
  private static buildDateHeader(d: Date): string {
    const days: string[] = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    const months: string[] = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    const offsetMin = -d.getTimezoneOffset();
    const sign = offsetMin >= 0 ? '+' : '-';
    const absMin = Math.abs(offsetMin);
    return `${days[d.getDay()]}, ${d.getDate()} ${months[d.getMonth()]} ${d.getFullYear()} `
      + `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())} `
      + `${sign}${pad(Math.floor(absMin / 60))}${pad(absMin % 60)}`;
  }

  /** 组装 RFC 5322 邮件（头 + base64 正文，CRLF 行尾） */
  private static buildMessage(server: PushServer, title: string, body: string, recipients: string[]): string {
    const from = server.mailFrom.trim();
    const nickname = server.mailNickname.trim();
    const fromHeader = nickname.length > 0
      ? `${EmailSender.encodedWord(nickname)} <${from}>`
      : `<${from}>`;
    const toList: string[] = [];
    for (let i = 0; i < recipients.length; i++) {
      toList.push(`<${recipients[i]}>`);
    }
    const lines: string[] = [
      `From: ${fromHeader}`,
      `To: ${toList.join(', ')}`,
      `Subject: ${EmailSender.encodedWord(title.length > 0 ? title : '(无标题)')}`,
      `Date: ${EmailSender.buildDateHeader(new Date())}`,
      'MIME-Version: 1.0',
      'Content-Type: text/plain; charset=UTF-8',
      'Content-Transfer-Encoding: base64',
      '',
      EmailSender.wrapBase64(EmailSender.b64(body.length > 0 ? body : '(无内容)'))
    ];
    return lines.join('\r\n');
  }
}
