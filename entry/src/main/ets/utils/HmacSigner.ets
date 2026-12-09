import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { buffer, util } from '@kit.ArkTS';

export class HmacSigner {
  /**
   * 钉钉群机器人加签：key = secret，data = `${timestamp}\n${secret}`，结果需 URL 编码。
   */
  static async signDingTalk(secret: string, timestamp: string): Promise<string> {
    const stringToSign = `${timestamp}\n${secret}`;
    const base64 = await HmacSigner.hmacSha256Base64(secret, stringToSign);
    return encodeURIComponent(base64);
  }

  /**
   * 飞书群机器人加签：key = `${timestamp}\n${secret}`，data 为空，结果直接使用。
   */
  static async signFeishu(secret: string, timestamp: string): Promise<string> {
    const stringToSign = `${timestamp}\n${secret}`;
    return HmacSigner.hmacSha256Base64(stringToSign, '');
  }

  /**
   * HMAC-SHA256（字符串进、Base64 出）。
   *
   * 两个平台的差异只在于「谁当 key、谁当 data」，算法本体完全一致，
   * 因此收敛到这一处，避免两套并行实现走偏。
   */
  private static async hmacSha256Base64(keyStr: string, msgStr: string): Promise<string> {
    const keyData = new Uint8Array(buffer.from(keyStr, 'utf-8').buffer);
    const msgData = new Uint8Array(buffer.from(msgStr, 'utf-8').buffer);
    const symKeyBlob: cryptoFramework.DataBlob = { data: keyData };
    const keyGenerator = cryptoFramework.createSymKeyGenerator('HMAC');
    const symKey = await keyGenerator.convertKey(symKeyBlob);
    const mac = cryptoFramework.createMac('SHA256');
    await mac.init(symKey);
    if (msgData.length > 0) {
      await mac.update({ data: msgData });
    }
    const result = await mac.doFinal();
    return new util.Base64Helper().encodeToStringSync(result.data);
  }
}
