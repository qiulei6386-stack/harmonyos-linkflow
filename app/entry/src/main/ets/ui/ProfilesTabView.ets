import { ProfileConfigManager } from '../core/ProfileConfigManager';
import type { AuthorizedOutboundProfile, AuthorizedProxyProtocol, RealityProfile } from '../core/ProfileConfigManager';
import { ProfileImportParser } from '../core/ProfileImportParser';
import type { ImportSourceKind, ParsedProfileCandidate, ProfileImportPreview } from '../core/ProfileImportParser';
import type { ProfileSortMode, StoredProfileMeta, StoredSubscriptionMeta } from '../core/ProfileStore';
import { ClientFormatters, ThemeColors } from './ThemeTokens';

@Component
export struct ProfilesTabView {
  @Prop profiles: Array<StoredProfileMeta> = [];
  @Prop subscriptions: Array<StoredSubscriptionMeta> = [];
  @Prop selectedProfileId: string = '';
  @Prop searchQuery: string = '';
  @Prop sortMode: ProfileSortMode = 'recent';
  @Prop showImportModal: boolean = false;
  @Prop isFetchingSubscription: boolean = false;
  @Prop isSwitchingProfile: boolean = false;
  @Prop statusBannerText: string = '';
  @Prop statusBannerIsError: boolean = false;
  @Prop existingDedupHashes: Array<string> = [];

  onSearchChange: (q: string) => void = () => {};
  onCycleSortMode: () => void = () => {};
  onSelectProfile: (profileId: string) => void = () => {};
  onRenameProfile: (profileId: string, newName: string) => void = () => {};
  onDeleteProfile: (profileId: string) => void = () => {};
  onRefreshSubscription: (sourceId: string) => void = () => {};
  onDeleteSubscription: (sourceId: string) => void = () => {};
  onToggleImportModal: (open: boolean) => void = () => {};
  onCommitParsedCandidates: (candidates: Array<ParsedProfileCandidate>, sourceKind: ImportSourceKind) => boolean = () => false;
  onFetchAndPreviewSubscription: (
    url: string,
    subName: string,
    saveUrlForRefresh: boolean,
    onResult: (ok: boolean, body: string, errMsg: string) => void
  ) => void = () => {};
  onCommitSubscriptionCandidates: (
    subName: string,
    httpsUrl: string,
    saveUrlForRefresh: boolean,
    candidates: Array<ParsedProfileCandidate>
  ) => boolean = () => false;

  @State private importMode: ImportSourceKind | 'auto' = 'auto';
  @State private resolvedAutoKind: ImportSourceKind = 'single_uri';
  @State private uriOrBodyInput: string = '';
  @State private subUrlInput: string = '';
  @State private subNameInput: string = '';
  @State private saveSubUrlInVault: boolean = true;
  @State private previewResult: ProfileImportPreview | null = null;
  @State private importFeedback: string = '';
  @State private importFeedbackError: boolean = false;

  // Manual form fields
  @State private manualName: string = '';
  @State private manualProtocol: AuthorizedProxyProtocol = 'vless';
  @State private manualServer: string = '';
  @State private manualPort: string = '443';
  @State private manualCredential: string = '';
  @State private manualSni: string = '';
  @State private manualRealityEnabled: boolean = true;
  @State private manualPublicKey: string = '';
  @State private manualShortId: string = '';
  @State private manualFingerprint: string = 'chrome';
  @State private manualFlow: string = 'xtls-rprx-vision';

  // Inline rename / delete confirmation
  @State private renamingId: string = '';
  @State private renameDraft: string = '';
  @State private confirmDeleteId: string = '';

  private buildExistingHashSet(): Set<string> {
    const set: Set<string> = new Set<string>();
    for (let i = 0; i < this.existingDedupHashes.length; i++) {
      set.add(this.existingDedupHashes[i]);
    }
    return set;
  }

  private sortModeLabel(): string {
    if (this.sortMode === 'name') {
      return '按名称';
    }
    if (this.sortMode === 'latency') {
      return '按延迟';
    }
    return '最近使用';
  }

  private clearImportForm(): void {
    this.uriOrBodyInput = '';
    this.subUrlInput = '';
    this.subNameInput = '';
    this.resolvedAutoKind = 'single_uri';
    this.previewResult = null;
    this.importFeedback = '';
    this.importFeedbackError = false;
    this.manualName = '';
    this.manualServer = '';
    this.manualPort = '443';
    this.manualCredential = '';
    this.manualSni = '';
    this.manualPublicKey = '';
    this.manualShortId = '';
  }

  private detectedAutoHintLabel(): string {
    const det = ProfileImportParser.detectAutoImportKind(this.uriOrBodyInput);
    if (det === 'https_subscription') {
      return '已识别：HTTPS 订阅链接（点击下方按钮才会手动拉取）';
    }
    if (det === 'single_uri') {
      return '已识别：单条节点链接（VLESS / Trojan / SS / Hysteria2）';
    }
    if (det === 'offline_body') {
      return '已识别：多行节点或 Base64 订阅正文（纯本地解码）';
    }
    return '统一导入框：支持单条节点、离线/Base64 正文或 HTTPS 订阅地址';
  }

  private runLocalPreview(): void {
    if (this.importMode === 'auto') {
      const detected = ProfileImportParser.detectAutoImportKind(this.uriOrBodyInput);
      if (detected === 'empty') {
        this.previewResult = null;
        this.importFeedback = '请先粘贴单条节点链接、离线订阅正文或 HTTPS 订阅地址。';
        this.importFeedbackError = true;
        return;
      }
      if (detected === 'https_subscription') {
        this.resolvedAutoKind = 'https_subscription';
        this.subUrlInput = this.uriOrBodyInput.trim();
        this.triggerHttpsSubscriptionPreview();
        return;
      }
      this.resolvedAutoKind = detected;
      const autoPreview: ProfileImportPreview = ProfileImportParser.parseImportContent(
        this.uriOrBodyInput,
        detected,
        this.buildExistingHashSet()
      );
      this.previewResult = autoPreview;
      if (autoPreview.valid) {
        this.importFeedback = `自动识别并解析成功：${autoPreview.candidates.length} 个有效节点${autoPreview.decodedFromBase64 ? '（已自动 Base64 解码）' : ''}`;
        this.importFeedbackError = false;
      } else {
        this.importFeedback = autoPreview.errors.join('；');
        this.importFeedbackError = true;
      }
      return;
    }

    if (this.importMode === 'manual_form') {
      const prof: AuthorizedOutboundProfile = ProfileConfigManager.createEmptyTemplateProfile();
      prof.protocol = this.manualProtocol;
      prof.server = this.manualServer.trim();
      prof.serverPort = Number(this.manualPort.trim());
      prof.credential = this.manualCredential.trim();
      prof.serverName = this.manualSni.trim();
      prof.tlsEnabled = this.manualProtocol !== 'shadowsocks';
      if (this.manualProtocol === 'vless' && this.manualRealityEnabled) {
        const reality: RealityProfile = {
          publicKey: this.manualPublicKey.trim(),
          shortId: this.manualShortId.trim(),
          fingerprint: this.manualFingerprint.trim().length > 0 ? this.manualFingerprint.trim() : 'chrome',
          flow: this.manualFlow.trim()
        };
        prof.reality = reality;
      }
      const val = ProfileConfigManager.validateProfile(prof);
      if (!val.valid) {
        this.previewResult = null;
        this.importFeedback = val.errors.join('；');
        this.importFeedbackError = true;
        return;
      }
      const cand: ParsedProfileCandidate | null = ProfileImportParser.buildManualCandidate(this.manualName, prof);
      if (cand === null) {
        this.importFeedback = '手工节点校验失败，请检查参数。';
        this.importFeedbackError = true;
        return;
      }
      const existing: Set<string> = this.buildExistingHashSet();
      if (existing.has(cand.dedupHash)) {
        this.previewResult = null;
        this.importFeedback = '该节点已存在，已自动去重。';
        this.importFeedbackError = true;
        return;
      }
      this.previewResult = {
        valid: true,
        sourceKind: 'manual_form',
        decodedFromBase64: false,
        totalLinesScanned: 1,
        candidates: [cand],
        invalidCount: 0,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: [],
        warnings: []
      };
      this.importFeedback = '校验通过，请确认预览后保存至平台安全存储。';
      this.importFeedbackError = false;
      return;
    }

    const preview: ProfileImportPreview = ProfileImportParser.parseImportContent(
      this.uriOrBodyInput,
      this.importMode,
      this.buildExistingHashSet()
    );
    this.previewResult = preview;
    if (preview.valid) {
      this.importFeedback = `解析成功：${preview.candidates.length} 个有效节点${preview.decodedFromBase64 ? '（已自动 Base64 解码）' : ''}`;
      this.importFeedbackError = false;
    } else {
      this.importFeedback = preview.errors.join('；');
      this.importFeedbackError = true;
    }
  }

  private triggerHttpsSubscriptionPreview(): void {
    const check = ProfileImportParser.validateSubscriptionUrl(this.subUrlInput);
    if (!check.valid) {
      this.previewResult = null;
      this.importFeedback = check.errors.join(' ');
      this.importFeedbackError = true;
      return;
    }
    this.importFeedback = `正在从 ${check.maskedHost} 拉取 HTTPS 订阅…`;
    this.importFeedbackError = false;
    this.onFetchAndPreviewSubscription(
      check.normalizedUrl,
      this.subNameInput.trim(),
      this.saveSubUrlInVault,
      (ok: boolean, body: string, errMsg: string) => {
        if (!ok) {
          this.previewResult = null;
          this.importFeedback = errMsg;
          this.importFeedbackError = true;
          return;
        }
        const preview: ProfileImportPreview = ProfileImportParser.parseImportContent(
          body,
          'https_subscription',
          this.buildExistingHashSet()
        );
        this.previewResult = preview;
        if (preview.valid) {
          this.importFeedback = `拉取并解析成功：共 ${preview.candidates.length} 个新节点，确认后将加密写入系统安全存储。`;
          this.importFeedbackError = false;
        } else {
          this.importFeedback = preview.errors.join('；');
          this.importFeedbackError = true;
        }
      }
    );
  }

  private confirmSavePreview(): void {
    if (this.previewResult === null || !this.previewResult.valid || this.previewResult.candidates.length === 0) {
      return;
    }
    let ok: boolean = false;
    const effectiveKind: ImportSourceKind = this.importMode === 'auto' ? this.resolvedAutoKind : this.importMode;
    if (effectiveKind === 'https_subscription') {
      ok = this.onCommitSubscriptionCandidates(
        this.subNameInput.trim(),
        this.subUrlInput.trim(),
        this.saveSubUrlInVault,
        this.previewResult.candidates
      );
    } else {
      ok = this.onCommitParsedCandidates(this.previewResult.candidates, effectiveKind);
    }
    if (ok) {
      this.clearImportForm();
      this.onToggleImportModal(false);
    }
  }

  @Builder
  private buildImportPanel() {
    Column({ space: 12 }) {
      Row() {
        Text('导入连接配置')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Button('取消')
          .height(30)
          .fontSize(12)
          .fontColor(ThemeColors.TEXT_MUTED)
          .backgroundColor(ThemeColors.BG_ELEVATED)
          .borderRadius(8)
          .onClick(() => {
            this.clearImportForm();
            this.onToggleImportModal(false);
          })
      }
      .width('100%')

      Text('仅处理您主动输入的内容（绝不自动读取剪贴板）；节点凭据通过系统安全存储加密保护，失败时绝不退回明文保存。')
        .fontSize(11)
        .fontColor(ThemeColors.TEXT_MUTED)
        .width('100%')

      // Unified Auto-Import Mode + Manual Form (with direct HTTPS tab kept accessible)
      Row({ space: 6 }) {
        this.buildModePill('智能自动导入', 'auto')
        this.buildModePill('HTTPS 订阅', 'https_subscription')
        this.buildModePill('手动填写', 'manual_form')
      }
      .width('100%')

      if (this.importMode === 'auto' || this.importMode === 'single_uri' || this.importMode === 'offline_body') {
        Text(this.detectedAutoHintLabel())
          .fontSize(11)
          .fontColor(ThemeColors.GLOW_BLUE)
          .width('100%')

        TextArea({
          placeholder: '粘贴任意单条节点（vless:// / trojan:// / ss:// / hysteria2://）、离线/Base64 订阅正文，或 https:// 订阅地址',
          text: this.uriOrBodyInput
        })
          .height(104)
          .fontSize(12)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_CANVAS)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(10)
          .width('100%')
          .onChange((val: string) => {
            this.uriOrBodyInput = val;
            this.previewResult = null;
          })

        if (ProfileImportParser.detectAutoImportKind(this.uriOrBodyInput) === 'https_subscription') {
          TextInput({ placeholder: '订阅名称（可选，例如：主力订阅）', text: this.subNameInput })
            .height(38)
            .fontSize(12)
            .fontColor(ThemeColors.TEXT_PRIMARY)
            .placeholderColor(ThemeColors.TEXT_HINT)
            .backgroundColor(ThemeColors.BG_CANVAS)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(8)
            .onChange((v: string) => {
              this.subNameInput = v;
            })
        }

        Button(
          this.isFetchingSubscription
            ? '正在拉取订阅…'
            : (ProfileImportParser.detectAutoImportKind(this.uriOrBodyInput) === 'https_subscription'
              ? '手动拉取并预览'
              : '自动识别并预览')
        )
          .width('100%')
          .height(40)
          .fontSize(13)
          .fontWeight(600)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .backgroundColor(ThemeColors.BUTTON_BLUE)
          .borderRadius(10)
          .enabled(!this.isFetchingSubscription)
          .onClick(() => {
            this.runLocalPreview();
          })
      } else if (this.importMode === 'https_subscription') {
        TextInput({ placeholder: '订阅名称（可选，例如：主力订阅）', text: this.subNameInput })
          .height(40)
          .fontSize(13)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_CANVAS)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(10)
          .onChange((v: string) => {
            this.subNameInput = v;
          })

        TextInput({ placeholder: 'https:// 订阅地址（仅 HTTPS，不跟随跳转）', text: this.subUrlInput })
          .type(InputType.Password)
          .showPasswordIcon(false)
          .enableAutoFill(false)
          .copyOption(CopyOptions.None)
          .height(42)
          .fontSize(13)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_CANVAS)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(10)
          .onChange((v: string) => {
            this.subUrlInput = v;
            this.previewResult = null;
          })

        Row() {
          Text('加密保存订阅地址以支持手动更新')
            .fontSize(12)
            .fontColor(ThemeColors.TEXT_SECONDARY)
            .layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.saveSubUrlInVault })
            .selectedColor(ThemeColors.PRIMARY_BLUE)
            .onChange((on: boolean) => {
              this.saveSubUrlInVault = on;
            })
        }
        .width('100%')

        Button(this.isFetchingSubscription ? '正在拉取订阅…' : '手动拉取并预览')
          .width('100%')
          .height(40)
          .fontSize(13)
          .fontWeight(600)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .backgroundColor(ThemeColors.BUTTON_BLUE)
          .borderRadius(10)
          .enabled(!this.isFetchingSubscription)
          .onClick(() => {
            this.triggerHttpsSubscriptionPreview();
          })
      } else {
        // Manual Form
        Row({ space: 6 }) {
          this.buildProtoPill('VLESS', 'vless')
          this.buildProtoPill('Trojan', 'trojan')
          this.buildProtoPill('HY2', 'hysteria2')
          this.buildProtoPill('SS', 'shadowsocks')
        }
        .width('100%')

        TextInput({ placeholder: '显示名称（例如：新加坡 01）', text: this.manualName })
          .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
          .onChange((v: string) => { this.manualName = v; })

        Row({ space: 8 }) {
          TextInput({ placeholder: '服务器域名或 IP', text: this.manualServer })
            .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
            .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
            .layoutWeight(3)
            .onChange((v: string) => { this.manualServer = v; })
          TextInput({ placeholder: '端口', text: this.manualPort })
            .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
            .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
            .layoutWeight(1)
            .onChange((v: string) => { this.manualPort = v; })
        }
        .width('100%')

        TextInput({ placeholder: this.manualProtocol === 'vless' ? 'UUID' : '密码 / 凭据', text: this.manualCredential })
          .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None)
          .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
          .onChange((v: string) => { this.manualCredential = v; })

        if (this.manualProtocol !== 'shadowsocks') {
          TextInput({ placeholder: 'SNI 域名', text: this.manualSni })
            .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
            .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
            .onChange((v: string) => { this.manualSni = v; })
        }

        if (this.manualProtocol === 'vless') {
          Row() {
            Text('启用 REALITY')
              .fontSize(12).fontColor(ThemeColors.TEXT_SECONDARY).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.manualRealityEnabled })
              .selectedColor(ThemeColors.PRIMARY_BLUE)
              .onChange((on: boolean) => { this.manualRealityEnabled = on; })
          }
          .width('100%')

          if (this.manualRealityEnabled) {
            TextInput({ placeholder: 'REALITY 公钥 (43 位 Base64URL)', text: this.manualPublicKey })
              .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
              .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
              .onChange((v: string) => { this.manualPublicKey = v; })
            Row({ space: 8 }) {
              TextInput({ placeholder: 'Short ID (十六进制)', text: this.manualShortId })
                .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
                .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
                .layoutWeight(1)
                .onChange((v: string) => { this.manualShortId = v; })
              TextInput({ placeholder: 'uTLS 指纹', text: this.manualFingerprint })
                .height(38).fontSize(12).fontColor(ThemeColors.TEXT_PRIMARY).placeholderColor(ThemeColors.TEXT_HINT)
                .backgroundColor(ThemeColors.BG_CANVAS).border({ width: 1, color: ThemeColors.BORDER_SUBTLE }).borderRadius(8)
                .layoutWeight(1)
                .onChange((v: string) => { this.manualFingerprint = v; })
            }
            .width('100%')
          }
        }

        Button('校验并预览')
          .width('100%').height(40).fontSize(13).fontWeight(600)
          .fontColor(ThemeColors.TEXT_PRIMARY).backgroundColor(ThemeColors.BUTTON_BLUE).borderRadius(10)
          .onClick(() => { this.runLocalPreview(); })
      }

      if (this.importFeedback.length > 0) {
        Text(this.importFeedback)
          .fontSize(12)
          .fontColor(this.importFeedbackError ? ThemeColors.ERROR_RED : ThemeColors.SUCCESS_GREEN)
          .width('100%')
      }

      if (this.previewResult !== null && this.previewResult.valid) {
        Column({ space: 6 }) {
          Text(`导入预览（待保存 ${this.previewResult.candidates.length} 条，去重 ${this.previewResult.duplicateCount} 条，跳过无效 ${this.previewResult.invalidCount} 条）`)
            .fontSize(11)
            .fontColor(ThemeColors.GLOW_BLUE)
            .width('100%')

          ForEach(this.previewResult.candidates.slice(0, 6), (cand: ParsedProfileCandidate) => {
            Row() {
              Text(cand.displayName)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(ThemeColors.TEXT_PRIMARY)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(`${cand.profile.protocol.toUpperCase()} · ${cand.maskedServer}:${cand.profile.serverPort}`)
                .fontSize(11)
                .fontColor(ThemeColors.TEXT_MUTED)
            }
            .width('100%')
            .padding({ top: 4, bottom: 4 })
          }, (cand: ParsedProfileCandidate) => cand.dedupHash)

          if (this.previewResult.candidates.length > 6) {
            Text(`… 以及其余 ${this.previewResult.candidates.length - 6} 条已通过校验的节点`)
              .fontSize(11)
              .fontColor(ThemeColors.TEXT_HINT)
              .width('100%')
          }

          Button(`确认安全保存（${this.previewResult.candidates.length} 条）`)
            .width('100%')
            .height(42)
            .fontSize(14)
            .fontWeight(600)
            .fontColor(ThemeColors.TEXT_PRIMARY)
            .backgroundColor(ThemeColors.SUCCESS_GREEN)
            .borderRadius(10)
            .margin({ top: 4 })
            .onClick(() => {
              this.confirmSavePreview();
            })
        }
        .width('100%')
        .padding(12)
        .backgroundColor(ThemeColors.BG_CANVAS)
        .border({ width: 1, color: ThemeColors.PRIMARY_BLUE })
        .borderRadius(10)
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(ThemeColors.BG_CARD)
    .border({ width: 1, color: ThemeColors.PRIMARY_BLUE })
    .borderRadius(14)
  }

  @Builder
  private buildModePill(label: string, mode: ImportSourceKind | 'auto') {
    Text(label)
      .fontSize(11)
      .fontWeight(this.importMode === mode ? 600 : FontWeight.Normal)
      .fontColor(this.importMode === mode ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_MUTED)
      .textAlign(TextAlign.Center)
      .padding({ top: 7, bottom: 7 })
      .backgroundColor(this.importMode === mode ? ThemeColors.BUTTON_BLUE : ThemeColors.BG_ELEVATED)
      .borderRadius(8)
      .layoutWeight(1)
      .onClick(() => {
        this.importMode = mode;
        this.previewResult = null;
        this.importFeedback = '';
      })
  }

  @Builder
  private buildProtoPill(label: string, proto: AuthorizedProxyProtocol) {
    Text(label)
      .fontSize(11)
      .fontColor(this.manualProtocol === proto ? ThemeColors.TEXT_PRIMARY : ThemeColors.TEXT_MUTED)
      .textAlign(TextAlign.Center)
      .padding({ top: 6, bottom: 6 })
      .backgroundColor(this.manualProtocol === proto ? ThemeColors.ACTIVE_BLUE_BG : ThemeColors.BG_ELEVATED)
      .border({ width: 1, color: this.manualProtocol === proto ? ThemeColors.PRIMARY_BLUE : ThemeColors.BORDER_SUBTLE })
      .borderRadius(8)
      .layoutWeight(1)
      .onClick(() => {
        this.manualProtocol = proto;
      })
  }

  build() {
    Column() {
      // Top Header
      Row() {
        Text('连接配置')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Button('+')
          .width(36)
          .height(36)
          .fontSize(22)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .backgroundColor(this.showImportModal ? ThemeColors.BUTTON_BLUE : ThemeColors.BG_ELEVATED)
          .borderRadius(18)
          .onClick(() => {
            this.onToggleImportModal(!this.showImportModal);
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 14, bottom: 10 })

      // Search & Sort Bar
      Row({ space: 10 }) {
        TextInput({ placeholder: '搜索已授权的连接配置', text: this.searchQuery })
          .height(40)
          .fontSize(13)
          .fontColor(ThemeColors.TEXT_PRIMARY)
          .placeholderColor(ThemeColors.TEXT_HINT)
          .backgroundColor(ThemeColors.BG_ELEVATED)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(12)
          .layoutWeight(1)
          .onChange((val: string) => {
            this.onSearchChange(val);
          })

        Button(this.sortModeLabel())
          .height(40)
          .fontSize(12)
          .fontColor(ThemeColors.TEXT_SECONDARY)
          .backgroundColor(ThemeColors.BG_ELEVATED)
          .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
          .borderRadius(12)
          .onClick(() => {
            this.onCycleSortMode();
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          if (this.statusBannerText.length > 0) {
            Text(this.statusBannerText)
              .fontSize(12)
              .fontColor(this.statusBannerIsError ? ThemeColors.ERROR_RED : ThemeColors.SUCCESS_GREEN)
              .width('100%')
              .padding(10)
              .backgroundColor(this.statusBannerIsError ? ThemeColors.ERROR_BG : ThemeColors.SUCCESS_BG)
              .borderRadius(10)
          }

          if (this.showImportModal) {
            this.buildImportPanel()
          }

          // Saved HTTPS Subscriptions Section
          if (this.subscriptions.length > 0) {
            Column({ space: 8 }) {
              Text('已保存订阅来源')
                .fontSize(12)
                .fontWeight(600)
                .fontColor(ThemeColors.TEXT_MUTED)
                .width('100%')

              ForEach(this.subscriptions, (sub: StoredSubscriptionMeta) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(sub.name)
                      .fontSize(13)
                      .fontWeight(600)
                      .fontColor(ThemeColors.TEXT_PRIMARY)
                    Text(`${sub.maskedHost} · ${sub.nodeCount} 节点 · ${ClientFormatters.formatDateTimeShort(sub.lastUpdatedAtMs)}`)
                      .fontSize(11)
                      .fontColor(ThemeColors.TEXT_HINT)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (sub.hasSavedUrlInVault) {
                    Button('更新')
                      .height(30)
                      .fontSize(11)
                      .fontColor(ThemeColors.GLOW_BLUE)
                      .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
                      .borderRadius(8)
                      .enabled(!this.isFetchingSubscription)
                      .onClick(() => {
                        this.onRefreshSubscription(sub.sourceId);
                      })
                  }

                  Button('删除')
                    .height(30)
                    .fontSize(11)
                    .fontColor(ThemeColors.ERROR_RED)
                    .backgroundColor(ThemeColors.ERROR_BG)
                    .borderRadius(8)
                    .onClick(() => {
                      this.onDeleteSubscription(sub.sourceId);
                    })
                }
                .width('100%')
                .padding(10)
                .backgroundColor(ThemeColors.BG_CARD)
                .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
                .borderRadius(12)
              }, (sub: StoredSubscriptionMeta) => sub.sourceId)
            }
            .width('100%')
          }

          // Empty State vs Profile Radio Cards
          if (this.profiles.length === 0) {
            Column({ space: 8 }) {
              Text(this.searchQuery.trim().length > 0 ? '未找到匹配的连接配置' : '暂无已保存的连接配置')
                .fontSize(15)
                .fontWeight(600)
                .fontColor(ThemeColors.TEXT_PRIMARY)
              Text(this.searchQuery.trim().length > 0
                ? '请尝试更换搜索关键词。'
                : '点击下方“+ 添加连接配置”导入您的 VLESS REALITY、离线订阅正文或 HTTPS 订阅。')
                .fontSize(12)
                .fontColor(ThemeColors.TEXT_MUTED)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(24)
            .backgroundColor(ThemeColors.BG_CARD)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.profiles, (item: StoredProfileMeta) => {
              Column({ space: 8 }) {
                Row({ space: 10 }) {
                  // Left badge icon
                  Text(item.hasReality ? 'R' : item.protocol.substring(0, 1).toUpperCase())
                    .width(34)
                    .height(34)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(item.profileId === this.selectedProfileId ? ThemeColors.TEXT_PRIMARY : ThemeColors.GLOW_BLUE)
                    .textAlign(TextAlign.Center)
                    .backgroundColor(item.profileId === this.selectedProfileId ? ThemeColors.BUTTON_BLUE : ThemeColors.BG_ELEVATED)
                    .borderRadius(10)

                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(item.name)
                        .fontSize(14)
                        .fontWeight(600)
                        .fontColor(ThemeColors.TEXT_PRIMARY)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .constraintSize({ maxWidth: '66%' })
                      Text(item.regionTag)
                        .fontSize(10)
                        .fontColor(ThemeColors.GLOW_BLUE)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor(ThemeColors.ACTIVE_BLUE_BG)
                        .borderRadius(6)
                    }
                    Text(`已授权 ${item.maskedServer}:${item.serverPort} · ${item.protocol.toUpperCase()}${item.hasReality ? ' REALITY' : ''}`)
                      .fontSize(11)
                      .fontColor(ThemeColors.TEXT_MUTED)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Column({ space: 4 }) {
                    Text(item.lastVerifiedLatencyMs > 0 ? `${item.lastVerifiedLatencyMs} ms` : '未测速')
                      .fontSize(11)
                      .fontColor(item.lastVerifiedLatencyMs > 0 ? ThemeColors.SUCCESS_GREEN : ThemeColors.TEXT_HINT)
                    Text(item.profileId === this.selectedProfileId ? '●' : '○')
                      .fontSize(18)
                      .fontColor(item.profileId === this.selectedProfileId ? ThemeColors.PRIMARY_BLUE : ThemeColors.TEXT_HINT)
                  }
                  .alignItems(HorizontalAlign.End)
                }
                .width('100%')
                .enabled(!this.isSwitchingProfile)
                .onClick(() => {
                  this.onSelectProfile(item.profileId);
                })

                // Inline rename editor OR compact action row
                if (this.renamingId === item.profileId) {
                  Row({ space: 8 }) {
                    TextInput({ placeholder: '输入新配置名称', text: this.renameDraft })
                      .height(34)
                      .fontSize(12)
                      .fontColor(ThemeColors.TEXT_PRIMARY)
                      .backgroundColor(ThemeColors.BG_CANVAS)
                      .border({ width: 1, color: ThemeColors.PRIMARY_BLUE })
                      .borderRadius(8)
                      .layoutWeight(1)
                      .onChange((v: string) => {
                        this.renameDraft = v;
                      })
                    Button('保存')
                      .height(34).fontSize(11).fontColor(ThemeColors.TEXT_PRIMARY)
                      .backgroundColor(ThemeColors.BUTTON_BLUE).borderRadius(8)
                      .onClick(() => {
                        this.onRenameProfile(item.profileId, this.renameDraft);
                        this.renamingId = '';
                      })
                    Button('取消')
                      .height(34).fontSize(11).fontColor(ThemeColors.TEXT_MUTED)
                      .backgroundColor(ThemeColors.BG_ELEVATED).borderRadius(8)
                      .onClick(() => {
                        this.renamingId = '';
                      })
                  }
                  .width('100%')
                } else if (this.confirmDeleteId === item.profileId) {
                  Row({ space: 8 }) {
                    Text('确认删除此配置及加密凭据？')
                      .fontSize(11).fontColor(ThemeColors.ERROR_RED).layoutWeight(1)
                    Button('确认删除')
                      .height(30).fontSize(11).fontColor(ThemeColors.TEXT_PRIMARY)
                      .backgroundColor(ThemeColors.ERROR_RED).borderRadius(8)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                        this.onDeleteProfile(item.profileId);
                      })
                    Button('取消')
                      .height(30).fontSize(11).fontColor(ThemeColors.TEXT_MUTED)
                      .backgroundColor(ThemeColors.BG_ELEVATED).borderRadius(8)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                      })
                  }
                  .width('100%')
                } else {
                  Row({ space: 12 }) {
                    Text('重命名')
                      .fontSize(11)
                      .fontColor(ThemeColors.TEXT_MUTED)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                        this.renamingId = item.profileId;
                        this.renameDraft = item.name;
                      })
                    Text('删除')
                      .fontSize(11)
                      .fontColor(ThemeColors.ERROR_RED)
                      .onClick(() => {
                        this.renamingId = '';
                        this.confirmDeleteId = item.profileId;
                      })
                  }
                  .width('100%')
                  .justifyContent(FlexAlign.End)
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(item.profileId === this.selectedProfileId ? ThemeColors.ACTIVE_BLUE_BG : ThemeColors.BG_CARD)
              .border({
                width: 1,
                color: item.profileId === this.selectedProfileId ? ThemeColors.PRIMARY_BLUE : ThemeColors.BORDER_SUBTLE
              })
              .borderRadius(14)
            }, (item: StoredProfileMeta) => `${item.profileId}_${item.updatedAtMs}_${item.profileId === this.selectedProfileId}`)
          }

          // Bottom Primary Add Button matching design
          Button('+ 添加连接配置')
            .width('100%')
            .height(46)
            .fontSize(14)
            .fontWeight(600)
            .fontColor(ThemeColors.GLOW_BLUE)
            .backgroundColor(ThemeColors.BG_ELEVATED)
            .border({ width: 1, color: ThemeColors.BORDER_SUBTLE })
            .borderRadius(14)
            .onClick(() => {
              this.onToggleImportModal(true);
            })
        }
        .width('100%')
        .padding({ left: 18, right: 18, bottom: 20 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeColors.BG_CANVAS)
  }
}
