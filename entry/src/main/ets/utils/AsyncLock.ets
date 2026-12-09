/**
 * 简单的 promise 链式异步锁：把并发到来的异步任务排成串行队列。
 *
 * 背景：通知历史/配置的持久化是「变更内存 → putSync + await flush 落盘」的多步事务，
 * 同进程内（扩展回调、UI 操作、回前台补发）无锁并发时会互相覆盖——
 * refreshStore 从文件重建 store 实例的瞬间，可能丢失上一事务尚未 flush 完成的写入
 * （表现为「通知转发成功但历史记录缺失」）。
 * 用同一把锁把每个「读-改-写」事务整体串行化，保证任何读取者
 * 都看不到缺少未落盘数据的中间状态。
 *
 * 注意：非重入锁。持锁任务内严禁再调用任何会加锁的方法，否则死锁。
 */
export class AsyncLock {
  private chain: Promise<void> = Promise.resolve();

  /**
   * 串行执行 task：等前一个任务（无论成败）完成后才开始。
   * task 的异常原样抛给调用方，不影响后续任务排队。
   */
  run<T>(task: () => Promise<T>): Promise<T> {
    const result: Promise<T> = this.chain.then(task);
    this.chain = result.then(
      (): Promise<void> => { return Promise.resolve(); },
      (): Promise<void> => { return Promise.resolve(); }
    );
    return result;
  }
}
