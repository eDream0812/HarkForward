import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { buffer } from '@kit.ArkTS';
import { Logger } from './Logger';

export interface BarkEncryptResult {
  ciphertext: string;
  iv: string;
}

export class BarkEncrypt {
  private static readonly IV_CHARSETS: string =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

  /**
   * 加密推送 payload。
   *
   * 按 Bark 官方规范（bark.day.app/#/encryption）：IV 随机生成、
   * 每次推送不同，并以 16 位 ASCII 字符随 iv 参数一并提交给服务器。
   * ECB 模式无需 IV。
   */
  static async encrypt(
    plainText: string,
    keyStr: string,
    algo: string,
    mode: string
  ): Promise<BarkEncryptResult | null> {
    try {
      const expectedKeyLen = BarkEncrypt.getExpectedKeyLength(algo);
      if (keyStr.length !== expectedKeyLen) {
        Logger.error(`Key length must be ${expectedKeyLen}, got ${keyStr.length}`);
        return null;
      }

      const aesSpec = BarkEncrypt.getAesSpec(algo);
      const cipherSpec = BarkEncrypt.getCipherSpec(algo, mode);

      const keyHex = BarkEncrypt.asciiToHex(keyStr);
      const keyData = BarkEncrypt.hexToUint8Array(keyHex);
      const symKeyBlob: cryptoFramework.DataBlob = { data: keyData };
      const symKeyGenerator = cryptoFramework.createSymKeyGenerator(aesSpec);
      const symKey = await symKeyGenerator.convertKey(symKeyBlob);

      let ivStr = '';
      let params: cryptoFramework.IvParamsSpec | null = null;
      if (mode !== 'ECB') {
        ivStr = BarkEncrypt.generateRandomIv();
        const ivHex = BarkEncrypt.asciiToHex(ivStr);
        const ivData = BarkEncrypt.hexToUint8Array(ivHex);
        const ivBlob: cryptoFramework.DataBlob = { data: ivData };
        params = {
          algName: 'IvParamsSpec',
          iv: ivBlob
        };
      }

      const cipher = cryptoFramework.createCipher(cipherSpec);
      await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, params);

      const plainBlob: cryptoFramework.DataBlob = {
        data: new Uint8Array(buffer.from(plainText, 'utf-8').buffer)
      };
      const encrypted = await cipher.doFinal(plainBlob);

      const ciphertextBase64 = buffer.from(encrypted.data).toString('base64');

      return {
        ciphertext: ciphertextBase64,
        iv: ivStr
      };
    } catch (e) {
      Logger.error('BarkEncrypt.encrypt failed', e);
      return null;
    }
  }

  /**
   * 生成 16 位随机字母数字 IV。
   *
   * Bark 服务端按「字符即字节」使用 iv 参数，16 个 ASCII 字符
   * 恰好构成 AES 要求的 16 字节初始向量。使用密码学安全随机源。
   */
  private static generateRandomIv(): string {
    const random = cryptoFramework.createRandom();
    const randomData = random.generateRandomSync(16);
    const charsetLen = BarkEncrypt.IV_CHARSETS.length;
    let iv = '';
    for (let i = 0; i < 16; i++) {
      const idx = randomData.data[i] % charsetLen;
      iv += BarkEncrypt.IV_CHARSETS.charAt(idx);
    }
    return iv;
  }

  /**
   * 各 AES 算法所需的密钥字节数。
   *
   * AES-128/192/256 分别对应 128/192/256 bit，即 16/24/32 字节。
   * 注意：密钥字符串经 asciiToHex → hexToUint8Array 往返后，
   * 最终字节数等于输入字符数，因此这里返回的即用户应输入的字符数。
   */
  static getExpectedKeyLength(algo: string): number {
    if (algo === 'AES-192') return 24;
    if (algo === 'AES-256') return 32;
    return 16;
  }

  private static getAesSpec(algo: string): string {
    if (algo === 'AES-192') return 'AES192';
    if (algo === 'AES-256') return 'AES256';
    if (algo !== 'AES-128') {
      Logger.warn(`未知的加密算法 "${algo}"，已回退为 AES128`);
    }
    return 'AES128';
  }

  private static getCipherSpec(algo: string, mode: string): string {
    const aesSpec = BarkEncrypt.getAesSpec(algo);
    if (mode === 'GCM') return `${aesSpec}|GCM|PKCS7`;
    if (mode === 'ECB') return `${aesSpec}|ECB|PKCS7`;
    return `${aesSpec}|CBC|PKCS7`;
  }

  private static asciiToHex(ascii: string): string {
    let hex = '';
    for (let i = 0; i < ascii.length; i++) {
      const code = ascii.charCodeAt(i);
      hex += code.toString(16).padStart(2, '0');
    }
    return hex;
  }

  private static hexToUint8Array(hex: string): Uint8Array {
    const length = hex.length / 2;
    const arr = new Uint8Array(length);
    for (let i = 0; i < length; i++) {
      arr[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
    }
    return arr;
  }
}
