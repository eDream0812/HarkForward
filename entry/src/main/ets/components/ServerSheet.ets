import { PushServer } from '../models/PushServer';
import { ServerDraft, WebhookHeaderItem } from '../models/ServerDraft';
import { BarkEncrypt } from '../utils/BarkEncrypt';
import { LayoutUtil } from '../utils/LayoutUtil';
import {
  GGSUPER_OFFICIAL_URL,
  SERVER_TYPES,
  serverTypeDisplayName,
  serverTypeSubtitle,
  serverTypeIndexOf
} from '../utils/ServerTypes';
import { MaterialConfig } from '../utils/UiUtils';
import { ControlMaterialModifier, MenuMaterialModifier } from './MaterialModifier';
import { FormField, FormSelectField, FormStaticField, FormHint, FormSubHeading } from './FormFields';
import { TemplateEditor, TemplateTagInsertion } from './TemplateEditor';
import { TemplateTagBar } from './TemplateTagBar';

@ComponentV2
export struct ServerSheet {
  @Param locked: boolean = false;
  @Param breakpoint: string = 'sm';
  @Param show: boolean = false;
  @Param editingServer: PushServer | null = null;
  @Event onSave: (server: PushServer) => void = () => {};
  @Event onClose: () => void = () => {};
  @Local draft: ServerDraft = new ServerDraft();
  @Local activeBarkTemplate: string = '';
  @Local barkTagInsertion: TemplateTagInsertion | null = null;

  @Monitor('show')
  onShowChange(): void {
    if (this.show) {
      this.draft = this.editingServer ? ServerDraft.fromServer(this.editingServer) : new ServerDraft();
      this.activeBarkTemplate = '';
      this.barkTagInsertion = null;
    }
  }

  build(): void {
    Column()
      .width(0)
      .height(0)
      .bindSheet(this.show, this.SheetForm(), {
        detents: [SheetSize.LARGE],
        showClose: true,
        dragBar: false,
        title: {
          title: this.editingServer ? '编辑服务器' : '添加服务器',
          subtitle: serverTypeSubtitle(this.draft.type)
        },
        systemMaterial: MaterialConfig.sheet(),
        onDisappear: () => { this.onClose(); }
      })
  }

  @Builder
  SheetForm(): void {
    Column() {
      Scroll() {
        Column() {
          Row() {
            Text('服务器类型').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Select(this.typeSelectOptions())
              .selected(serverTypeIndexOf(this.draft.type))
              .value(serverTypeDisplayName(this.draft.type))
              .onSelect((index: number) => {
                const type: string = SERVER_TYPES[index] ?? 'bark';
                if (this.draft.type !== type) {
                  this.activeBarkTemplate = '';
                  this.barkTagInsertion = null;
                  this.draft.type = type;
                }
                // ggsuper 无需填地址，切到该类型时直接锁定官方服务地址
                if (this.draft.isGgsuper()) {
                  this.draft.serverUrl = GGSUPER_OFFICIAL_URL;
                }
              })
              .width(LayoutUtil.controlWidth(140, this.breakpoint)).height(38)
              .optionHeight(240)
              .enabled(!this.locked && !this.editingServer)
              .attributeModifier(new MenuMaterialModifier())
          }.width('100%')
          Divider().color($r('app.color.divider')).margin({ top: 10, bottom: 10 })
          Row() {
            Text('启用服务器').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.draft.enabled })
              .onChange((isOn: boolean) => { this.draft.enabled = isOn; })
              .enabled(!this.locked)
              .attributeModifier(new ControlMaterialModifier())
          }.width('100%')
          Divider().color($r('app.color.divider')).margin({ top: 10, bottom: 10 })
          FormField({
            label: '服务器名称', placeholder: '如：主服务器',
            text: this.draft.name, password: false, editable: !this.locked, labelMarginTop: 0,
            onChange: (value: string) => { this.draft.name = value; }
          })
          if (this.draft.isBark()) {
            FormField({
              label: '服务器推送地址', placeholder: 'https://api.day.app/xxxxxx',
              text: this.draft.serverUrl.length > 0 && this.draft.deviceKey.length > 0 ?
                this.draft.serverUrl + '/' + this.draft.deviceKey : this.draft.serverUrl,
              password: false, editable: !this.locked,
              onChange: (value: string) => {
                const parsed = this.parseBarkUrl(value);
                this.draft.serverUrl = parsed[0];
                this.draft.deviceKey = parsed[1];
              }
            })
            FormHint({ text: '在 Bark App 中复制推送地址即可' })
          } else if (this.draft.isHotify()) {
            FormField({
              label: '服务器地址', placeholder: this.serverUrlPlaceholder(),
              text: this.draft.serverUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.serverUrl = value; }
            })
            FormField({
              label: '设备凭证', placeholder: this.deviceKeyPlaceholder(),
              text: this.draft.deviceKey, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.deviceKey = value; }
            })
            FormHint({ text: this.deviceKeyHint() })
          } else if (this.draft.isNtfy()) {
            FormField({
              label: '服务器地址', placeholder: 'https://ntfy.sh',
              text: this.draft.serverUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.serverUrl = value; }
            })
            FormHint({ text: '地址只需填服务器根地址（如 https://my.domain.com），不要包含 topic；topic 填在下方主题名栏' })
            FormField({
              label: '主题名 (Topic)', placeholder: '如: my_alerts',
              text: this.draft.deviceKey, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.deviceKey = value; }
            })
            FormHint({ text: '支持字母、数字、下划线和连字符，最长 64 字符' })
            FormSubHeading({ text: '认证配置' })
            FormSelectField({
              label: '认证方式', options: [{ value: '无认证' }, { value: '用户名密码' }, { value: '令牌' }],
              selected: this.draft.ntfyAuthType,
              value: ['无认证', '用户名密码', '令牌'][this.draft.ntfyAuthType],
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.ntfyAuthType = index; }
            })
            if (this.draft.ntfyAuthType === 1) {
              FormField({
                label: '用户名', placeholder: '输入用户名',
                text: this.draft.ntfyUsername, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.ntfyUsername = value; }
              })
              FormField({
                label: '密码', placeholder: '输入密码',
                text: this.draft.ntfyPassword, password: true, editable: !this.locked,
                onChange: (value: string) => { this.draft.ntfyPassword = value; }
              })
            }
            if (this.draft.ntfyAuthType === 2) {
              FormField({
                label: '令牌 (Token)', placeholder: '如: tk_AgQdq7mVBoFD37zQVN29RhuMzNIz2',
                text: this.draft.ntfyToken, password: true, editable: !this.locked,
                onChange: (value: string) => { this.draft.ntfyToken = value; }
              })
            }
            FormHint({ text: '请确保使用 HTTPS 以保护认证信息安全' })
          } else if (this.draft.isDingtalk()) {
            FormField({
              label: 'Webhook 地址', placeholder: 'https://oapi.dingtalk.com/robot/send?access_token=xxx',
              text: this.draft.serverUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.serverUrl = value; }
            })
            FormHint({ text: '在钉钉群设置中添加自定义机器人获取 Webhook 地址' })
            FormField({
              label: '加签密钥 (可选)', placeholder: 'SEC...',
              text: this.draft.dingtalkSecret, password: true, editable: !this.locked,
              onChange: (value: string) => { this.draft.dingtalkSecret = value; }
            })
            FormHint({ text: '在机器人安全设置中选择「加签」方式后获取' })
            FormSelectField({
              label: '消息类型', options: [{ value: '文本' }, { value: 'Markdown' }],
              selected: this.draft.dingtalkMsgType,
              value: this.draft.dingtalkMsgType === 0 ? '文本' : 'Markdown',
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.dingtalkMsgType = index; }
            })
          } else if (this.draft.isFeishu()) {
            FormField({
              label: 'Webhook 地址', placeholder: 'https://open.feishu.cn/open-apis/bot/v2/hook/xxx',
              text: this.draft.serverUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.serverUrl = value; }
            })
            FormHint({ text: '在飞书群设置中添加自定义机器人获取 Webhook 地址' })
            FormField({
              label: '签名密钥 (可选)', placeholder: '签名密钥',
              text: this.draft.feishuSecret, password: true, editable: !this.locked,
              onChange: (value: string) => { this.draft.feishuSecret = value; }
            })
            FormHint({ text: '在机器人安全设置中选择「签名校验」方式后获取' })
            FormSelectField({
              label: '消息类型', options: [{ value: '文本' }, { value: '富文本' }],
              selected: this.draft.feishuMsgType,
              value: this.draft.feishuMsgType === 0 ? '文本' : '富文本',
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.feishuMsgType = index; }
            })
          } else if (this.draft.isFeishuApp()) {
            FormField({
              label: 'App ID', placeholder: 'cli_xxx',
              text: this.draft.feishuAppId, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.feishuAppId = value; }
            })
            FormField({
              label: 'App Secret', placeholder: '输入 App Secret',
              text: this.draft.feishuAppSecret, password: true, editable: !this.locked,
              onChange: (value: string) => { this.draft.feishuAppSecret = value; }
            })
            FormSelectField({
              label: '接收者类型', options: [{ value: 'Open ID' }, { value: '群聊 ID' }],
              selected: this.draft.feishuReceiveIdType,
              value: this.draft.feishuReceiveIdType === 0 ? 'Open ID' : '群聊 ID',
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.feishuReceiveIdType = index; }
            })
            FormField({
              label: '接收者 ID', placeholder: this.draft.feishuReceiveIdType === 0 ? 'ou_xxx' : 'oc_xxx',
              text: this.draft.feishuReceiveId, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.feishuReceiveId = value; }
            })
            FormHint({ text: '在飞书开放平台创建应用获取凭证；群聊 ID 可在群设置中获取' })
          } else if (this.draft.isGgsuper()) {
            FormStaticField({
              label: '服务器地址', value: GGSUPER_OFFICIAL_URL, labelMarginTop: 16
            })
            FormHint({ text: '全能消息使用官方固定服务地址，无需填写，只需配置下方 Token' })
            FormField({
              label: '接收端 Token', placeholder: '客户端注册后获取的 Token',
              text: this.draft.ggsuperToken, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.ggsuperToken = value; }
            })
            FormHint({ text: '在全能消息接收客户端中注册获取，用于鉴权' })
            FormField({
              label: '发送者名称 (可选)', placeholder: '如: HarkForward',
              text: this.draft.ggsuperSender, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.ggsuperSender = value; }
            })
            FormHint({ text: '显示在接收端【接收消息】列表中，默认匿名消息' })
            FormField({
              label: '点击跳转 URL (可选)', placeholder: 'https://...',
              text: this.draft.ggsuperClickUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.ggsuperClickUrl = value; }
            })
            FormHint({ text: '推送被点击时跳转的链接；注意：普通用户 1 小时限 3 条、每日有限额，重试不会绕过配额' })
          } else if (this.draft.isWecomRobot()) {
            FormField({
              label: 'Webhook 地址',
              placeholder: 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=xxx',
              text: this.draft.serverUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.serverUrl = value; }
            })
            FormHint({ text: '在群聊设置中添加群机器人，复制生成的 Webhook 地址' })
            FormSelectField({
              label: '消息类型', options: [{ value: '文本' }, { value: 'Markdown' }],
              selected: this.draft.wecomMsgType,
              value: this.draft.wecomMsgType === 0 ? '文本' : 'Markdown',
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.wecomMsgType = index; }
            })
            FormHint({ text: 'Markdown 消息不支持 @ 提醒' })
            Row() {
              Text('提醒所有人').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.draft.wecomAtAll })
                .onChange((isOn: boolean) => { this.draft.wecomAtAll = isOn; })
                .enabled(!this.locked)
                .attributeModifier(new ControlMaterialModifier())
            }.width('100%')
            FormField({
              label: '提醒手机号 (可选)', placeholder: '如: 13800138000,13900139000',
              text: this.draft.wecomAtMobiles, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.wecomAtMobiles = value; }
            })
            FormHint({ text: '仅文本消息支持；多个手机号用英文逗号分隔' })
          } else if (this.draft.isWecomApp()) {
            FormField({
              label: '企业ID (CorpId)', placeholder: '如: ww1234567890abcdef',
              text: this.draft.wecomCorpId, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.wecomCorpId = value; }
            })
            FormHint({ text: '在企业微信管理后台「我的企业」页面复制企业ID' })
            FormField({
              label: 'AgentId', placeholder: '如: 1000002',
              text: this.draft.wecomAgentId, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.wecomAgentId = value; }
            })
            FormHint({ text: '在「应用管理」中创建自建应用后，进入应用复制 AgentId' })
            FormField({
              label: 'Secret', placeholder: '输入应用 Secret',
              text: this.draft.wecomSecret, password: true, editable: !this.locked,
              onChange: (value: string) => { this.draft.wecomSecret = value; }
            })
            FormField({
              label: '指定成员 (可选)', placeholder: '@all',
              text: this.draft.wecomToUser, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.wecomToUser = value; }
            })
            FormHint({ text: '默认 @all 通知应用可见范围内所有人；也可填员工账号，多个用 | 分隔' })
            FormHint({ text: '若提示错误码 60020，需在企业微信后台为该应用配置「企业可信IP」' })
          } else if (this.draft.isWebhook()) {
            FormField({
              label: '请求地址', placeholder: 'https://your-server.com/webhook',
              text: this.draft.serverUrl, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.serverUrl = value; }
            })
            FormSelectField({
              label: '请求方式', options: [{ value: 'GET' }, { value: 'POST' }, { value: 'PUT' }, { value: 'PATCH' }],
              selected: this.draft.webhookMethod,
              value: ServerDraft.WEBHOOK_METHOD_OPTIONS[this.draft.webhookMethod],
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.webhookMethod = index; }
            })
            TemplateEditor({
              body: this.draft.webhookParams,
              templateType: 'webhook',
              fieldKey: 'webhook_params',
              singleField: true,
              fieldLabel: '消息模板（Params） (可选)',
              labelMarginTop: 16,
              placeholder: '如: {"text": "[msg]"} 或 text=[msg]',
              editable: !this.locked,
              onBodyChange: (value: string) => { this.draft.webhookParams = value; }
            })
            FormHint({ text: '以 { 开头按 JSON 报文发送；否则按表单提交；留空时 GET 追加 from/content 参数、POST 发送默认表单' })
            Row() {
              Text('自定义Headers (可选)')
                .fontSize(13)
                .fontColor($r('app.color.text_tertiary'))
                .layoutWeight(1)
              Text('+ 添加')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.primary'))
                .padding({ left: 8, top: 4, bottom: 4 })
                .onClick(() => {
                  if (!this.locked) {
                    this.draft.webhookHeaderList.push(new WebhookHeaderItem());
                  }
                })
            }
            .width('100%')
            .margin({ top: 16, bottom: 6 })
            ForEach(this.draft.webhookHeaderList, (item: WebhookHeaderItem, index: number) => {
              Row({ space: 8 }) {
                TextInput({ text: item.key, placeholder: 'Key' })
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .backgroundColor($r('app.color.surface_variant'))
                  .borderRadius(10)
                  .padding({ left: 14, right: 14 })
                  .enabled(!this.locked)
                  .onChange((value: string) => { item.key = value; })
                TextInput({ text: item.value, placeholder: 'Value' })
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .backgroundColor($r('app.color.surface_variant'))
                  .borderRadius(10)
                  .padding({ left: 14, right: 14 })
                  .enabled(!this.locked)
                  .onChange((value: string) => { item.value = value; })
                Text('×')
                  .fontSize(18)
                  .fontColor($r('app.color.text_tertiary'))
                  .width(36)
                  .height(36)
                  .borderRadius(18)
                  .backgroundColor($r('app.color.surface_variant'))
                  .textAlign(TextAlign.Center)
                  .enabled(!this.locked)
                  .onClick(() => {
                    this.draft.webhookHeaderList.splice(index, 1);
                  })
              }
              .width('100%')
              .margin({ top: 8 })
            }, (item: WebhookHeaderItem) => item.id)
            FormHint({ text: '随请求发送且可覆盖默认请求头；Key 为空的行保存时忽略' })
            FormField({
              label: 'Secert (可选)', placeholder: '输入Secert',
              text: this.draft.webhookSecret, password: true, editable: !this.locked,
              onChange: (value: string) => { this.draft.webhookSecret = value; }
            })
            FormHint({ text: '设置后按照规则生成 sign：HmacSHA256(timestamp+换行+密钥) → Base64 → URL 编码' })
            FormField({
              label: '成功关键字 (可选)', placeholder: '如: success',
              text: this.draft.webhookResponse, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.webhookResponse = value; }
            })
            FormHint({ text: '填写后需响应内容包含该关键字才算发送成功；留空时 HTTP 2xx 即视为成功' })
          }

          FormSubHeading({ text: '自定义消息模板' })
          TemplateEditor({
            title: this.draft.titleTemplate,
            body: this.draft.bodyTemplate,
            templateType: 'all',
            fieldKey: 'server',
            editable: !this.locked,
            onTitleChange: (value: string) => { this.draft.titleTemplate = value; },
            onBodyChange: (value: string) => { this.draft.bodyTemplate = value; }
          })

          if (this.draft.isBark() || this.draft.isHotify() || this.draft.isNtfy()) {
            FormSubHeading({ text: this.draft.isNtfy() ? '推送参数 (ntfy)' : '推送参数' })
            FormField({
              label: this.draft.isNtfy() ? '标签 (Tags)' : '推送分组',
              placeholder: this.draft.isNtfy() ? '如: HarmonyOS' : 'HarmonyOS',
              text: this.draft.group, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.group = value; }
            })
            FormSelectField({
              label: this.draft.isNtfy() ? '优先级 (Priority)' : '中断级别',
              options: this.draft.isNtfy() ?
                [{ value: '1 - 最低 (min)' }, { value: '3 - 默认 (default)' },
                  { value: '4 - 高 (high)' }, { value: '5 - 紧急 (urgent)' }] :
                [{ value: 'passive (静默)' }, { value: 'active (默认)' },
                  { value: 'timeSensitive (时效性)' }, { value: 'critical (重要警告)' }],
              selected: this.draft.level,
              value: ServerDraft.LEVEL_OPTIONS[this.draft.level],
              editable: !this.locked,
              onSelect: (index: number) => { this.draft.level = index; }
            })
            FormField({
              label: '自定义图标 URL', placeholder: 'https://...',
              text: this.draft.icon, password: false, editable: !this.locked,
              onChange: (value: string) => { this.draft.icon = value; }
            })
            if (this.draft.type !== 'ntfy') {
              FormField({
                label: '自定义铃声', placeholder: '如: alarm',
                text: this.draft.sound, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.sound = value; }
              })
            }

            if (this.draft.isBark()) {
              FormSubHeading({ text: 'Bark 扩展参数' })
              FormHint({ text: '留空时不发送' })
              this.BarkTemplateFields()
              FormField({
                label: '大图 URL 模板', placeholder: 'https://...',
                text: this.draft.barkImage, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.barkImage = value; }
              })
              FormField({
                label: '角标数字', placeholder: '如: 1，0 表示清除',
                text: this.draft.barkBadge, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.barkBadge = value; }
              })
              FormField({
                label: '重要警告音量', placeholder: '0-10，仅 critical 级别生效',
                text: this.draft.barkVolume, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.barkVolume = value; }
              })
              Row() {
                Text('循环响铃 30 秒').fontSize(13).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.barkCall })
                  .onChange((isOn: boolean) => { this.draft.barkCall = isOn; })
                  .enabled(!this.locked)
                  .attributeModifier(new ControlMaterialModifier())
              }.width('100%').height(44).alignItems(VerticalAlign.Center)
              Row() {
                Text('自动复制').fontSize(13).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.barkAutoCopy })
                  .onChange((isOn: boolean) => { this.draft.barkAutoCopy = isOn; })
                  .enabled(!this.locked)
                  .attributeModifier(new ControlMaterialModifier())
              }.width('100%').height(44).alignItems(VerticalAlign.Center)
              FormField({
                label: '点击跳转 URL 模板', placeholder: 'https://...',
                text: this.draft.barkUrl, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.barkUrl = value; }
              })
              FormSelectField({
                label: '点击行为',
                options: [{ value: '默认' }, { value: 'alert (操作弹窗)' }, { value: 'none (仅打开应用)' }],
                selected: this.barkActionIndex(),
                value: this.barkActionText(),
                editable: !this.locked,
                onSelect: (index: number) => {
                  this.draft.barkAction = index === 1 ? 'alert' : index === 2 ? 'none' : '';
                }
              })
              FormSelectField({
                label: '历史归档',
                options: [{ value: '跟随客户端' }, { value: '保存' }, { value: '不保存' }],
                selected: this.barkArchiveIndex(),
                value: this.barkArchiveText(),
                editable: !this.locked,
                onSelect: (index: number) => {
                  this.draft.barkArchive = index === 1 ? '1' : index === 2 ? '0' : '';
                }
              })
              FormSelectField({
                label: '前台展示',
                options: [{ value: '跟随客户端' }, { value: '展示' }, { value: '不展示' }],
                selected: this.barkForegroundIndex(),
                value: this.barkForegroundText(),
                editable: !this.locked,
                onSelect: (index: number) => {
                  this.draft.barkForegroundShow = index === 1 ? '1' : index === 2 ? '0' : '';
                }
              })
              FormField({
                label: '铃声时长 (秒)', placeholder: '1-60，需先填写自定义铃声',
                text: this.draft.barkSoundDuration, password: false, editable: !this.locked,
                onChange: (value: string) => { this.draft.barkSoundDuration = value; }
              })
              Row() {
                Text('正文按 Markdown 发送').fontSize(13).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.barkMarkdown })
                  .onChange((isOn: boolean) => { this.draft.barkMarkdown = isOn; })
                  .enabled(!this.locked)
                  .attributeModifier(new ControlMaterialModifier())
              }.width('100%').height(44).alignItems(VerticalAlign.Center)
              Row() {
                Text('正文按行拆分为收件箱').fontSize(13).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.barkInbox })
                  .onChange((isOn: boolean) => { this.draft.barkInbox = isOn; })
                  .enabled(!this.locked)
                  .attributeModifier(new ControlMaterialModifier())
              }.width('100%').height(44).alignItems(VerticalAlign.Center)
              FormSubHeading({ text: '加密推送' })
              Row() {
                Text('启用加密').fontSize(13).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.enableEncryption })
                  .onChange((isOn: boolean) => {
                    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, (): void => {
                      this.draft.enableEncryption = isOn;
                    });
                  })
                  .enabled(!this.locked)
                  .attributeModifier(new ControlMaterialModifier())
              }.width('100%').height(44).alignItems(VerticalAlign.Center)
              if (this.draft.enableEncryption) {
                Column() {
                  FormSelectField({
                    label: '算法', options: [{ value: 'AES-128' }, { value: 'AES-192' }, { value: 'AES-256' }],
                    selected: this.draft.encryptionAlgo,
                    value: ServerDraft.ALGO_OPTIONS[this.draft.encryptionAlgo],
                    editable: !this.locked,
                    onSelect: (index: number) => { this.draft.encryptionAlgo = index; }
                  })
                  FormSelectField({
                    label: '模式', options: [{ value: 'CBC' }, { value: 'ECB' }, { value: 'GCM' }],
                    selected: this.draft.encryptionMode,
                    value: ServerDraft.MODE_OPTIONS[this.draft.encryptionMode],
                    editable: !this.locked,
                    onSelect: (index: number) => { this.draft.encryptionMode = index; }
                  })
                  FormField({
                    label: this.keyLabel(), placeholder: this.keyPlaceholder(),
                    text: this.draft.encryptionKey, password: true, editable: !this.locked,
                    onChange: (value: string) => { this.draft.encryptionKey = value; }
                  })
                  Text(this.keyLenStatus())
                    .fontSize(12)
                    .fontColor(this.keyLenColor())
                    .width('100%').margin({ top: 4 })
                  Text('IV 无需填写：每次推送自动生成随机 IV，随密文一并提交')
                    .fontSize(12)
                    .fontColor($r('app.color.text_tertiary'))
                    .width('100%').margin({ top: 4 })
                }
                .width('100%')
                .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -16 })))
              }

              FormSubHeading({ text: '通知保存时长' })
              Row() {
                Text('开启通知保存时间限制').fontSize(13).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.ttlEnabled })
                  .onChange((isOn: boolean) => {
                    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, (): void => {
                      this.draft.ttlEnabled = isOn;
                    });
                  })
                  .enabled(!this.locked)
                  .attributeModifier(new ControlMaterialModifier())
              }.width('100%').height(44).alignItems(VerticalAlign.Center)
              if (this.draft.ttlEnabled) {
                Column() {
                  FormField({
                    label: '保存时长 (分钟)', placeholder: '如: 60',
                    text: this.draft.ttlMinutes, password: false, editable: !this.locked,
                    onChange: (value: string) => { this.draft.ttlMinutes = value; }
                  })
                  FormHint({ text: '已在客户端保存的通知的存在有效期，只对保存到历史记录的消息生效。到期后客户端会自动删除这条历史记录，同时移除通知中心里对应的推送' })
                }
                .width('100%')
                .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -16 })))
              }
            }
          }

        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 4, bottom: 16 })
      }
      .scrollBar(BarState.Auto)
      .align(Alignment.TopStart)
      .layoutWeight(1)
      .edgeEffect(EdgeEffect.Spring)
      Divider().color($r('app.color.divider'))
      Button('保存')
        .type(ButtonType.Capsule).width('100%').height(44).fontSize(16).fontWeight(FontWeight.Medium)
        .backgroundColor($r('app.color.primary')).fontColor($r('app.color.on_primary'))
        .margin({ top: 12, bottom: 16 })
        .padding({ left: 20, right: 20 })
        .enabled(!this.locked)
        .onClick(() => { this.saveServerFromSheet(); })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  BarkTemplateFields(): void {
    TemplateTagBar({
      hint: '先选中下方的模板输入框，再点标签插入变量',
      editable: !this.locked && this.activeBarkTemplate.length > 0,
      onInsert: (tag: string) => {
        this.barkTagInsertion = new TemplateTagInsertion(this.activeBarkTemplate, tag);
      }
    })
      .margin({ top: 12 })
    TemplateEditor({
      body: this.draft.barkSubtitle,
      fieldKey: 'bark_subtitle',
      singleField: true,
      fieldLabel: '副标题模板',
      placeholder: '如：[app] · [time]',
      labelMarginTop: 16,
      compactBody: true,
      editable: !this.locked,
      sharedTagBar: true,
      tagInsertion: this.barkTagInsertion,
      onActivate: () => { this.activeBarkTemplate = 'bark_subtitle'; },
      onBodyChange: (value: string) => { this.draft.barkSubtitle = value; }
    })
    TemplateEditor({
      body: this.draft.barkCopy,
      fieldKey: 'bark_copy',
      singleField: true,
      fieldLabel: '复制内容模板',
      placeholder: '如：[verification_code]',
      labelMarginTop: 16,
      compactBody: true,
      editable: !this.locked,
      sharedTagBar: true,
      tagInsertion: this.barkTagInsertion,
      onActivate: () => { this.activeBarkTemplate = 'bark_copy'; },
      onBodyChange: (value: string) => { this.draft.barkCopy = value; }
    })
    TemplateEditor({
      body: this.draft.barkData,
      fieldKey: 'bark_data',
      singleField: true,
      fieldLabel: '自定义数据 (data)',
      placeholder: '可输入文本或插入变量',
      labelMarginTop: 16,
      compactBody: true,
      editable: !this.locked,
      sharedTagBar: true,
      tagInsertion: this.barkTagInsertion,
      onActivate: () => { this.activeBarkTemplate = 'bark_data'; },
      onBodyChange: (value: string) => { this.draft.barkData = value; }
    })
  }

  private saveServerFromSheet(): void {
    const id = this.editingServer ? this.editingServer.id : PushServer.generateId();
    const server = this.draft.toServer(id);
    this.onSave(server);
  }

  private expectedKeyLen(): number {
    const algo = ServerDraft.ALGO_OPTIONS[this.draft.encryptionAlgo] ?? 'AES-128';
    return BarkEncrypt.getExpectedKeyLength(algo);
  }

  private barkActionIndex(): number {
    if (this.draft.barkAction === 'alert') {
      return 1;
    }
    return this.draft.barkAction === 'none' ? 2 : 0;
  }

  private barkActionText(): string {
    if (this.draft.barkAction === 'alert') {
      return 'alert (操作弹窗)';
    }
    return this.draft.barkAction === 'none' ? 'none (仅打开应用)' : '默认';
  }

  private barkArchiveIndex(): number {
    if (this.draft.barkArchive === '1') {
      return 1;
    }
    return this.draft.barkArchive === '0' ? 2 : 0;
  }

  private barkArchiveText(): string {
    if (this.draft.barkArchive === '1') {
      return '保存';
    }
    return this.draft.barkArchive === '0' ? '不保存' : '跟随客户端';
  }

  private barkForegroundIndex(): number {
    if (this.draft.barkForegroundShow === '1') {
      return 1;
    }
    return this.draft.barkForegroundShow === '0' ? 2 : 0;
  }

  private barkForegroundText(): string {
    if (this.draft.barkForegroundShow === '1') {
      return '展示';
    }
    return this.draft.barkForegroundShow === '0' ? '不展示' : '跟随客户端';
  }

  private keyLenStatus(): string {
    const expected = this.expectedKeyLen();
    if (this.draft.encryptionKey.length === expected) {
      return '密钥长度正确';
    }
    return `密钥长度错误：当前 ${this.draft.encryptionKey.length} 位，需要 ${expected} 位`;
  }

  private keyLenColor(): Resource {
    if (this.draft.encryptionKey.length === this.expectedKeyLen()) {
      return $r('app.color.success');
    }
    return $r('app.color.danger');
  }

  private keyPlaceholder(): string {
    return `输入 ${this.expectedKeyLen()} 位加密密钥`;
  }

  private keyLabel(): string {
    return `加密密钥（${this.expectedKeyLen()} 位字符）`;
  }

  private serverUrlPlaceholder(): string {
    return 'https://your-hotify-server:8443';
  }

  private deviceKeyPlaceholder(): string {
    return '输入设备token或设备别名';
  }

  private deviceKeyHint(): string {
    return 'Hotify 服务端注册的设备token与设备别名。';
  }

  /** 服务器类型下拉选项——从 SERVER_TYPES 派生，避免与类型枚举成为两份真相 */
  private typeSelectOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < SERVER_TYPES.length; i++) {
      options.push({ value: serverTypeDisplayName(SERVER_TYPES[i]) });
    }
    return options;
  }

  private parseBarkUrl(url: string): string[] {
    const trimmed = url.trim();
    if (trimmed.length === 0) {
      return ['', ''];
    }
    const cleaned = trimmed.endsWith('/') ? trimmed.slice(0, -1) : trimmed;
    const lastSlash = cleaned.lastIndexOf('/');
    if (lastSlash < 0 || lastSlash < 8) {
      return [cleaned, ''];
    }
    return [cleaned.substring(0, lastSlash), cleaned.substring(lastSlash + 1)];
  }
}
