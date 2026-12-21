// Refactor lock, step 3 (SplitTunnelTabView independent sub-view): the card shown when split settings
// are edited while connected ("原状态 vs 改后影响", 「重新连接并生效」 / 「撤销修改」). ArkUI cannot render
// in Node, so the lock compares the card's component tree and every style attribute with the card as
// it was before the split (kept below verbatim). Only the names of the values differ: the page owns all
// texts and decisions and hands them to the card; the card only lays them out.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ETS_ROOT = path.join(path.resolve(__dirname, '..', '..'), 'app', 'entry', 'src', 'main', 'ets');
const CARD_REL = 'ui/split/SplitPendingChangesCard.ets';

// The card before the split (inside `if (this.pendingChangePreview.hasPendingChanges) { ... }`).
const ORIGINAL_CARD = String.raw`
      Column({ space: 10 }) {
        Text(this.t().splitPendingReconnectTitle)
          .fontSize(14)
          .fontWeight(600)
          .fontColor(this.palette().warnAmber)
          .width('100%')

        Column({ space: 4 }) {
          Text(this.t().splitPendingPrevStateLabel)
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().textMuted)
            .width('100%')
          Text(this.pendingChangePreview.previousStateLine)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.palette().textSecondary)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

        Column({ space: 4 }) {
          Text('改后影响（重连后按此运行）')
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.palette().glowBlue)
            .width('100%')
          Text(this.pendingChangePreview.nextImpactLine)
            .fontSize(12)
            .lineHeight(18)
            .fontColor(this.palette().textPrimary)
            .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.palette().bgCard)
        .borderRadius(ThemeMetrics.PILL_RADIUS)

        Row({ space: 8 }) {
          Button(this.isReconnectingApply ? '正在重新连接…' : '重新连接并生效')
            .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
            .fontSize(12)
            .fontWeight(600)
            .fontColor(this.palette().textOnAccent)
            .backgroundColor(this.palette().buttonBlue)
            .borderRadius(ThemeMetrics.PILL_RADIUS)
            .layoutWeight(1)
            .enabled(this.pendingChangePreview.canReconnectApply && !this.isReconnectingApply)
            .accessibilityText('重新连接并让新的分流设置生效')
            .onClick(() => {
              this.onReconnectApplyChanges();
            })

          if (this.pendingChangePreview.canRevertDraft) {
            Button('撤销修改')
              .constraintSize({ minHeight: ThemeMetrics.TOUCH_MIN })
              .fontSize(12)
              .fontColor(this.palette().textSecondary)
              .backgroundColor(this.palette().bgCard)
              .border({ width: 1, color: this.palette().borderSubtle })
              .borderRadius(ThemeMetrics.PILL_RADIUS)
              .layoutWeight(1)
              .enabled(!this.isReconnectingApply)
              .accessibilityText('撤销刚才的修改并保持当前生效设置')
              .onClick(() => {
                this.onRevertPendingDraft();
              })
          }
        }
        .width('100%')
      }
      .width('100%')
      .padding(ThemeMetrics.CARD_PAD)
      .backgroundColor(this.palette().warnBg)
      .border({ width: 1, color: this.palette().warnBorder })
      .borderRadius(ThemeMetrics.CARD_RADIUS)
`;

// What the page hands over, as written in the page (before) and as the card's own props (after).
const SLOTS = [
  ['{title}', 'this.t().splitPendingReconnectTitle', 'this.title'],
  ['{prevLabel}', 'this.t().splitPendingPrevStateLabel', 'this.previousStateLabel'],
  ['{prevLine}', 'this.pendingChangePreview.previousStateLine', 'this.previousStateLine'],
  ['{nextLabel}', "'改后影响（重连后按此运行）'", 'this.nextImpactLabel'],
  ['{nextLine}', 'this.pendingChangePreview.nextImpactLine', 'this.nextImpactLine'],
  ['{reconnectLabel}', "this.isReconnectingApply ? '正在重新连接…' : '重新连接并生效'", 'this.reconnectLabel'],
  ['{canReconnect}', 'this.pendingChangePreview.canReconnectApply', 'this.canReconnectApply'],
  ['{reconnectA11y}', "'重新连接并让新的分流设置生效'", 'this.reconnectA11y'],
  ['{onReconnect}', 'this.onReconnectApplyChanges()', 'this.onReconnectApply()'],
  ['{canRevert}', 'this.pendingChangePreview.canRevertDraft', 'this.canRevertDraft'],
  ['{revertLabel}', "'撤销修改'", 'this.revertLabel'],
  ['{revertA11y}', "'撤销刚才的修改并保持当前生效设置'", 'this.revertA11y'],
  ['{onRevert}', 'this.onRevertPendingDraft()', 'this.onRevertDraft()']
];

function canonical(text, column) {
  let t = text;
  for (const slot of SLOTS) {
    t = t.split(slot[column]).join(slot[0]);
  }
  return t.replace(/\/\/[^\n]*/g, '').replace(/\s+/g, '');
}

function balancedBlockAfter(src, needle) {
  const at = src.indexOf(needle);
  assert.ok(at >= 0, needle);
  const open = src.indexOf('{', at + needle.length - 1);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{') depth += 1;
    if (src[i] === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(open + 1, i);
      }
    }
  }
  throw new Error(`unclosed block after ${needle}`);
}

function read(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

describe('Refactor lock: the pending-changes card looks and acts exactly as before', () => {
  it('same component tree, same attributes, same enabled conditions and actions', () => {
    const page = read('ui/SplitTunnelTabView.ets');
    const builder = balancedBlockAfter(page, 'private buildConnectedPendingChangesCard() {');
    assert.ok(builder.includes('if (this.pendingChangePreview.hasPendingChanges) {'), 'still shown only when there are pending changes');
    const extracted = fs.existsSync(path.join(ETS_ROOT, CARD_REL));
    const current = extracted
      ? balancedBlockAfter(read(CARD_REL), 'build() {')
      : balancedBlockAfter(builder, 'if (this.pendingChangePreview.hasPendingChanges) {');
    assert.equal(canonical(current, extracted ? 2 : 1), canonical(ORIGINAL_CARD, 1));
  });

  it('after the split the page still owns every text and decision and hands them over unchanged', () => {
    if (!fs.existsSync(path.join(ETS_ROOT, CARD_REL))) {
      return;
    }
    const page = read('ui/SplitTunnelTabView.ets');
    const builder = balancedBlockAfter(page, 'private buildConnectedPendingChangesCard() {');
    const call = balancedBlockAfter(builder, 'SplitPendingChangesCard({').replace(/\s+/g, '');
    const expected = [
      'title:this.t().splitPendingReconnectTitle',
      'previousStateLabel:this.t().splitPendingPrevStateLabel',
      'previousStateLine:this.pendingChangePreview.previousStateLine',
      "nextImpactLabel:'改后影响（重连后按此运行）'",
      'nextImpactLine:this.pendingChangePreview.nextImpactLine',
      "reconnectLabel:this.isReconnectingApply?'正在重新连接…':'重新连接并生效'",
      'canReconnectApply:this.pendingChangePreview.canReconnectApply',
      'isReconnectingApply:this.isReconnectingApply',
      "reconnectA11y:'重新连接并让新的分流设置生效'",
      'canRevertDraft:this.pendingChangePreview.canRevertDraft',
      "revertLabel:'撤销修改'",
      "revertA11y:'撤销刚才的修改并保持当前生效设置'",
      'themeMode:this.themeMode',
      'onReconnectApply:()=>{this.onReconnectApplyChanges();}',
      'onRevertDraft:()=>{this.onRevertPendingDraft();}'
    ];
    for (const part of expected) {
      assert.ok(call.includes(part), `the page hands over ${part}`);
    }
    // The card itself holds no text, no store and no connection logic of its own.
    const card = read(CARD_REL);
    assert.equal(/'[^']*[一-鿿][^']*'/.test(card), false, 'no built-in Chinese text in the card');
    for (const forbidden of ['SplitTunnelStore', 'ConnectionController', 'LocaleManager', 'setInterval', 'setTimeout']) {
      assert.equal(card.includes(forbidden), false, `the card does not use ${forbidden}`);
    }
  });
});
