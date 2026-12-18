import { PushServer } from './PushServer';
import { MessageTemplate, TemplateContext } from '../utils/MessageTemplate';

/**
 * 单条 Bark 推送的扩展参数。
 *
 * 服务器里保存的是模板，转发时按当前通知的 TemplateContext 渲染成实际值，
 * 并随离线队列 payload 一起落盘，保证补发时与首次发送内容一致。
 */
export class BarkMessageParams {
  subtitle: string = '';
  image: string = '';
  badge: string = '';
  volume: string = '';
  call: string = '';
  copy: string = '';
  autoCopy: string = '';
  url: string = '';
  action: string = '';
  isArchive: string = '';
  soundDuration: string = '';
  foregroundShow: string = '';
  markdown: string = '';
  inboxContent: string[] = [];
  data: string = '';

  static fromServer(server: PushServer, context: TemplateContext, renderedBody: string): BarkMessageParams {
    const params = new BarkMessageParams();
    params.subtitle = MessageTemplate.render(server.barkSubtitle.trim(), context).trim();
    params.image = MessageTemplate.render(server.barkImage.trim(), context).trim();
    params.badge = server.barkBadge.trim();
    params.volume = server.barkVolume.trim();
    params.call = server.barkCall ? '1' : '';
    params.copy = MessageTemplate.render(server.barkCopy.trim(), context).trim();
    params.autoCopy = server.barkAutoCopy && params.copy.length > 0 ? '1' : '';
    params.url = MessageTemplate.render(server.barkUrl.trim(), context).trim();
    params.action = server.barkAction.trim();
    params.isArchive = server.barkArchive.trim();
    params.soundDuration = server.barkSoundDuration.trim();
    params.foregroundShow = server.barkForegroundShow.trim();
    params.markdown = server.barkMarkdown ? renderedBody : '';
    if (server.barkInbox) {
      params.inboxContent = BarkMessageParams.splitLines(renderedBody);
    }
    params.data = MessageTemplate.render(server.barkData.trim(), context).trim();
    return params;
  }

  toObject(): Record<string, Object> {
    return {
      'subtitle': this.subtitle,
      'image': this.image,
      'badge': this.badge,
      'volume': this.volume,
      'call': this.call,
      'copy': this.copy,
      'autoCopy': this.autoCopy,
      'url': this.url,
      'action': this.action,
      'isArchive': this.isArchive,
      'soundDuration': this.soundDuration,
      'foregroundShow': this.foregroundShow,
      'markdown': this.markdown,
      'inboxContent': this.inboxContent,
      'data': this.data
    };
  }

  static fromObject(obj: Record<string, Object>): BarkMessageParams {
    const params = new BarkMessageParams();
    params.subtitle = (obj['subtitle'] as string) ?? params.subtitle;
    params.image = (obj['image'] as string) ?? params.image;
    params.badge = (obj['badge'] as string) ?? params.badge;
    params.volume = (obj['volume'] as string) ?? params.volume;
    params.call = (obj['call'] as string) ?? params.call;
    params.copy = ((obj['copy'] as string) ?? params.copy).trim();
    // 旧版离线队列可能保存了没有复制内容的自动复制标记。
    params.autoCopy = params.copy.length > 0 ? ((obj['autoCopy'] as string) ?? params.autoCopy) : '';
    params.url = (obj['url'] as string) ?? params.url;
    params.action = (obj['action'] as string) ?? params.action;
    params.isArchive = (obj['isArchive'] as string) ?? params.isArchive;
    params.soundDuration = (obj['soundDuration'] as string) ?? params.soundDuration;
    params.foregroundShow = (obj['foregroundShow'] as string) ?? params.foregroundShow;
    params.markdown = (obj['markdown'] as string) ?? params.markdown;
    const rawInbox = obj['inboxContent'] as string[] | undefined;
    params.inboxContent = rawInbox && Array.isArray(rawInbox) ? rawInbox : params.inboxContent;
    params.data = (obj['data'] as string) ?? params.data;
    return params;
  }

  private static splitLines(body: string): string[] {
    const out: string[] = [];
    const lines: string[] = body.split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line: string = lines[i].replace('\r', '').trim();
      if (line.length > 0) {
        out.push(line);
      }
    }
    return out;
  }
}
