import {
  GGSUPER_OFFICIAL_URL,
  ServerType,
  isBarkType,
  isHotifyType,
  isNtfyType,
  isDingtalkType,
  isFeishuType,
  isFeishuAppType,
  isGgsuperType,
  isWecomRobotType,
  isWecomAppType,
  isWebhookType
} from '../utils/ServerTypes';
import { PushServer } from './PushServer';

/**
 * Webhook 自定义请求头键值对（表单动态行）。
 * id 仅用作 ForEach 键：删除中间行后避免 TextInput 与数据错绑。
 */
@ObservedV2
export class WebhookHeaderItem {
  readonly id: string;
  @Trace key: string = '';
  @Trace value: string = '';

  constructor() {
    this.id = `wh_${Date.now()}_${Math.random().toString(36).substring(2, 9)}`;
  }
}

@ObservedV2
export class ServerDraft {
  static readonly LEVEL_OPTIONS: string[] = ['passive', 'active', 'timeSensitive', 'critical'];
  static readonly ALGO_OPTIONS: string[] = ['AES-128', 'AES-192', 'AES-256'];
  static readonly MODE_OPTIONS: string[] = ['CBC', 'ECB', 'GCM'];
  static readonly NTFY_AUTH_OPTIONS: string[] = ['none', 'basic', 'bearer'];
  static readonly WEBHOOK_METHOD_OPTIONS: string[] = ['GET', 'POST', 'PUT', 'PATCH'];

  @Trace type: string = ServerType.BARK;
  @Trace name: string = '';
  @Trace serverUrl: string = '';
  @Trace deviceKey: string = '';
  @Trace group: string = 'HarmonyOS';
  @Trace level: number = 1;
  @Trace icon: string = '';
  @Trace sound: string = '';
  @Trace enabled: boolean = true;
  @Trace enableEncryption: boolean = false;
  @Trace encryptionAlgo: number = 0;
  @Trace encryptionMode: number = 0;
  @Trace encryptionKey: string = '';
  @Trace ntfyAuthType: number = 0;
  @Trace ntfyUsername: string = '';
  @Trace ntfyPassword: string = '';
  @Trace ntfyToken: string = '';
  @Trace dingtalkSecret: string = '';
  @Trace dingtalkMsgType: number = 0;
  @Trace feishuSecret: string = '';
  @Trace feishuMsgType: number = 0;
  @Trace feishuAppId: string = '';
  @Trace feishuAppSecret: string = '';
  @Trace feishuReceiveId: string = '';
  @Trace feishuReceiveIdType: number = 0;
  @Trace ggsuperToken: string = '';
  @Trace ggsuperSender: string = '';
  @Trace ggsuperClickUrl: string = '';
  @Trace wecomMsgType: number = 0;
  @Trace wecomAtAll: boolean = false;
  @Trace wecomAtMobiles: string = '';
  @Trace wecomCorpId: string = '';
  @Trace wecomAgentId: string = '';
  @Trace wecomSecret: string = '';
  @Trace wecomToUser: string = '@all';
  @Trace webhookMethod: number = 1;
  @Trace webhookParams: string = '';
  @Trace webhookSecret: string = '';
  @Trace webhookResponse: string = '';
  @Trace webhookHeaderList: WebhookHeaderItem[] = [];
  @Trace titleTemplate: string = '';
  @Trace bodyTemplate: string = '';
  @Trace ttlEnabled: boolean = false;
  @Trace ttlMinutes: string = '';
  @Trace barkSubtitle: string = '';
  @Trace barkImage: string = '';
  @Trace barkBadge: string = '';
  @Trace barkVolume: string = '';
  @Trace barkCall: boolean = false;
  @Trace barkCopy: string = '';
  @Trace barkAutoCopy: boolean = false;
  @Trace barkUrl: string = '';
  @Trace barkAction: string = '';
  @Trace barkArchive: string = '';
  @Trace barkSoundDuration: string = '';
  @Trace barkForegroundShow: string = '';
  @Trace barkMarkdown: boolean = false;
  @Trace barkInbox: boolean = false;
  @Trace barkData: string = '';

  /** 类型判定谓词——与 PushServer 的同名方法语义一致，均委托给 ServerTypes */
  isBark(): boolean { return isBarkType(this.type); }
  isHotify(): boolean { return isHotifyType(this.type); }
  isNtfy(): boolean { return isNtfyType(this.type); }
  isDingtalk(): boolean { return isDingtalkType(this.type); }
  isFeishu(): boolean { return isFeishuType(this.type); }
  isFeishuApp(): boolean { return isFeishuAppType(this.type); }
  isGgsuper(): boolean { return isGgsuperType(this.type); }
  isWecomRobot(): boolean { return isWecomRobotType(this.type); }
  isWecomApp(): boolean { return isWecomAppType(this.type); }
  isWebhook(): boolean { return isWebhookType(this.type); }

  static fromServer(server: PushServer): ServerDraft {
    const draft = new ServerDraft();
    draft.type = server.type;
    draft.name = server.name;
    draft.serverUrl = server.serverUrl;
    draft.deviceKey = server.deviceKey;
    draft.group = server.group;
    const levelIdx = ServerDraft.LEVEL_OPTIONS.indexOf(server.level);
    draft.level = levelIdx >= 0 ? levelIdx : 1;
    draft.icon = server.icon;
    draft.sound = server.sound;
    draft.enabled = server.enabled;
    draft.enableEncryption = server.enableEncryption;
    const algoIdx = ServerDraft.ALGO_OPTIONS.indexOf(server.encryptionAlgo);
    draft.encryptionAlgo = algoIdx >= 0 ? algoIdx : 0;
    const modeIdx = ServerDraft.MODE_OPTIONS.indexOf(server.encryptionMode);
    draft.encryptionMode = modeIdx >= 0 ? modeIdx : 0;
    draft.encryptionKey = server.encryptionKey;
    const authTypeIdx = ServerDraft.NTFY_AUTH_OPTIONS.indexOf(server.ntfyAuthType);
    draft.ntfyAuthType = authTypeIdx >= 0 ? authTypeIdx : 0;
    draft.ntfyUsername = server.ntfyUsername;
    draft.ntfyPassword = server.ntfyPassword;
    draft.ntfyToken = server.ntfyToken;
    draft.dingtalkSecret = server.dingtalkSecret;
    draft.dingtalkMsgType = server.dingtalkMsgType === 'markdown' ? 1 : 0;
    draft.feishuSecret = server.feishuSecret;
    draft.feishuMsgType = server.feishuMsgType === 'post' ? 1 : 0;
    draft.feishuAppId = server.feishuAppId;
    draft.feishuAppSecret = server.feishuAppSecret;
    draft.feishuReceiveId = server.feishuReceiveId;
    draft.feishuReceiveIdType = server.feishuReceiveIdType === 'chat_id' ? 1 : 0;
    draft.ggsuperToken = server.ggsuperToken;
    draft.ggsuperSender = server.ggsuperSender;
    draft.ggsuperClickUrl = server.ggsuperClickUrl;
    draft.wecomMsgType = server.wecomMsgType === 'markdown' ? 1 : 0;
    draft.wecomAtAll = server.wecomAtAll;
    draft.wecomAtMobiles = server.wecomAtMobiles;
    draft.wecomCorpId = server.wecomCorpId;
    draft.wecomAgentId = server.wecomAgentId;
    draft.wecomSecret = server.wecomSecret;
    draft.wecomToUser = server.wecomToUser;
    const webhookMethodIdx = ServerDraft.WEBHOOK_METHOD_OPTIONS.indexOf(server.webhookMethod);
    draft.webhookMethod = webhookMethodIdx >= 0 ? webhookMethodIdx : 1;
    draft.webhookParams = server.webhookParams;
    draft.webhookSecret = server.webhookSecret;
    draft.webhookResponse = server.webhookResponse;
    // 自定义 Headers：JSON 对象解析为动态 KV 行；解析失败按无自定义头处理，不阻塞编辑
    const headerList: WebhookHeaderItem[] = [];
    const headersJson: string = server.webhookHeaders.trim();
    if (headersJson.length > 0) {
      try {
        const obj = JSON.parse(headersJson) as Record<string, Object>;
        const keys = Object.keys(obj);
        for (let i = 0; i < keys.length; i++) {
          const value: Object | undefined = obj[keys[i]];
          if (value === undefined || value === null) {
            continue;
          }
          const item: WebhookHeaderItem = new WebhookHeaderItem();
          item.key = keys[i];
          item.value = typeof value === 'string' ? value as string : String(value);
          headerList.push(item);
        }
      } catch (e) {
        headerList.splice(0, headerList.length);
      }
    }
    draft.webhookHeaderList = headerList;
    draft.titleTemplate = server.titleTemplate;
    draft.bodyTemplate = server.bodyTemplate;
    draft.ttlEnabled = server.ttlEnabled;
    draft.ttlMinutes = server.ttlMinutes;
    draft.barkSubtitle = server.barkSubtitle;
    draft.barkImage = server.barkImage;
    draft.barkBadge = server.barkBadge;
    draft.barkVolume = server.barkVolume;
    draft.barkCall = server.barkCall;
    draft.barkCopy = server.barkCopy;
    draft.barkAutoCopy = server.barkAutoCopy;
    draft.barkUrl = server.barkUrl;
    draft.barkAction = server.barkAction;
    draft.barkArchive = server.barkArchive;
    draft.barkSoundDuration = server.barkSoundDuration;
    draft.barkForegroundShow = server.barkForegroundShow;
    draft.barkMarkdown = server.barkMarkdown;
    draft.barkInbox = server.barkInbox;
    draft.barkData = server.barkData;
    return draft;
  }

  toServer(id: string): PushServer {
    const server = new PushServer();
    server.id = id;
    server.type = this.type;
    server.name = this.name.trim();
    // ggsuper 使用官方固定地址，忽略用户/历史值
    server.serverUrl = this.isGgsuper() ? GGSUPER_OFFICIAL_URL : this.serverUrl.trim();
    server.deviceKey = this.deviceKey.trim();
    server.enabled = this.enabled;
    server.group = this.group.trim() || 'HarmonyOS';
    server.level = ServerDraft.LEVEL_OPTIONS[this.level] ?? 'active';
    server.icon = this.icon.trim();
    server.sound = this.sound.trim();
    server.enableEncryption = this.enableEncryption;
    server.encryptionAlgo = ServerDraft.ALGO_OPTIONS[this.encryptionAlgo] ?? 'AES-128';
    server.encryptionMode = ServerDraft.MODE_OPTIONS[this.encryptionMode] ?? 'CBC';
    server.encryptionKey = this.encryptionKey;
    server.ntfyAuthType = ServerDraft.NTFY_AUTH_OPTIONS[this.ntfyAuthType] ?? 'none';
    server.ntfyUsername = this.ntfyUsername;
    server.ntfyPassword = this.ntfyPassword;
    server.ntfyToken = this.ntfyToken;
    server.dingtalkSecret = this.dingtalkSecret;
    server.dingtalkMsgType = this.dingtalkMsgType === 1 ? 'markdown' : 'text';
    server.feishuSecret = this.feishuSecret;
    server.feishuMsgType = this.feishuMsgType === 1 ? 'post' : 'text';
    server.feishuAppId = this.feishuAppId;
    server.feishuAppSecret = this.feishuAppSecret;
    server.feishuReceiveId = this.feishuReceiveId;
    server.feishuReceiveIdType = this.feishuReceiveIdType === 1 ? 'chat_id' : 'open_id';
    server.ggsuperToken = this.ggsuperToken.trim();
    server.ggsuperSender = this.ggsuperSender.trim();
    server.ggsuperClickUrl = this.ggsuperClickUrl.trim();
    server.wecomMsgType = this.wecomMsgType === 1 ? 'markdown' : 'text';
    server.wecomAtAll = this.wecomAtAll;
    server.wecomAtMobiles = this.wecomAtMobiles.trim();
    server.wecomCorpId = this.wecomCorpId.trim();
    server.wecomAgentId = this.wecomAgentId.trim();
    server.wecomSecret = this.wecomSecret.trim();
    server.wecomToUser = this.wecomToUser.trim() || '@all';
    server.webhookMethod = ServerDraft.WEBHOOK_METHOD_OPTIONS[this.webhookMethod] ?? 'POST';
    server.webhookParams = this.webhookParams.trim();
    server.webhookSecret = this.webhookSecret.trim();
    server.webhookResponse = this.webhookResponse.trim();
    // 自定义 Headers：KV 行序列化为 JSON 对象；Key 为空的行忽略，同 Key 后行覆盖前行（Map 语义）
    const headers: Record<string, string> = {};
    for (let i = 0; i < this.webhookHeaderList.length; i++) {
      const key: string = this.webhookHeaderList[i].key.trim();
      if (key.length === 0) {
        continue;
      }
      headers[key] = this.webhookHeaderList[i].value.trim();
    }
    server.webhookHeaders = Object.keys(headers).length > 0 ? JSON.stringify(headers) : '';
    server.titleTemplate = this.titleTemplate.trim();
    server.bodyTemplate = this.bodyTemplate.trim();
    server.ttlEnabled = this.ttlEnabled;
    server.ttlMinutes = this.ttlMinutes.trim();
    server.barkSubtitle = this.barkSubtitle.trim();
    server.barkImage = this.barkImage.trim();
    server.barkBadge = this.barkBadge.trim();
    server.barkVolume = this.barkVolume.trim();
    server.barkCall = this.barkCall;
    server.barkCopy = this.barkCopy.trim();
    server.barkAutoCopy = this.barkAutoCopy;
    server.barkUrl = this.barkUrl.trim();
    server.barkAction = this.barkAction.trim();
    server.barkArchive = this.barkArchive.trim();
    server.barkSoundDuration = this.barkSoundDuration.trim();
    server.barkForegroundShow = this.barkForegroundShow.trim();
    server.barkMarkdown = this.barkMarkdown;
    server.barkInbox = this.barkInbox;
    server.barkData = this.barkData.trim();
    return server;
  }
}
