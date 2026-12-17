import { describe, expect, it } from '@ohos/hypium';
import { BarkMessageParams } from '../main/ets/models/BarkMessageParams';
import { PushServer } from '../main/ets/models/PushServer';
import { TemplateContext } from '../main/ets/utils/MessageTemplate';
import { VerificationCodeUtil } from '../main/ets/utils/VerificationCodeUtil';

export default function barkMessageParamsTest(): void {
  describe('barkMessageParams', () => {
    it('rendersTemplatesAndRoundTripsRenderedPayload', 0, () => {
      const server = new PushServer();
      server.barkSubtitle = '[app] · [time]';
      server.barkImage = 'https://example.invalid/[bundle].png';
      server.barkBadge = '1';
      server.barkVolume = '5';
      server.barkCall = true;
      server.barkCopy = '[verification_code]';
      server.barkAutoCopy = true;
      server.barkUrl = 'https://example.invalid/[bundle]';
      server.barkAction = 'alert';
      server.barkArchive = '0';
      server.barkSoundDuration = '10';
      server.barkForegroundShow = '0';
      server.barkMarkdown = true;
      server.barkInbox = true;
      server.barkData = '{"source":"[app]"}';

      const context = new TemplateContext();
      context.appName = '微信';
      context.bundleName = 'com.tencent.wechat';
      context.title = '验证码';
      context.body = '验证码 123456';
      context.verificationCode = VerificationCodeUtil.extract(context.body);
      context.receiveTime = 1760000000000;

      const params = BarkMessageParams.fromServer(server, context, '第一行\n第二行');
      expect(params.subtitle).assertContain('微信');
      expect(params.image).assertEqual('https://example.invalid/com.tencent.wechat.png');
      expect(params.copy).assertEqual('123456');
      expect(params.url).assertEqual('https://example.invalid/com.tencent.wechat');
      expect(params.call).assertEqual('1');
      expect(params.autoCopy).assertEqual('1');
      expect(params.action).assertEqual('alert');
      expect(params.isArchive).assertEqual('0');
      expect(params.foregroundShow).assertEqual('0');
      expect(params.markdown).assertEqual('第一行\n第二行');
      expect(params.inboxContent.length).assertEqual(2);
      expect(params.data).assertEqual('{"source":"微信"}');

      const restored = BarkMessageParams.fromObject(params.toObject());
      expect(JSON.stringify(restored.toObject())).assertEqual(JSON.stringify(params.toObject()));
    });

    it('omitsAutoCopyWhenTheRenderedCopyIsEmpty', 0, () => {
      const server = new PushServer();
      server.barkCopy = '[verification_code]';
      server.barkAutoCopy = true;

      const params = BarkMessageParams.fromServer(server, new TemplateContext(), '普通通知');
      expect(params.copy).assertEqual('');
      expect(params.autoCopy).assertEqual('');
    });

    it('clearsLegacyAutoCopyWhenTheQueuedCopyIsBlank', 0, () => {
      const restored = BarkMessageParams.fromObject({ 'copy': ' ', 'autoCopy': '1' });
      expect(restored.copy).assertEqual('');
      expect(restored.autoCopy).assertEqual('');
    });
  });
}
