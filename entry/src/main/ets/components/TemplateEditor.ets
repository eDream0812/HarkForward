import { ServerType } from '../utils/ServerTypes';
import { TemplateTagBar } from './TemplateTagBar';

const TEMPLATE_TAG_PATTERN: string =
  '(\\[(?:app|bundle|title|content|additional|sender|caller|callType|time|rule|msg|org_content|verification_code)\\])';

const WEBHOOK_TAG_PATTERN: string =
  '(\\[(?:from|content|msg|org_content|title|verification_code|card_slot|timestamp|sign|device_mark|app_version|receive_time)\\])';

const TITLE_SLOT_BASE: number = 0;
const BODY_SLOT_BASE: number = 16;
const SLOTS_PER_FIELD: number = 16;

class TemplateParseResult {
  parts: string[] = [];
  tags: string[] = [];
}

class TemplateToken {
  id: number = 0;
  isTag: boolean = false;
  value: string = '';
  baseId: number = 0;
  charStart: number = 0;

  constructor(id: number, isTag: boolean, value: string, baseId: number, charStart: number) {
    this.id = id;
    this.isTag = isTag;
    this.value = value;
    this.baseId = baseId;
    this.charStart = charStart;
  }
}

export class TemplateTagInsertion {
  readonly fieldKey: string;
  readonly tag: string;

  constructor(fieldKey: string, tag: string) {
    this.fieldKey = fieldKey;
    this.tag = tag;
  }
}

function templateTagLabel(tag: string): string {
  if (tag === '[app]') return '应用名';
  if (tag === '[bundle]') return '包名';
  if (tag === '[title]') return '标题';
  if (tag === '[content]') return '内容';
  if (tag === '[additional]') return '附加文本';
  if (tag === '[sender]') return '发送号码';
  if (tag === '[caller]') return '来电号码';
  if (tag === '[callType]') return '通话类型';
  if (tag === '[time]') return '时间';
  if (tag === '[rule]') return '规则名';
  if (tag === '[verification_code]') return '验证码';
  if (tag === '[msg]') return '消息内容';
  if (tag === '[org_content]') return '原始内容';
  if (tag === '[from]') return '来源应用';
  if (tag === '[card_slot]') return '卡片标题';
  if (tag === '[timestamp]') return '时间戳';
  if (tag === '[sign]') return '签名';
  if (tag === '[device_mark]') return '设备标识';
  if (tag === '[app_version]') return '应用版本';
  if (tag === '[receive_time]') return '接收时间';
  return tag;
}

@ComponentV2
export struct TemplateEditor {
  @Param title: string = '';
  @Param body: string = '';
  @Param templateType: string = 'all';
  @Param fieldKey: string = 'template';
  @Param editable: boolean = true;
  /** 单字段模式：只渲染一个多行编辑器（Webhook Params 等），值走 body/onBodyChange */
  @Param singleField: boolean = false;
  /** 单字段模式下的字段标题；为空时不显示标题 */
  @Param fieldLabel: string = '';
  @Param labelMarginTop: Length = 14;
  @Param placeholder: string = '点击下方标签插入变量';
  @Param compactBody: boolean = false;
  @Param sharedTagBar: boolean = false;
  @Param tagInsertion: TemplateTagInsertion | null = null;
  @Event onTitleChange: (value: string) => void = () => {};
  @Event onBodyChange: (value: string) => void = () => {};
  @Event onActivate: () => void = () => {};
  @Local activeField: string = 'body';
  @Local titleTags: string[] = [];
  @Local bodyTags: string[] = [];
  @Local titleReady: boolean = false;
  @Local bodyReady: boolean = false;
  @Local slotTags: string[] = [];
  @Local dragging: boolean = false;
  @Local draggingSlot: number = -1;
  private dragFromIndex: number = -1;
  private dragFieldIsTitle: boolean = false;
  @Local dragOffsetX: number = 0;
  @Local dragOffsetY: number = 0;
  @Local overlayVisible: boolean = false;
  @Local overlayFieldIsTitle: boolean = false;
  @Local overlayTokens: TemplateToken[] = [];
  @Local overlayDragIndex: number = -1;
  @Local overlayDragId: number = -1;
  @Local overlayChipX: number = 0;
  @Local overlayChipY: number = 0;
  @Local overlayDragLabel: string = '';
  private overlayRectMap: Map<number, number[]> = new Map();
  private dragMoved: boolean = false;
  private dragBaseTokens: TemplateToken[] = [];
  private dragTokenObj: TemplateToken | null = null;
  private lastLiveKey: string = '';
  // 手势 globalX/Y 与 onAreaChange 的 globalPosition 可能不在同一坐标系（真机差一个状态栏高度），
  // 因此不用 origin 做绝对换算，而是以标签自身实测中心为锚点，只用手指位移增量跟手。
  private dragStartGlobalX: number = 0;
  private dragStartGlobalY: number = 0;
  private dragAnchorX: number = 0;
  private dragAnchorY: number = 0;
  private dragAnchorSet: boolean = false;
  // 真实 chip（非镜像）实测中心，按 slot 记录；拖动时以它为锚点，避免不同坐标系/镜像换行差异
  private chipAreaCenter: Map<number, number[]> = new Map();
  private titleOriginX: number = 0;
  private titleOriginY: number = 0;
  private bodyOriginX: number = 0;
  private bodyOriginY: number = 0;
  private titleController: RichEditorController = new RichEditorController();
  private bodyController: RichEditorController = new RichEditorController();
  private titleLength: number = 0;
  private bodyLength: number = 0;
  private initializingTitle: boolean = false;
  private initializingBody: boolean = false;
  private pendingTagRemovalTitle: boolean = false;
  private pendingTagRemovalBody: boolean = false;
  private lastEmittedTitle: string = '';
  private lastEmittedBody: string = '';

  aboutToAppear(): void {
    const slots: string[] = [];
    for (let i = 0; i < BODY_SLOT_BASE + SLOTS_PER_FIELD; i++) {
      slots.push('');
    }
    this.slotTags = slots;
  }

  private titleId(): string {
    return `${this.fieldKey}_title`;
  }

  private bodyId(): string {
    return `${this.fieldKey}_body`;
  }

  private parse(value: string): TemplateParseResult {
    const result = new TemplateParseResult();
    const pattern: string = this.templateType === ServerType.WEBHOOK ? WEBHOOK_TAG_PATTERN : TEMPLATE_TAG_PATTERN;
    const regex = new RegExp(pattern, 'g');
    let lastIndex: number = 0;
    let match = regex.exec(value);
    while (match !== null) {
      const start: number = match.index;
      if (start > lastIndex) {
        result.parts.push(value.substring(lastIndex, start));
      }
      result.parts.push(match[0]);
      result.tags.push(match[0]);
      lastIndex = start + match[0].length;
      match = regex.exec(value);
    }
    if (lastIndex < value.length) {
      result.parts.push(value.substring(lastIndex));
    }
    return result;
  }

  private chipBuilderAt(slot: number): CustomBuilder {
    return (): void => {
      this.ChipAt(slot);
    };
  }

  private initEditor(controller: RichEditorController, value: string, tags: string[], baseSlot: number): number {
    const parsed: TemplateParseResult = this.parse(value);
    tags.splice(0, tags.length);
    const slots: string[] = [...this.slotTags];
    for (let i = 0; i < SLOTS_PER_FIELD; i++) {
      slots[baseSlot + i] = '';
    }
    let length: number = 0;
    let tagCount: number = 0;
    try {
      controller.deleteSpans();
      for (let i = 0; i < parsed.parts.length; i++) {
        const part: string = parsed.parts[i];
        if (tagCount < SLOTS_PER_FIELD && parsed.tags.indexOf(part) >= 0) {
          const slot: number = baseSlot + tagCount;
          slots[slot] = part;
          this.slotTags = [...slots];
          controller.addBuilderSpan(this.chipBuilderAt(slot));
          tags.push(part);
          tagCount++;
          length += 1;
        } else if (part.length > 0) {
          controller.addTextSpan(part, { style: { fontSize: 14, fontColor: $r('app.color.text_primary'), lineHeight: 24 } });
          length += part.length;
        }
      }
    } catch (e) {
      // RichEditor 尚未就绪时忽略，onAppear 会重试
    }
    this.slotTags = slots;
    return length;
  }

  private rebuildTitle(): void {
    this.initializingTitle = true;
    this.titleLength = this.initEditor(this.titleController, this.title, this.titleTags, TITLE_SLOT_BASE);
    this.lastEmittedTitle = this.title;
    this.initializingTitle = false;
  }

  private rebuildBody(): void {
    this.initializingBody = true;
    this.bodyLength = this.initEditor(this.bodyController, this.body, this.bodyTags, BODY_SLOT_BASE);
    this.lastEmittedBody = this.body;
    this.initializingBody = false;
  }

  @Monitor('title')
  onTitlePropChange(): void {
    if (this.titleReady && this.title !== this.lastEmittedTitle) {
      this.rebuildTitle();
    }
  }

  @Monitor('body')
  onBodyPropChange(): void {
    if (this.bodyReady && this.body !== this.lastEmittedBody) {
      this.rebuildBody();
    }
  }

  @Monitor('tagInsertion')
  onTagInsertion(): void {
    const insertion = this.tagInsertion;
    if (this.sharedTagBar && this.bodyReady && insertion !== null && insertion.fieldKey === this.fieldKey) {
      this.insertTag(insertion.tag);
    }
  }

  private textSpans(controller: RichEditorController): RichEditorTextSpanResult[] {
    const out: RichEditorTextSpanResult[] = [];
    try {
      const all = controller.getSpans();
      for (let i = 0; i < all.length; i++) {
        const text = all[i] as RichEditorTextSpanResult;
        if (typeof text.value === 'string') {
          out.push(text);
        }
      }
    } catch (e) {
    }
    return out;
  }

  private serialize(controller: RichEditorController, tags: string[]): string {
    const spans: RichEditorTextSpanResult[] = this.textSpans(controller);
    if (spans.length === 0) {
      return tags.join('');
    }
    let out: string = '';
    let consumedText: number = 0;
    let tagIndex: number = 0;
    for (let i = 0; i < spans.length; i++) {
      const span: RichEditorTextSpanResult = spans[i];
      const start: number = span.spanPosition.spanRange[0];
      let tagsBefore: number = start - consumedText;
      if (tagsBefore < 0) {
        tagsBefore = 0;
      }
      for (let t = 0; t < tagsBefore && tagIndex < tags.length; t++) {
        out += tags[tagIndex];
        tagIndex++;
      }
      out += span.value;
      consumedText = start + span.value.length;
    }
    while (tagIndex < tags.length) {
      out += tags[tagIndex];
      tagIndex++;
    }
    return out;
  }

  private tagRanges(controller: RichEditorController, tags: string[]): number[][] {
    const ranges: number[][] = [];
    const spans: RichEditorTextSpanResult[] = this.textSpans(controller);
    let consumedText: number = 0;
    let tagIndex: number = 0;
    for (let i = 0; i < spans.length; i++) {
      const start: number = spans[i].spanPosition.spanRange[0];
      let tagsBefore: number = start - consumedText;
      if (tagsBefore < 0) {
        tagsBefore = 0;
      }
      for (let t = 0; t < tagsBefore && tagIndex < tags.length; t++) {
        ranges.push([consumedText + t, consumedText + t + 1]);
        tagIndex++;
      }
      consumedText = start + spans[i].value.length;
    }
    let tailStart: number = consumedText;
    while (tagIndex < tags.length) {
      ranges.push([tailStart, tailStart + 1]);
      tailStart++;
      tagIndex++;
    }
    return ranges;
  }

  // 芯片在 RichEditor 中按 1 个字符参与偏移计算，但 getSpans 拿不到 BuilderSpan，
  // 因此删除时必须用变更前的 rangeBefore 对照 tagRanges 同步移除标签，否则 serialize 会把删除的标签补回来。
  private removeDeletedTags(isTitle: boolean, start: number, end: number): void {
    if (end <= start) {
      return;
    }
    const controller: RichEditorController = isTitle ? this.titleController : this.bodyController;
    const tags: string[] = isTitle ? this.titleTags : this.bodyTags;
    if (tags.length === 0) {
      return;
    }
    const ranges: number[][] = this.tagRanges(controller, tags);
    const kept: string[] = [];
    let removed: boolean = false;
    for (let i = 0; i < tags.length; i++) {
      const range: number[] | undefined = ranges[i];
      if (range !== undefined && start < range[1] && end > range[0]) {
        removed = true;
      } else {
        kept.push(tags[i]);
      }
    }
    if (!removed) {
      return;
    }
    tags.splice(0, tags.length);
    for (let i = 0; i < kept.length; i++) {
      tags.push(kept[i]);
    }
    if (isTitle) {
      this.pendingTagRemovalTitle = true;
    } else {
      this.pendingTagRemovalBody = true;
    }
  }

  private handleWillChange(isTitle: boolean, start: number, end: number): boolean {
    if (isTitle ? this.initializingTitle : this.initializingBody) {
      return true;
    }
    this.removeDeletedTags(isTitle, start, end);
    return true;
  }

  private onEditorDidChange(isTitle: boolean): void {
    if (isTitle) {
      if (this.initializingTitle) {
        return;
      }
      if (this.pendingTagRemovalTitle) {
        this.pendingTagRemovalTitle = false;
        this.applyTagRemoval(true);
        return;
      }
    } else {
      if (this.initializingBody) {
        return;
      }
      if (this.pendingTagRemovalBody) {
        this.pendingTagRemovalBody = false;
        this.applyTagRemoval(false);
        return;
      }
    }
    this.onChanged(isTitle);
  }

  // 标签被删除后重建编辑器，把剩余芯片的 slot 重新连续编号，保证长按拖动仍按索引工作。
  private applyTagRemoval(isTitle: boolean): void {
    const controller: RichEditorController = isTitle ? this.titleController : this.bodyController;
    const tags: string[] = isTitle ? this.titleTags : this.bodyTags;
    let caret: number = -1;
    try {
      caret = controller.getCaretOffset();
    } catch (e) {
      caret = -1;
    }
    const raw: string = this.serialize(controller, tags);
    const base: number = isTitle ? TITLE_SLOT_BASE : BODY_SLOT_BASE;
    let length: number = 0;
    if (isTitle) {
      this.initializingTitle = true;
      length = this.initEditor(controller, raw, tags, base);
      this.titleLength = length;
      this.initializingTitle = false;
    } else {
      this.initializingBody = true;
      length = this.initEditor(controller, raw, tags, base);
      this.bodyLength = length;
      this.initializingBody = false;
    }
    if (caret >= 0) {
      try {
        controller.setCaretOffset(caret < length ? caret : length);
      } catch (e) {
        // 光标回填失败不影响删除
      }
    }
    this.onChanged(isTitle);
  }

  private tokensFrom(raw: string): TemplateToken[] {
    const parsed: TemplateParseResult = this.parse(raw);
    const tokens: TemplateToken[] = [];
    let tagCount: number = 0;
    for (let i = 0; i < parsed.parts.length; i++) {
      const part: string = parsed.parts[i];
      if (tagCount < SLOTS_PER_FIELD && parsed.tags.indexOf(part) >= 0) {
        tokens.push(new TemplateToken(tokens.length, true, part, tokens.length, 0));
        tagCount++;
      } else if (part.length > 0) {
        tokens.push(new TemplateToken(tokens.length, false, part, tokens.length, 0));
      }
    }
    return tokens;
  }

  // 按 Unicode 码点拆分，避免把 emoji 等代理对劈成两半
  private splitChars(value: string): string[] {
    const out: string[] = [];
    let i: number = 0;
    while (i < value.length) {
      const code: number = value.charCodeAt(i);
      if (code >= 0xD800 && code <= 0xDBFF && i + 1 < value.length) {
        out.push(value.substring(i, i + 2));
        i += 2;
      } else {
        out.push(value.substring(i, i + 1));
        i += 1;
      }
    }
    return out;
  }

  private rawFromTokens(tokens: TemplateToken[]): string {
    let raw: string = '';
    for (let i = 0; i < tokens.length; i++) {
      raw += tokens[i].value;
    }
    return raw;
  }

  private tagsFromTokens(tokens: TemplateToken[]): string[] {
    const tags: string[] = [];
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i].isTag) {
        tags.push(tokens[i].value);
      }
    }
    return tags;
  }

  private recordOverlayRect(tokenId: number, area: Area): void {
    const left: number = area.globalPosition.x as number;
    const top: number = area.globalPosition.y as number;
    const width: number = area.width as number;
    const height: number = area.height as number;
    this.overlayRectMap.set(tokenId, [left, top, left + width, top + height, left + width / 2, top + height / 2]);
  }

  private startTagDrag(slot: number, globalX: number, globalY: number): void {
    const isTitle: boolean = slot < BODY_SLOT_BASE;
    const base: number = isTitle ? TITLE_SLOT_BASE : BODY_SLOT_BASE;
    const tags: string[] = isTitle ? this.titleTags : this.bodyTags;
    const index: number = slot - base;
    if (index < 0 || index >= tags.length) {
      return;
    }
    this.dragging = true;
    this.draggingSlot = slot;
    this.dragFromIndex = index;
    this.dragFieldIsTitle = isTitle;
    this.activeField = isTitle ? 'title' : 'body';
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
    // 以当前模板字符串为准（serialize 依赖 RichEditor 分段位置，复杂布局下可能丢字符/错序）
    const raw: string = isTitle ? this.title : this.body;
    const tokens: TemplateToken[] = this.tokensFrom(raw);
    let tagCount: number = 0;
    let tokenIndex: number = -1;
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i].isTag) {
        if (tagCount === index) {
          tokenIndex = i;
          break;
        }
        tagCount++;
      }
    }
    if (tokenIndex < 0) {
      return;
    }
    const dragToken: TemplateToken = tokens[tokenIndex];
    // 把文本展开成“逐字符 token”：每个字符单独测量，换行后每一行都能拿到精确矩形，
    // 否则多行文本只得到一个整体外框，第二行起的落点会被第一行宽度带偏。
    let seq: number = 100000;
    const full: TemplateToken[] = [];
    const baseTokens: TemplateToken[] = [];
    for (let i = 0; i < tokens.length; i++) {
      const t: TemplateToken = tokens[i];
      if (i === tokenIndex) {
        t.id = seq;
        seq++;
        full.push(t);
        continue;
      }
      if (t.isTag) {
        t.id = seq;
        seq++;
        full.push(t);
        baseTokens.push(t);
        continue;
      }
      const chars: string[] = this.splitChars(t.value);
      for (let c = 0; c < chars.length; c++) {
        const ct: TemplateToken = new TemplateToken(seq, false, chars[c], 0, 0);
        seq++;
        full.push(ct);
        baseTokens.push(ct);
      }
    }
    this.overlayTokens = full;
    this.overlayDragIndex = tokenIndex;
    this.overlayDragId = dragToken.id;
    this.dragTokenObj = dragToken;
    this.dragBaseTokens = baseTokens;
    this.lastLiveKey = '';
    this.overlayDragLabel = templateTagLabel(tags[index]);
    this.overlayFieldIsTitle = isTitle;
    this.dragStartGlobalX = globalX;
    this.dragStartGlobalY = globalY;
    const chipCenter: number[] | undefined = this.chipAreaCenter.get(slot);
    if (chipCenter !== undefined) {
      this.dragAnchorX = chipCenter[0];
      this.dragAnchorY = chipCenter[1];
      this.dragAnchorSet = true;
    } else {
      this.dragAnchorSet = false;
    }
    this.overlayChipX = globalX - (isTitle ? this.titleOriginX : this.bodyOriginX);
    this.overlayChipY = globalY - (isTitle ? this.titleOriginY : this.bodyOriginY);
    this.overlayRectMap = new Map();
    this.overlayVisible = true;
    this.dragMoved = false;
  }

  private updateTagDrag(offsetX: number, offsetY: number, globalX: number, globalY: number): void {
    if (!this.dragging) {
      return;
    }
    if (!this.overlayVisible) {
      this.dragOffsetX = offsetX;
      this.dragOffsetY = offsetY;
      return;
    }
    // 锚点取自真实 chip 的实测中心（启动时已就绪）
    if (!this.dragAnchorSet) {
      const fallbackX: number = this.overlayFieldIsTitle ? this.titleOriginX : this.bodyOriginX;
      const fallbackY: number = this.overlayFieldIsTitle ? this.titleOriginY : this.bodyOriginY;
      this.overlayChipX = globalX - fallbackX;
      this.overlayChipY = globalY - fallbackY;
      return;
    }
    // 锚点与各 token 矩形同在 onAreaChange 坐标系；叠加手势位移后在“同一坐标系”里得到手指位置，
    // 再减去 origin 换算成 Stack 局部坐标用于显示。这样只依赖位移增量，不受两套 global 坐标系差异影响。
    const originX: number = this.overlayFieldIsTitle ? this.titleOriginX : this.bodyOriginX;
    const originY: number = this.overlayFieldIsTitle ? this.titleOriginY : this.bodyOriginY;
    const fingerX: number = this.dragAnchorX + (globalX - this.dragStartGlobalX);
    const fingerY: number = this.dragAnchorY + (globalY - this.dragStartGlobalY);
    this.overlayChipX = fingerX - originX;
    this.overlayChipY = fingerY - originY;
    this.dragMoved = true;
    this.rebuildLive(fingerX, fingerY);
  }

  // 按手指落点实时重建 token 排列：命中某个字符/标签，就把被拖标签插到它前面或后面。
  // 文本已按字符拆分，因此任何一行的任意字符间隙都能精确命中。
  private rebuildLive(gx: number, gy: number): void {
    const dragged: TemplateToken | null = this.dragTokenObj;
    if (dragged === null) {
      return;
    }
    let target: TemplateToken | null = null;
    let bestDist: number = Number.MAX_VALUE;
    for (let i = 0; i < this.overlayTokens.length; i++) {
      const t: TemplateToken = this.overlayTokens[i];
      if (t.id === this.overlayDragId || t.value === '\n') {
        continue;
      }
      const rect: number[] | undefined = this.overlayRectMap.get(t.id);
      if (rect === undefined) {
        continue;
      }
      if (gx < rect[0] - 8 || gx > rect[2] + 8) {
        continue;
      }
      if (gy < rect[1] - 12 || gy > rect[3] + 12) {
        continue;
      }
      // 取离手指最近的候选，避免相邻行/相邻字符的扩展命中区互相抢占
      const dx: number = gx - rect[4];
      const dy: number = gy - rect[5];
      const dist: number = dx * dx + dy * dy;
      if (dist < bestDist) {
        bestDist = dist;
        target = t;
      }
    }
    if (target === null) {
      return;
    }
    const targetRect: number[] | undefined = this.overlayRectMap.get(target.id);
    const after: boolean = targetRect !== undefined ? gx >= targetRect[4] : false;
    const liveKey: string = `${target.id}|${after}`;
    if (liveKey === this.lastLiveKey) {
      return;
    }
    this.lastLiveKey = liveKey;
    let targetIndex: number = -1;
    for (let i = 0; i < this.dragBaseTokens.length; i++) {
      if (this.dragBaseTokens[i].id === target.id) {
        targetIndex = i;
        break;
      }
    }
    if (targetIndex < 0) {
      return;
    }
    const insertAt: number = after ? targetIndex + 1 : targetIndex;
    const result: TemplateToken[] = this.dragBaseTokens.slice();
    result.splice(insertAt, 0, dragged);
    this.overlayTokens = result;
    this.overlayDragIndex = insertAt;
  }

  private resetTagDrag(): void {
    animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
      this.dragging = false;
      this.draggingSlot = -1;
      this.dragFromIndex = -1;
      this.dragOffsetX = 0;
      this.dragOffsetY = 0;
    });
  }

  private endTagDrag(): void {
    if (!this.dragging) {
      return;
    }
    if (this.overlayVisible) {
      const isTitle: boolean = this.overlayFieldIsTitle;
      const controller: RichEditorController = isTitle ? this.titleController : this.bodyController;
      const tags: string[] = isTitle ? this.titleTags : this.bodyTags;
      const raw: string = this.rawFromTokens(this.overlayTokens);
      const base: number = isTitle ? TITLE_SLOT_BASE : BODY_SLOT_BASE;
      if (isTitle) {
        this.initializingTitle = true;
      } else {
        this.initializingBody = true;
      }
      animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
        const length: number = this.initEditor(controller, raw, tags, base);
        if (isTitle) {
          this.titleLength = length;
          this.initializingTitle = false;
        } else {
          this.bodyLength = length;
          this.initializingBody = false;
        }
        this.overlayVisible = false;
        this.overlayTokens = [];
        this.overlayDragIndex = -1;
        this.overlayDragId = -1;
        this.dragTokenObj = null;
        this.dragBaseTokens = [];
        this.dragging = false;
        this.draggingSlot = -1;
        this.dragFromIndex = -1;
        this.dragOffsetX = 0;
        this.dragOffsetY = 0;
        this.dragMoved = false;
      });
      if (isTitle) {
        this.lastEmittedTitle = raw;
        this.onTitleChange(raw);
      } else {
        this.lastEmittedBody = raw;
        this.onBodyChange(raw);
      }
      return;
    }
    this.resetTagDrag();
    this.onChanged(this.dragFieldIsTitle);
  }

  private insertTag(tag: string): void {
    if (!this.editable) {
      return;
    }
    const isTitle: boolean = this.activeField === 'title';
    const controller: RichEditorController = isTitle ? this.titleController : this.bodyController;
    const tags: string[] = isTitle ? this.titleTags : this.bodyTags;
    if (tags.length >= SLOTS_PER_FIELD) {
      return;
    }
    let caret: number = -1;
    try {
      caret = controller.getCaretOffset();
    } catch (e) {
      caret = -1;
    }
    if (caret < 0) {
      caret = isTitle ? this.titleLength : this.bodyLength;
    }
    let insertIndex: number = 0;
    const existingRanges: number[][] = this.tagRanges(controller, tags);
    for (let i = 0; i < existingRanges.length; i++) {
      if (existingRanges[i][0] < caret) {
        insertIndex++;
      }
    }
    const base: number = isTitle ? TITLE_SLOT_BASE : BODY_SLOT_BASE;
    if (isTitle) {
      this.initializingTitle = true;
    } else {
      this.initializingBody = true;
    }
    try {
      controller.addBuilderSpan(this.chipBuilderAt(base + tags.length), { offset: caret });
    } catch (e) {
      if (isTitle) {
        this.initializingTitle = false;
      } else {
        this.initializingBody = false;
      }
      return;
    }
    const nextTags: string[] = [...tags];
    nextTags.splice(insertIndex, 0, tag);
    const raw: string = this.serialize(controller, nextTags);
    const length: number = this.initEditor(controller, raw, tags, base);
    if (isTitle) {
      this.titleLength = length;
      this.initializingTitle = false;
    } else {
      this.bodyLength = length;
      this.initializingBody = false;
    }
    try {
      controller.setCaretOffset(caret + 1);
    } catch (e) {
      // 光标回填失败不影响插入
    }
    this.onChanged(isTitle);
  }

  private onChanged(isTitle: boolean): void {
    if (isTitle) {
      if (this.initializingTitle) {
        return;
      }
      const value: string = this.serialize(this.titleController, this.titleTags);
      this.lastEmittedTitle = value;
      this.onTitleChange(value);
    } else {
      if (this.initializingBody) {
        return;
      }
      const value: string = this.serialize(this.bodyController, this.bodyTags);
      this.lastEmittedBody = value;
      this.onBodyChange(value);
    }
  }

  private editorPadding(isTitle: boolean): Padding {
    // RichEditor 从顶部排版。紧凑样式给首行留出与普通表单输入框一致的内边距。
    const compact: boolean = isTitle || this.compactBody;
    const horizontal: number = !isTitle && this.compactBody ? 14 : 10;
    return { left: horizontal, right: horizontal, top: compact ? 13 : 8, bottom: compact ? 3 : 8 };
  }

  build(): void {
    Column() {
      if (!this.singleField || this.fieldLabel.length > 0) {
        Text(this.singleField ? this.fieldLabel : '内容模板（可选）')
          .fontSize(13).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: this.labelMarginTop, bottom: 6 })
      }
      Stack({ alignContent: Alignment.TopStart }) {
        RichEditor({ controller: this.bodyController })
          .id(this.bodyId())
          .width('100%')
          .constraintSize({ minHeight: this.compactBody ? 44 : 90 })
          .backgroundColor($r('app.color.surface_variant'))
          .borderRadius(10)
          .padding(this.editorPadding(false))
          .placeholder(this.placeholder, { fontColor: $r('app.color.text_tertiary') })
          .opacity(this.overlayVisible && !this.overlayFieldIsTitle ? 0 : 1)
          .enabled(this.editable)
          .onTouch((event: TouchEvent) => {
            if (event.type === TouchType.Down) {
              this.activeField = 'body';
              this.onActivate();
            } else if (this.overlayVisible && (event.type === TouchType.Up || event.type === TouchType.Cancel)) {
              this.endTagDrag();
            }
          })
          .onFocus(() => {
            this.activeField = 'body';
            this.onActivate();
          })
          .onAreaChange((oldValue: Area, newValue: Area) => {
            this.bodyOriginX = newValue.globalPosition.x as number;
            this.bodyOriginY = newValue.globalPosition.y as number;
          })
          .onAppear(() => { if (!this.bodyReady) { this.rebuildBody(); this.bodyReady = true; } })
          .onDidChange(() => { this.onEditorDidChange(false); })
          .onWillChange((value: RichEditorChangeValue): boolean => {
            return this.handleWillChange(false, value.rangeBefore.start ?? 0, value.rangeBefore.end ?? 0);
          })
        if (this.overlayVisible && !this.overlayFieldIsTitle) {
          this.DragOverlay(false)
        }
      }
      .width('100%')
      .constraintSize({ minHeight: this.compactBody ? 44 : 90 })

      if (!this.singleField) {
        Text('标题模板（可选）')
          .fontSize(13).fontColor($r('app.color.text_tertiary')).width('100%').margin({ top: this.labelMarginTop, bottom: 6 })
        Stack({ alignContent: Alignment.TopStart }) {
          RichEditor({ controller: this.titleController })
            .id(this.titleId())
            .width('100%')
            .height(44)
            .backgroundColor($r('app.color.surface_variant'))
            .borderRadius(10)
            .padding(this.editorPadding(true))
            .placeholder(this.placeholder, { fontColor: $r('app.color.text_tertiary') })
            .maxLines(1)
            .opacity(this.overlayVisible && this.overlayFieldIsTitle ? 0 : 1)
            .enabled(this.editable)
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.activeField = 'title';
              } else if (this.overlayVisible && (event.type === TouchType.Up || event.type === TouchType.Cancel)) {
                this.endTagDrag();
              }
            })
            .onFocus(() => { this.activeField = 'title'; })
            .onAreaChange((oldValue: Area, newValue: Area) => {
              this.titleOriginX = newValue.globalPosition.x as number;
              this.titleOriginY = newValue.globalPosition.y as number;
            })
            .onAppear(() => { if (!this.titleReady) { this.rebuildTitle(); this.titleReady = true; } })
            .onDidChange(() => { this.onEditorDidChange(true); })
            .onWillChange((value: RichEditorChangeValue): boolean => {
              return this.handleWillChange(true, value.rangeBefore.start ?? 0, value.rangeBefore.end ?? 0);
            })
          if (this.overlayVisible && this.overlayFieldIsTitle) {
            this.DragOverlay(true)
          }
        }
        .width('100%')
        .height(44)
      }

      if (!this.sharedTagBar) {
        TemplateTagBar({
          templateType: this.templateType,
          editable: this.editable,
          onInsert: (tag: string) => { this.insertTag(tag); }
        })
          .margin({ top: 12 })
      }
    }
    .width('100%')
  }

  @Builder
  DragOverlay(isTitle: boolean): void {
    Column() {
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        ForEach(this.overlayTokens, (token: TemplateToken, index: number) => {
          if (token.isTag) {
            Text(templateTagLabel(token.value))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.primary'))
              .backgroundColor(token.id === this.overlayDragId ? Color.Transparent : $r('app.color.primary_tint'))
              .border({ width: 1, color: token.id === this.overlayDragId ? Color.Transparent : $r('app.color.primary') })
              .borderRadius(9)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .margin({ left: 2, right: 2 })
              .opacity(token.id === this.overlayDragId ? 0 : 1)
              .onAreaChange((oldValue: Area, newValue: Area) => {
                this.recordOverlayRect(token.id, newValue);
              })
          } else if (token.value === '\n') {
            // 换行：用整行宽、零高度的占位把后续内容强制换到下一行（不会额外多占一行高度）
            Row()
              .width('100%')
              .height(0)
              .onAreaChange((oldValue: Area, newValue: Area) => {
                this.recordOverlayRect(token.id, newValue);
              })
          } else {
            Text(token.value)
              .fontSize(14)
              .lineHeight(24)
              .fontColor($r('app.color.text_primary'))
              .onAreaChange((oldValue: Area, newValue: Area) => {
                this.recordOverlayRect(token.id, newValue);
              })
          }
        }, (token: TemplateToken, index: number) => `${token.id}`)
      }
      .width('100%')
    }
    .width('100%')
    .constraintSize({ minHeight: isTitle || this.compactBody ? 44 : 90, maxHeight: isTitle ? 44 : undefined })
    .backgroundColor($r('app.color.surface_variant'))
    .borderRadius(10)
    .padding(this.editorPadding(isTitle))
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
    .zIndex(100)

    Text(this.overlayDragLabel)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.primary'))
      .backgroundColor($r('app.color.primary_tint'))
      .border({ width: 1, color: $r('app.color.primary') })
      .borderRadius(9)
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .scale({ x: 1.05, y: 1.05 })
      .shadow({ radius: 16, color: 'rgba(0,0,0,0.24)', offsetY: 4 })
      .position({ x: this.overlayChipX, y: this.overlayChipY })
      .translate({ x: '-50%', y: '-50%' })
      .zIndex(200)
      .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  ChipAt(slot: number): void {
    this.Chip(templateTagLabel(this.slotTags[slot]), slot)
  }

  @Builder
  Chip(label: string, slot: number): void {
    Text(label)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.primary'))
      .backgroundColor($r('app.color.primary_tint'))
      .border({ width: 1, color: $r('app.color.primary') })
      .borderRadius(9)
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .margin({ left: 2, right: 2 })
      .scale({
        x: this.dragging && this.draggingSlot === slot ? 1.05 : 1,
        y: this.dragging && this.draggingSlot === slot ? 1.05 : 1
      })
      .shadow(this.dragging && this.draggingSlot === slot
        ? { radius: 16, color: 'rgba(0,0,0,0.24)', offsetY: 4 }
        : { radius: 0, color: Color.Transparent })
      .translate({
        x: this.dragging && this.draggingSlot === slot ? this.dragOffsetX : 0,
        y: this.dragging && this.draggingSlot === slot ? this.dragOffsetY : 0
      })
      .zIndex(this.dragging && this.draggingSlot === slot ? 10 : 0)
      .opacity(this.dragging && this.draggingSlot === slot ? 0 : 1)
      .onAreaChange((oldValue: Area, newValue: Area) => {
        const w: number = newValue.width as number;
        const h: number = newValue.height as number;
        const cx: number = (newValue.globalPosition.x as number) + w / 2;
        const cy: number = (newValue.globalPosition.y as number) + h / 2;
        this.chipAreaCenter.set(slot, [cx, cy]);
      })
      .gesture(
        GestureGroup(GestureMode.Sequence,
          LongPressGesture({ repeat: false, duration: 300 })
            .onAction((event: GestureEvent) => {
              const gx: number = event.fingerList.length > 0 ? event.fingerList[0].globalX : 0;
              const gy: number = event.fingerList.length > 0 ? event.fingerList[0].globalY : 0;
              this.startTagDrag(slot, gx, gy);
            })
            .onActionEnd(() => {
              if (!this.dragMoved) {
                this.endTagDrag();
              }
            }),
          PanGesture({ fingers: 1, distance: 1 })
            .onActionUpdate((event: GestureEvent) => {
              const gx: number = event.fingerList.length > 0 ? event.fingerList[0].globalX : 0;
              const gy: number = event.fingerList.length > 0 ? event.fingerList[0].globalY : 0;
              this.updateTagDrag(event.offsetX, event.offsetY, gx, gy);
            })
            .onActionEnd(() => { this.endTagDrag(); })
            .onActionCancel(() => { this.endTagDrag(); })
        )
      )
  }
}
