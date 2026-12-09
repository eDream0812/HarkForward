/**
 * 失败诊断信息拼装。
 *
 * 网络连接类失败（如 2300006 DNS 解析失败）往往与设备状态强相关
 * （熄屏冻结、WLAN 未重关联等），仅有错误码无法定位。此处统一把
 * 「是否有网 / 是否通过连通性验证 / 链路类型 / 第几次尝试 / 耗时」
 * 附到失败文案尾部，用户在历史详情页即可直接看到，无需翻 hilog。
 */
export class Diagnostics {
  static build(input: DiagnosticsInput): string {
    return `[net=${input.hasDefaultNet ? 'yes' : 'no'},` +
      `validated=${input.validated ? 'yes' : 'no'},` +
      `bearer=${input.bearer},` +
      `att=${input.attempt},` +
      `t=${input.elapsedMs}ms]`;
  }

  static append(message: string, input: DiagnosticsInput): string {
    return `${message} ${Diagnostics.build(input)}`;
  }
}

export interface DiagnosticsInput {
  hasDefaultNet: boolean;
  validated: boolean;
  bearer: string;
  attempt: number;
  elapsedMs: number;
}
