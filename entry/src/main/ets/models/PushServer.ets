import { BarkEncrypt } from '../utils/BarkEncrypt';
import { Logger } from '../utils/Logger';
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

@ObservedV2
export class PushServer {
  @Trace id: string = '';
  @Trace type: string = ServerType.BARK;
  @Trace name: string = '';
  @Trace serverUrl: string = '';
  @Trace deviceKey: string = '';
  @Trace enabled: boolean = true;
  @Trace group: string = 'HarmonyOS';
  @Trace level: string = 'active';
  @Trace icon: string = '';
  @Trace sound: string = '';
  @Trace enableEncryption: boolean = false;
  @Trace encryptionAlgo: string = 'AES-128';
  @Trace encryptionMode: string = 'CBC';
  /** 仅内存态：真实密钥存于 Asset Store Kit，由 AssetKeyStore 回填/同步 */
  @Trace encryptionKey: string = '';
  @Trace ntfyAuthType: string = 'none';
  @Trace ntfyUsername: string = '';
  @Trace ntfyPassword: string = '';
  @Trace ntfyToken: string = '';
  @Trace dingtalkSecret: string = '';
  @Trace dingtalkMsgType: string = 'text';
  @Trace feishuSecret: string = '';
  @Trace feishuMsgType: string = 'text';
  @Trace feishuAppId: string = '';
  @Trace feishuAppSecret: string = '';
  @Trace feishuReceiveId: string = '';
  @Trace feishuReceiveIdType: string = 'open_id';
  @Trace ggsuperToken: string = '';
  @Trace ggsuperSender: string = '';
  @Trace ggsuperClickUrl: string = '';
  @Trace wecomMsgType: string = 'text';
  @Trace wecomAtAll: boolean = false;
  @Trace wecomAtMobiles: string = '';
  @Trace wecomCorpId: string = '';
  @Trace wecomAgentId: string = '';
  @Trace wecomSecret: string = '';
  @Trace wecomToUser: string = '@all';
  @Trace webhookMethod: string = 'POST';
  @Trace webhookParams: string = '';
  @Trace webhookSecret: string = '';
  @Trace webhookResponse: string = '';
  /** 自定义请求头（JSON 对象字符串，如 {"Authorization":"Bearer token"}） */
  @Trace webhookHeaders: string = '';
  /** 服务器级标题模板（空则回退全局模板/默认标题）；规则模板优先于本模板 */
  @Trace titleTemplate: string = '';
  /** 服务器级正文模板（空则回退全局模板/默认正文）；规则模板优先于本模板 */
  @Trace bodyTemplate: string = '';
  /** Bark 推送保活开关：开启后随推送发送 ttl（设备离线时消息保留时长） */
  @Trace ttlEnabled: boolean = false;
  /** 推送保活时长（分钟，字符串输入；发送时 ×60 转秒；非法值不发送） */
  @Trace ttlMinutes: string = '';
  /** Bark 副标题模板 */
  @Trace barkSubtitle: string = '';
  /** Bark 大图 URL 模板 */
  @Trace barkImage: string = '';
  /** Bark 角标数字（字符串输入，发送时转整数） */
  @Trace barkBadge: string = '';
  /** Bark 重要警告音量（0-10） */
  @Trace barkVolume: string = '';
  /** Bark 循环响铃（call=1） */
  @Trace barkCall: boolean = false;
  /** Bark 复制内容模板 */
  @Trace barkCopy: string = '';
  /** Bark 自动复制（autoCopy=1） */
  @Trace barkAutoCopy: boolean = false;
  /** Bark 点击跳转 URL 模板 */
  @Trace barkUrl: string = '';
  /** Bark 点击行为：空=默认，alert/none */
  @Trace barkAction: string = '';
  /** Bark 历史归档：空=跟随客户端，1=保存，0=不保存 */
  @Trace barkArchive: string = '';
  /** Bark 铃声时长（秒，1-60） */
  @Trace barkSoundDuration: string = '';
  /** Bark 前台展示：空=跟随客户端，1=展示，0=不展示 */
  @Trace barkForegroundShow: string = '';
  /** Bark 正文按 Markdown 发送 */
  @Trace barkMarkdown: boolean = false;
  /** Bark 正文按行拆分为收件箱消息 */
  @Trace barkInbox: boolean = false;
  /** Bark 自定义数据载荷模板 */
  @Trace barkData: string = '';

  static generateId(): string {
    return `${Date.now()}_${Math.floor(Math.random() * 100000)}`;
  }

  getPushUrl(): string {
    const baseUrl = this.serverUrl.endsWith('/')
      ? this.serverUrl.slice(0, -1)
      : this.serverUrl;
    return `${baseUrl}/${this.deviceKey}`;
  }

  /**
   * 类型判定谓词。
   *
   * 统一委托给 ServerTypes 的 `isXxxType()`，**不要再写 `type === 'xxx'`**——
   * 那种裸比较曾在 6 个文件里散了 46 处，新增类型时漏改一处就静默走错分支。
   */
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

  /**
   * 是否可用于转发：已启用且配置有效。
   *
   * 「可用服务器」的统一判据——各处直接调用本方法，
   * 避免在多处重复书写 `enabled && isValid()`（曾散布 5 处）。
   */
  isUsable(): boolean {
    return this.enabled && this.isValid();
  }

  isValid(): boolean {
    if (this.isDingtalk() || this.isFeishu()) {
      return this.serverUrl.length > 0;
    }
    if (this.isFeishuApp()) {
      return this.feishuAppId.length > 0 && this.feishuAppSecret.length > 0 && this.feishuReceiveId.length > 0;
    }
    if (this.isGgsuper()) {
      // 地址固定为官方服务，故只校验 Token（serverUrl 由 draft/fromJson 保证非空）
      return this.ggsuperToken.length > 0;
    }
    if (this.isWecomRobot()) {
      return this.serverUrl.length > 0;
    }
    if (this.isWecomApp()) {
      return this.wecomCorpId.length > 0 && this.wecomAgentId.length > 0 && this.wecomSecret.length > 0;
    }
    if (this.isWebhook()) {
      return this.serverUrl.length > 0;
    }
    return this.deviceKey.length > 0 && this.serverUrl.length > 0;
  }

  /**
   * 是否启用了加密但配置不完整（密钥长度不符）。
   *
   * 与 isEncryptionComplete 的互补关系：未启用加密时本方法返回 false，
   * 即「没开加密」不等于「加密配置不完整」。
   * IV 无需配置：按 Bark 官方规范每次推送随机生成。
   */
  hasIncompleteEncryption(): boolean {
    return this.enableEncryption && !this.isEncryptionComplete();
  }

  isEncryptionComplete(): boolean {
    if (!this.enableEncryption) {
      return false;
    }
    const expectedKeyLen = BarkEncrypt.getExpectedKeyLength(this.encryptionAlgo);
    return this.encryptionKey.length === expectedKeyLen;
  }

  toJson(): string {
    return `{"id":${JSON.stringify(this.id)},"type":${JSON.stringify(this.type)},"name":${JSON.stringify(this.name)},"serverUrl":${JSON.stringify(this.serverUrl)},"deviceKey":${JSON.stringify(this.deviceKey)},"enabled":${this.enabled},"group":${JSON.stringify(this.group)},"level":${JSON.stringify(this.level)},"icon":${JSON.stringify(this.icon)},"sound":${JSON.stringify(this.sound)},"enableEncryption":${this.enableEncryption},"encryptionAlgo":${JSON.stringify(this.encryptionAlgo)},"encryptionMode":${JSON.stringify(this.encryptionMode)},"ntfyAuthType":${JSON.stringify(this.ntfyAuthType)},"ntfyUsername":${JSON.stringify(this.ntfyUsername)},"ntfyPassword":${JSON.stringify(this.ntfyPassword)},"ntfyToken":${JSON.stringify(this.ntfyToken)},"dingtalkSecret":${JSON.stringify(this.dingtalkSecret)},"dingtalkMsgType":${JSON.stringify(this.dingtalkMsgType)},"feishuSecret":${JSON.stringify(this.feishuSecret)},"feishuMsgType":${JSON.stringify(this.feishuMsgType)},"feishuAppId":${JSON.stringify(this.feishuAppId)},"feishuAppSecret":${JSON.stringify(this.feishuAppSecret)},"feishuReceiveId":${JSON.stringify(this.feishuReceiveId)},"feishuReceiveIdType":${JSON.stringify(this.feishuReceiveIdType)},"ggsuperToken":${JSON.stringify(this.ggsuperToken)},"ggsuperSender":${JSON.stringify(this.ggsuperSender)},"ggsuperClickUrl":${JSON.stringify(this.ggsuperClickUrl)},"wecomMsgType":${JSON.stringify(this.wecomMsgType)},"wecomAtAll":${this.wecomAtAll},"wecomAtMobiles":${JSON.stringify(this.wecomAtMobiles)},"wecomCorpId":${JSON.stringify(this.wecomCorpId)},"wecomAgentId":${JSON.stringify(this.wecomAgentId)},"wecomSecret":${JSON.stringify(this.wecomSecret)},"wecomToUser":${JSON.stringify(this.wecomToUser)},"webhookMethod":${JSON.stringify(this.webhookMethod)},"webhookParams":${JSON.stringify(this.webhookParams)},"webhookSecret":${JSON.stringify(this.webhookSecret)},"webhookResponse":${JSON.stringify(this.webhookResponse)},"webhookHeaders":${JSON.stringify(this.webhookHeaders)},"titleTemplate":${JSON.stringify(this.titleTemplate)},"bodyTemplate":${JSON.stringify(this.bodyTemplate)},"ttlEnabled":${this.ttlEnabled},"ttlMinutes":${JSON.stringify(this.ttlMinutes)},"barkSubtitle":${JSON.stringify(this.barkSubtitle)},"barkImage":${JSON.stringify(this.barkImage)},"barkBadge":${JSON.stringify(this.barkBadge)},"barkVolume":${JSON.stringify(this.barkVolume)},"barkCall":${this.barkCall},"barkCopy":${JSON.stringify(this.barkCopy)},"barkAutoCopy":${this.barkAutoCopy},"barkUrl":${JSON.stringify(this.barkUrl)},"barkAction":${JSON.stringify(this.barkAction)},"barkArchive":${JSON.stringify(this.barkArchive)},"barkSoundDuration":${JSON.stringify(this.barkSoundDuration)},"barkForegroundShow":${JSON.stringify(this.barkForegroundShow)},"barkMarkdown":${this.barkMarkdown},"barkInbox":${this.barkInbox},"barkData":${JSON.stringify(this.barkData)}}`;
  }

  /**
   * 反序列化。
   *
   * **默认值只写在字段初始化一处**——这里统一用 `obj.x ?? server.x`，
   * 拿「新建实例的默认值」兜底，不再逐字段抄一遍默认值。
   * 历史上这里抄了 29 个默认值，与字段初始化形成两份真相，改一处漏一处就静默分叉。
   *
   * 唯一例外是 id：缺失时**补发一个新 id**（历史数据里可能根本没有 id 字段），
   * 不是取默认值——所以那一行没有跟着改成 `?? server.id`。
   */
  static fromJson(jsonStr: string): PushServer {
    try {
      const obj = JSON.parse(jsonStr) as PushServer;
      const server = new PushServer();
      // id 缺失**不是**取默认值，而是补发一个新 id（历史数据里可能没有 id 字段）
      server.id = obj.id ?? PushServer.generateId();
      server.type = obj.type ?? server.type;
      server.name = obj.name ?? server.name;
      // ggsuper 地址恒为官方服务：覆盖历史数据里残留的自定义地址
      server.serverUrl = server.isGgsuper() ? GGSUPER_OFFICIAL_URL : (obj.serverUrl ?? server.serverUrl);
      server.deviceKey = obj.deviceKey ?? server.deviceKey;
      server.enabled = obj.enabled ?? server.enabled;
      server.group = obj.group ?? server.group;
      server.level = obj.level ?? server.level;
      server.icon = obj.icon ?? server.icon;
      server.sound = obj.sound ?? server.sound;
      server.enableEncryption = obj.enableEncryption ?? server.enableEncryption;
      server.encryptionAlgo = obj.encryptionAlgo ?? server.encryptionAlgo;
      server.encryptionMode = obj.encryptionMode ?? server.encryptionMode;
      // 密钥正式存放于 Asset Store Kit；此处仍读旧版 JSON 中的明文 key，
      // 由 AssetKeyStore.loadInto 迁移进 asset 后，下次保存即从 JSON 剥离
      server.encryptionKey = obj.encryptionKey ?? server.encryptionKey;
      server.ntfyAuthType = obj.ntfyAuthType ?? server.ntfyAuthType;
      server.ntfyUsername = obj.ntfyUsername ?? server.ntfyUsername;
      server.ntfyPassword = obj.ntfyPassword ?? server.ntfyPassword;
      server.ntfyToken = obj.ntfyToken ?? server.ntfyToken;
      server.dingtalkSecret = obj.dingtalkSecret ?? server.dingtalkSecret;
      server.dingtalkMsgType = obj.dingtalkMsgType ?? server.dingtalkMsgType;
      server.feishuSecret = obj.feishuSecret ?? server.feishuSecret;
      server.feishuMsgType = obj.feishuMsgType ?? server.feishuMsgType;
      server.feishuAppId = obj.feishuAppId ?? server.feishuAppId;
      server.feishuAppSecret = obj.feishuAppSecret ?? server.feishuAppSecret;
      server.feishuReceiveId = obj.feishuReceiveId ?? server.feishuReceiveId;
      server.feishuReceiveIdType = obj.feishuReceiveIdType ?? server.feishuReceiveIdType;
      server.ggsuperToken = obj.ggsuperToken ?? server.ggsuperToken;
      server.ggsuperSender = obj.ggsuperSender ?? server.ggsuperSender;
      server.ggsuperClickUrl = obj.ggsuperClickUrl ?? server.ggsuperClickUrl;
      server.wecomMsgType = obj.wecomMsgType ?? server.wecomMsgType;
      server.wecomAtAll = obj.wecomAtAll ?? server.wecomAtAll;
      server.wecomAtMobiles = obj.wecomAtMobiles ?? server.wecomAtMobiles;
      server.wecomCorpId = obj.wecomCorpId ?? server.wecomCorpId;
      server.wecomAgentId = obj.wecomAgentId ?? server.wecomAgentId;
      server.wecomSecret = obj.wecomSecret ?? server.wecomSecret;
      server.wecomToUser = obj.wecomToUser ?? server.wecomToUser;
      server.webhookMethod = obj.webhookMethod ?? server.webhookMethod;
      server.webhookParams = obj.webhookParams ?? server.webhookParams;
      server.webhookSecret = obj.webhookSecret ?? server.webhookSecret;
      server.webhookResponse = obj.webhookResponse ?? server.webhookResponse;
      server.webhookHeaders = obj.webhookHeaders ?? server.webhookHeaders;
      server.titleTemplate = obj.titleTemplate ?? server.titleTemplate;
      server.bodyTemplate = obj.bodyTemplate ?? server.bodyTemplate;
      server.ttlEnabled = obj.ttlEnabled ?? server.ttlEnabled;
      server.ttlMinutes = obj.ttlMinutes ?? server.ttlMinutes;
      server.barkSubtitle = obj.barkSubtitle ?? server.barkSubtitle;
      server.barkImage = obj.barkImage ?? server.barkImage;
      server.barkBadge = obj.barkBadge ?? server.barkBadge;
      server.barkVolume = obj.barkVolume ?? server.barkVolume;
      server.barkCall = obj.barkCall ?? server.barkCall;
      server.barkCopy = obj.barkCopy ?? server.barkCopy;
      server.barkAutoCopy = obj.barkAutoCopy ?? server.barkAutoCopy;
      server.barkUrl = obj.barkUrl ?? server.barkUrl;
      server.barkAction = obj.barkAction ?? server.barkAction;
      server.barkArchive = obj.barkArchive ?? server.barkArchive;
      server.barkSoundDuration = obj.barkSoundDuration ?? server.barkSoundDuration;
      server.barkForegroundShow = obj.barkForegroundShow ?? server.barkForegroundShow;
      server.barkMarkdown = obj.barkMarkdown ?? server.barkMarkdown;
      server.barkInbox = obj.barkInbox ?? server.barkInbox;
      server.barkData = obj.barkData ?? server.barkData;
      return server;
    } catch (e) {
      Logger.error('PushServer.fromJson 解析失败，返回空配置', e);
      return new PushServer();
    }
  }

  /**
   * 深拷贝一份等价配置。
   *
   * 复用 toJson/fromJson，**不再手抄字段列表**——历史上这里逐字抄了 29 个字段，
   * 与 toJson / fromJson 形成三套互不校验的清单：新增字段只要漏改本方法，
   * 用户切一次启用开关该字段就被静默清空（ServerStore 每次切换都走这里）。
   * 现在字段清单只剩 toJson + fromJson 两处，加字段改这两处即可。
   *
   * 唯一例外是 encryptionKey：它**仅内存态、刻意不落盘**（真实密钥存 Asset Store Kit，
   * 见 AssetKeyStore），所以 toJson 里没有它，必须在此显式搬运。
   * 将来若新增其它「不落盘的仅内存字段」，同样需要在此补一行——这是刻意的例外，不是漏改。
   */
  clone(): PushServer {
    const copy: PushServer = PushServer.fromJson(this.toJson());
    copy.encryptionKey = this.encryptionKey;
    return copy;
  }

  /** 返回「除 enabled 外完全相同」的副本——切换启用开关时替换列表项用 */
  withEnabled(enabled: boolean): PushServer {
    const server: PushServer = this.clone();
    server.enabled = enabled;
    return server;
  }
}
