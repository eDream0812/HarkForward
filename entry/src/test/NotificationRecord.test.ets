import { describe, expect, it } from '@ohos/hypium';
import { RuleType } from '../main/ets/models/ForwardRule';
import { NotificationRecord } from '../main/ets/models/NotificationRecord';

export default function notificationRecordTest(): void {
  describe('notificationRecord', () => {
    it('serializesSourceTypeAndDefaultsLegacyRecordsToApp', 0, () => {
      const sms = new NotificationRecord();
      sms.ruleType = RuleType.SMS;
      sms.appName = '短信';
      sms.title = '10086';
      sms.body = '验证码 123456';

      const restored = NotificationRecord.fromObject(sms.toObject());
      expect(restored.ruleType).assertEqual(RuleType.SMS);
      expect(restored.title).assertEqual('10086');

      const legacy = NotificationRecord.fromObject({
        'id': 'legacy-record',
        'appName': '旧应用',
        'title': '旧记录'
      });
      expect(legacy.ruleType).assertEqual(RuleType.APP);
    });
  });
}
