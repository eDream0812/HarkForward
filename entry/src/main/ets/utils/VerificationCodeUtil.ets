/**
 * 验证码提取。
 *
 * 只作为模板变量 [verification_code] 的数据来源，不再改变转发内容本身：
 * 提取不到就返回空串，由模板自然渲染为空。
 * 关键词后 0-12 个非数字字符内的 4-8 位数字视为验证码（排除“10分钟”类干扰）；
 * 不做独立数字兜底——订单号/金额会被误判，宁可漏提不误伤。
 */
export class VerificationCodeUtil {
  private static readonly CODE_PATTERN: RegExp =
    /(?:验证码|校验码|动态码|识别码|确认码|验证代码|授权码|动态密码|security code|verification code|OTP)[^\d]{0,12}(\d{4,8})/i;

  static extract(text: string): string {
    if (text.length === 0) {
      return '';
    }
    const match: RegExpExecArray | null = VerificationCodeUtil.CODE_PATTERN.exec(text);
    if (match === null || match.length < 2) {
      return '';
    }
    return match[1];
  }
}
