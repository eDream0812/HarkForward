/**
 * 自定义消息模板。
 *
 * 优先级（字段级）：规则模板 > 服务器模板 > 全局模板 > 默认内容。
 * 模板为空表示该层不接管；标题与正文分别回退。
 */
export class TemplateContext {
  appName: string = '';
  bundleName: string = '';
  title: string = '';
  body: string = '';
  additionalText: string = '';
  sender: string = '';
  caller: string = '';
  callType: string = '';
  ruleName: string = '';
  /** 从通知内容中提取到的验证码；未提取到为空串 */
  verificationCode: string = '';
  /** 接收时间戳（ms），0 表示使用当前时间 */
  receiveTime: number = 0;
}

export class RenderedMessage {
  title: string = '';
  body: string = '';
  /** 标题是否来自自定义模板（来自模板时不再由 BarkSender 自动加 [应用名] 前缀） */
  titleCustom: boolean = false;
  /** 正文是否来自自定义模板 */
  bodyCustom: boolean = false;
}

export class MessageTemplate {
  /** 支持 [msg]、[org_content] 等 Webhook 兼容别名 */
  static render(template: string, context: TemplateContext): string {
    const timeText: string = MessageTemplate.formatTime(
      context.receiveTime > 0 ? context.receiveTime : Date.now()
    );
    let out: string = template;
    out = out.split('[app]').join(context.appName);
    out = out.split('[bundle]').join(context.bundleName);
    out = out.split('[title]').join(context.title);
    out = out.split('[content]').join(context.body);
    out = out.split('[msg]').join(context.body);
    out = out.split('[org_content]').join(context.body);
    out = out.split('[additional]').join(context.additionalText);
    out = out.split('[sender]').join(context.sender);
    out = out.split('[caller]').join(context.caller);
    out = out.split('[callType]').join(context.callType);
    out = out.split('[time]').join(timeText);
    out = out.split('[rule]').join(context.ruleName);
    out = out.split('[verification_code]').join(context.verificationCode);
    return out;
  }

  static resolve(
    globalTitleTemplate: string,
    globalBodyTemplate: string,
    serverTitleTemplate: string,
    serverBodyTemplate: string,
    ruleTitleTemplate: string,
    ruleBodyTemplate: string,
    context: TemplateContext,
    defaultTitle: string,
    defaultBody: string
  ): RenderedMessage {
    const titleTemplate: string = MessageTemplate.pick(
      ruleTitleTemplate, serverTitleTemplate, globalTitleTemplate
    );
    const bodyTemplate: string = MessageTemplate.pick(
      ruleBodyTemplate, serverBodyTemplate, globalBodyTemplate
    );
    const result = new RenderedMessage();
    result.titleCustom = titleTemplate.length > 0;
    result.bodyCustom = bodyTemplate.length > 0;
    result.title = result.titleCustom ? MessageTemplate.render(titleTemplate, context) : defaultTitle;
    result.body = result.bodyCustom ? MessageTemplate.render(bodyTemplate, context) : defaultBody;
    return result;
  }

  private static pick(ruleTemplate: string, serverTemplate: string, globalTemplate: string): string {
    const rule: string = ruleTemplate.trim();
    if (rule.length > 0) {
      return rule;
    }
    const server: string = serverTemplate.trim();
    if (server.length > 0) {
      return server;
    }
    return globalTemplate.trim();
  }

  private static formatTime(timestamp: number): string {
    const date = new Date(timestamp);
    const month = String(date.getMonth() + 1).padStart(2, '0');
    const day = String(date.getDate()).padStart(2, '0');
    const hours = String(date.getHours()).padStart(2, '0');
    const minutes = String(date.getMinutes()).padStart(2, '0');
    const seconds = String(date.getSeconds()).padStart(2, '0');
    return `${date.getFullYear()}-${month}-${day} ${hours}:${minutes}:${seconds}`;
  }
}
