import type { AppThemeMode } from '../core/AppSettingsStore';
import { ProfileConfigManager } from '../core/ProfileConfigManager';
import type { AuthorizedOutboundProfile, AuthorizedProxyProtocol, RealityProfile } from '../core/ProfileConfigManager';
import { ProfileImportParser } from '../core/ProfileImportParser';
import type {
  ImportSourceKind,
  ParsedProfileCandidate,
  ProfileImportPreview,
  UniversalInputKind
} from '../core/ProfileImportParser';
import type { ProfileSortMode, StoredProfileMeta, StoredSubscriptionMeta } from '../core/ProfileStore';
import { ClientFormatters, ThemeColors } from './ThemeTokens';
import type { ThemePalette } from './ThemeTokens';

@Component
export struct ProfilesTabView {
  @Prop themeMode: AppThemeMode = 'dark';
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

  // Single-Input Universal Auto-Import State (NO upfront category/protocol/type selector!)
  @State private universalInput: string = '';
  @State private subNameInput: string = '';
  @State private saveSubUrlInVault: boolean = true;
  @State private pendingHttpsUrl: string = '';
  @State private resolvedSaveKind: ImportSourceKind = 'single_uri';
  @State private previewResult: ProfileImportPreview | null = null;
  @State private importFeedback: string = '';
  @State private importFeedbackError: boolean = false;

  // Collapsed Advanced Fallback: Manual single-node form
  @State private showAdvancedManualFallback: boolean = false;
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

  private palette(): ThemePalette {
    return ThemeColors.getPalette(this.themeMode);
  }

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
    this.universalInput = '';
    this.subNameInput = '';
    this.pendingHttpsUrl = '';
    this.resolvedSaveKind = 'single_uri';
    this.previewResult = null;
    this.importFeedback = '';
    this.importFeedbackError = false;
    this.showAdvancedManualFallback = false;
    this.manualName = '';
    this.manualServer = '';
    this.manualPort = '443';
    this.manualCredential = '';
    this.manualSni = '';
    this.manualPublicKey = '';
    this.manualShortId = '';
  }

  private currentDetectedKind(): UniversalInputKind {
    return ProfileImportParser.classifyUniversalInput(this.universalInput);
  }

  private detectedKindHintLabel(): string {
    const kind: UniversalInputKind = this.currentDetectedKind();
    switch (kind) {
      case 'https_subscription':
        return '已识别：HTTPS 订阅地址（仅点击下方“读取订阅并预览”后单次拉取，不跟随跳转）';
      case 'http_rejected':
        return '安全拦截：拒绝明文 HTTP 链接，请使用加密 HTTPS 订阅地址';
      case 'single_uri':
        return '已识别：单条节点链接（支持 VLESS REALITY / VLESS TLS / Trojan / SS / Hysteria2）';
      case 'base64_subscription':
        return '已识别：Base64 编码订阅正文（纯本地解码校验，不发起网络请求）';
      case 'plaintext_subscription':
        return '已识别：明文多节点订阅正文（纯本地校验并自动去重）';
      case 'mixed_multiline':
        return '已识别：混合多行内容（将逐行识别协议、展开内嵌 Base64、校验并去重）';
      default:
        return '无需先选类型：直接粘贴单节点、混合多行、明文/Base64 订阅正文或 HTTPS 订阅地址';
    }
  }

  private runUniversalPreview(): void {
    const preview: ProfileImportPreview = ProfileImportParser.parseUniversalInput(
      this.universalInput,
      this.buildExistingHashSet()
    );

    if (preview.requiresExplicitFetch && preview.normalizedHttpsUrl !== undefined && preview.normalizedHttpsUrl.length > 0) {
      this.resolvedSaveKind = 'https_subscription';
      this.pendingHttpsUrl = preview.normalizedHttpsUrl;
      this.triggerHttpsSubscriptionPreview(preview.normalizedHttpsUrl, preview.maskedSubscriptionHost ?? '');
      return;
    }

    this.resolvedSaveKind = preview.sourceKind;
    this.pendingHttpsUrl = '';
    this.previewResult = preview;
    if (preview.valid) {
      const b64Note: string = preview.decodedFromBase64 ? '（已自动 Base64 解码）' : '';
      const skipNote: string = preview.invalidCount > 0 ? `，失败/跳过 ${preview.invalidCount} 条` : '';
      const dupNote: string = preview.duplicateCount > 0 ? `，去重 ${preview.duplicateCount} 条` : '';
      this.importFeedback = `自动识别成功：有效 ${preview.candidates.length} 条${dupNote}${skipNote}${b64Note}`;
      this.importFeedbackError = false;
    } else {
      this.importFeedback = preview.errors.length > 0 ? preview.errors.join('；') : '未识别到可保存的有效节点。';
      this.importFeedbackError = true;
    }
  }

  private triggerHttpsSubscriptionPreview(normalizedUrl: string, maskedHost: string): void {
    this.importFeedback = `正在单次读取 ${maskedHost} 的 HTTPS 订阅（不跟随跳转）…`;
    this.importFeedbackError = false;
    this.previewResult = null;
    this.onFetchAndPreviewSubscription(
      normalizedUrl,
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
          this.importFeedback = `读取并解析成功：有效 ${preview.candidates.length} 条${preview.duplicateCount > 0 ? `，去重 ${preview.duplicateCount} 条` : ''}${preview.invalidCount > 0 ? `，跳过无效 ${preview.invalidCount} 条` : ''}，请确认后保存。`;
          this.importFeedbackError = false;
        } else {
          this.importFeedback = preview.errors.join('；');
          this.importFeedbackError = true;
        }
      }
    );
  }

  private runManualFallbackPreview(): void {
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
      this.previewResult = {
        valid: false,
        sourceKind: 'manual_form',
        decodedFromBase64: false,
        totalLinesScanned: 1,
        candidates: [],
        invalidCount: 1,
        duplicateCount: 0,
        truncatedCount: 0,
        errors: val.errors,
        warnings: [],
        failureReasons: val.errors
      };
      this.importFeedback = val.errors.join('；');
      this.importFeedbackError = true;
      return;
    }
    const cand: ParsedProfileCandidate | null = ProfileImportParser.buildManualCandidate(this.manualName, prof);
    if (cand === null) {
      this.previewResult = null;
      this.importFeedback = '手工节点校验失败，请检查参数。';
      this.importFeedbackError = true;
      return;
    }
    const existing: Set<string> = this.buildExistingHashSet();
    if (existing.has(cand.dedupHash)) {
      this.previewResult = null;
      this.importFeedback = '该节点已存在，已自动去重并保护现有配置。';
      this.importFeedbackError = true;
      return;
    }
    this.resolvedSaveKind = 'manual_form';
    this.pendingHttpsUrl = '';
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
      warnings: [],
      failureReasons: []
    };
    this.importFeedback = '校验通过，请确认预览后保存至平台安全存储。';
    this.importFeedbackError = false;
  }

  private confirmSavePreview(): void {
    if (this.previewResult === null || !this.previewResult.valid || this.previewResult.candidates.length === 0) {
      return;
    }
    let ok: boolean = false;
    if (this.resolvedSaveKind === 'https_subscription' && this.pendingHttpsUrl.length > 0) {
      ok = this.onCommitSubscriptionCandidates(
        this.subNameInput.trim(),
        this.pendingHttpsUrl,
        this.saveSubUrlInVault,
        this.previewResult.candidates
      );
    } else {
      ok = this.onCommitParsedCandidates(this.previewResult.candidates, this.resolvedSaveKind);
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
        Text('统一导入连接配置')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        Button('取消')
          .height(30)
          .fontSize(12)
          .fontColor(this.palette().textMuted)
          .backgroundColor(this.palette().bgElevated)
          .borderRadius(8)
          .onClick(() => {
            this.clearImportForm();
            this.onToggleImportModal(false);
          })
      }
      .width('100%')

      Text('绝不静默读取剪贴板、不自动访问链接、不跟随重定向、不记录凭据；导入失败或取消时绝不影响已保存配置。')
        .fontSize(11)
        .fontColor(this.palette().textMuted)
        .width('100%')

      // Live format detection chip (ZERO upfront type/category/protocol selector!)
      Text(this.detectedKindHintLabel())
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.currentDetectedKind() === 'http_rejected' ? this.palette().errorRed : this.palette().glowBlue)
        .width('100%')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.currentDetectedKind() === 'http_rejected' ? this.palette().errorBg : this.palette().activeBlueBg)
        .borderRadius(8)

      // Single Universal Input Box
      TextArea({
        placeholder: '直接粘贴单节点链接（vless:// / trojan:// / ss:// / hysteria2:// / hy2://）、混合多行文本、明文或 Base64 订阅正文，或 https:// 订阅地址',
        text: this.universalInput
      })
        .height(112)
        .fontSize(12)
        .fontColor(this.palette().textPrimary)
        .placeholderColor(this.palette().textHint)
        .backgroundColor(this.palette().bgInput)
        .border({ width: 1, color: this.palette().borderSubtle })
        .borderRadius(10)
        .width('100%')
        .onChange((val: string) => {
          this.universalInput = val;
          this.previewResult = null;
          this.importFeedback = '';
        })

      // Optional HTTPS metadata controls appear ONLY when user pastes an https:// subscription URL
      if (this.currentDetectedKind() === 'https_subscription') {
        Column({ space: 8 }) {
          TextInput({ placeholder: '订阅名称（可选，例如：主力订阅）', text: this.subNameInput })
            .height(38)
            .fontSize(12)
            .fontColor(this.palette().textPrimary)
            .placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(8)
            .onChange((v: string) => {
              this.subNameInput = v;
            })

          Row() {
            Text('加密保存订阅地址以支持手动更新')
              .fontSize(12)
              .fontColor(this.palette().textSecondary)
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.saveSubUrlInVault })
              .selectedColor(this.palette().primaryBlue)
              .onChange((on: boolean) => {
                this.saveSubUrlInVault = on;
              })
          }
          .width('100%')
        }
        .width('100%')
      }

      // Single explicit trigger button (HTTPS only fetches after user explicitly taps here!)
      Button(
        this.isFetchingSubscription
          ? '正在单次读取订阅…'
          : (this.currentDetectedKind() === 'https_subscription'
            ? '读取订阅并预览'
            : '自动识别并预览')
      )
        .width('100%')
        .height(42)
        .fontSize(13)
        .fontWeight(600)
        .fontColor(this.palette().textOnAccent)
        .backgroundColor(this.palette().buttonBlue)
        .borderRadius(10)
        .enabled(!this.isFetchingSubscription)
        .onClick(() => {
          this.runUniversalPreview();
        })

      if (this.importFeedback.length > 0) {
        Text(this.importFeedback)
          .fontSize(12)
          .fontColor(this.importFeedbackError ? this.palette().errorRed : this.palette().successGreen)
          .width('100%')
      }

      // Preview + Failure Reasons Card (always truthful: valid count, dedup count, invalid count & sanitized reasons)
      if (this.previewResult !== null) {
        Column({ space: 8 }) {
          Text(`识别统计：有效 ${this.previewResult.candidates.length} 条 · 去重 ${this.previewResult.duplicateCount} 条 · 失败/跳过 ${this.previewResult.invalidCount} 条${this.previewResult.decodedFromBase64 ? ' · Base64 已解码' : ''}`)
            .fontSize(11)
            .fontWeight(600)
            .fontColor(this.previewResult.valid ? this.palette().glowBlue : this.palette().errorRed)
            .width('100%')

          if (this.previewResult.failureReasons !== undefined && this.previewResult.failureReasons.length > 0) {
            Column({ space: 4 }) {
              Text('失败/跳过原因（已脱敏）：')
                .fontSize(11)
                .fontWeight(600)
                .fontColor(this.palette().warnAmber)
                .width('100%')
              ForEach(this.previewResult.failureReasons.slice(0, 6), (reason: string, idx: number) => {
                Text(`• ${reason}`)
                  .fontSize(11)
                  .fontColor(this.palette().textSecondary)
                  .width('100%')
              }, (reason: string, idx: number) => `fail_${idx}_${reason}`)
              if (this.previewResult.failureReasons.length > 6) {
                Text(`… 另有 ${this.previewResult.failureReasons.length - 6} 条失败原因已折叠`)
                  .fontSize(10)
                  .fontColor(this.palette().textHint)
                  .width('100%')
              }
            }
            .width('100%')
            .padding(8)
            .backgroundColor(this.palette().warnBg)
            .border({ width: 1, color: this.palette().warnBorder })
            .borderRadius(8)
          }

          if (this.previewResult.valid && this.previewResult.candidates.length > 0) {
            ForEach(this.previewResult.candidates.slice(0, 6), (cand: ParsedProfileCandidate) => {
              Row() {
                Text(cand.displayName)
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.palette().textPrimary)
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${cand.profile.protocol.toUpperCase()} · ${cand.maskedServer}:${cand.profile.serverPort}`)
                  .fontSize(11)
                  .fontColor(this.palette().textMuted)
              }
              .width('100%')
              .padding({ top: 4, bottom: 4 })
            }, (cand: ParsedProfileCandidate) => cand.dedupHash)

            if (this.previewResult.candidates.length > 6) {
              Text(`… 以及其余 ${this.previewResult.candidates.length - 6} 条已通过校验的节点`)
                .fontSize(11)
                .fontColor(this.palette().textHint)
                .width('100%')
            }

            Button(`确认安全保存（${this.previewResult.candidates.length} 条）`)
              .width('100%')
              .height(42)
              .fontSize(14)
              .fontWeight(600)
              .fontColor(this.palette().textOnAccent)
              .backgroundColor(this.palette().successGreen)
              .borderRadius(10)
              .margin({ top: 4 })
              .onClick(() => {
                this.confirmSavePreview();
              })
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor(this.palette().bgElevated)
        .border({
          width: 1,
          color: this.previewResult.valid ? this.palette().primaryBlue : this.palette().errorBorder
        })
        .borderRadius(10)
      }

      // Collapsed Advanced Fallback: Manual single-node entry (hidden by default)
      Divider().color(this.palette().borderSubtle).strokeWidth(1)

      Row() {
        Text('高级回退：手动填写单个节点')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.palette().textMuted)
          .layoutWeight(1)
        Text(this.showAdvancedManualFallback ? '收起 ▴' : '展开 ▾')
          .fontSize(11)
          .fontColor(this.palette().glowBlue)
      }
      .width('100%')
      .padding({ top: 2, bottom: 2 })
      .onClick(() => {
        this.showAdvancedManualFallback = !this.showAdvancedManualFallback;
      })

      if (this.showAdvancedManualFallback) {
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            this.buildProtoPill('VLESS', 'vless')
            this.buildProtoPill('Trojan', 'trojan')
            this.buildProtoPill('HY2', 'hysteria2')
            this.buildProtoPill('SS', 'shadowsocks')
          }
          .width('100%')

          TextInput({ placeholder: '显示名称（例如：新加坡 01）', text: this.manualName })
            .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
            .onChange((v: string) => { this.manualName = v; })

          Row({ space: 8 }) {
            TextInput({ placeholder: '服务器域名或 IP', text: this.manualServer })
              .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
              .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
              .layoutWeight(3)
              .onChange((v: string) => { this.manualServer = v; })
            TextInput({ placeholder: '端口', text: this.manualPort })
              .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
              .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
              .layoutWeight(1)
              .onChange((v: string) => { this.manualPort = v; })
          }
          .width('100%')

          TextInput({ placeholder: this.manualProtocol === 'vless' ? 'UUID' : '密码 / 凭据', text: this.manualCredential })
            .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None)
            .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
            .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
            .onChange((v: string) => { this.manualCredential = v; })

          if (this.manualProtocol !== 'shadowsocks') {
            TextInput({ placeholder: 'SNI 域名', text: this.manualSni })
              .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
              .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
              .onChange((v: string) => { this.manualSni = v; })
          }

          if (this.manualProtocol === 'vless') {
            Row() {
              Text('启用 REALITY')
                .fontSize(12).fontColor(this.palette().textSecondary).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.manualRealityEnabled })
                .selectedColor(this.palette().primaryBlue)
                .onChange((on: boolean) => { this.manualRealityEnabled = on; })
            }
            .width('100%')

            if (this.manualRealityEnabled) {
              TextInput({ placeholder: 'REALITY 公钥 (43 位 Base64URL)', text: this.manualPublicKey })
                .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
                .onChange((v: string) => { this.manualPublicKey = v; })
              Row({ space: 8 }) {
                TextInput({ placeholder: 'Short ID (十六进制)', text: this.manualShortId })
                  .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                  .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
                  .layoutWeight(1)
                  .onChange((v: string) => { this.manualShortId = v; })
                TextInput({ placeholder: 'uTLS 指纹', text: this.manualFingerprint })
                  .height(38).fontSize(12).fontColor(this.palette().textPrimary).placeholderColor(this.palette().textHint)
                  .backgroundColor(this.palette().bgInput).border({ width: 1, color: this.palette().borderSubtle }).borderRadius(8)
                  .layoutWeight(1)
                  .onChange((v: string) => { this.manualFingerprint = v; })
              }
              .width('100%')
            }
          }

          Button('校验手动节点并预览')
            .width('100%').height(38).fontSize(12).fontWeight(600)
            .fontColor(this.palette().glowBlue).backgroundColor(this.palette().activeBlueBg)
            .border({ width: 1, color: this.palette().primaryBlue }).borderRadius(8)
            .onClick(() => { this.runManualFallbackPreview(); })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.palette().bgCard)
    .border({ width: 1, color: this.palette().primaryBlue })
    .borderRadius(14)
  }

  @Builder
  private buildProtoPill(label: string, proto: AuthorizedProxyProtocol) {
    Text(label)
      .fontSize(11)
      .fontColor(this.manualProtocol === proto ? this.palette().glowBlue : this.palette().textMuted)
      .textAlign(TextAlign.Center)
      .padding({ top: 6, bottom: 6 })
      .backgroundColor(this.manualProtocol === proto ? this.palette().activeBlueBg : this.palette().bgElevated)
      .border({ width: 1, color: this.manualProtocol === proto ? this.palette().primaryBlue : this.palette().borderSubtle })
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
          .fontColor(this.palette().textPrimary)
          .layoutWeight(1)
        Button('+')
          .width(36)
          .height(36)
          .fontSize(22)
          .fontColor(this.showImportModal ? this.palette().textOnAccent : this.palette().textPrimary)
          .backgroundColor(this.showImportModal ? this.palette().buttonBlue : this.palette().bgElevated)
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
          .fontColor(this.palette().textPrimary)
          .placeholderColor(this.palette().textHint)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
          .borderRadius(12)
          .layoutWeight(1)
          .onChange((val: string) => {
            this.onSearchChange(val);
          })

        Button(this.sortModeLabel())
          .height(40)
          .fontSize(12)
          .fontColor(this.palette().textSecondary)
          .backgroundColor(this.palette().bgCard)
          .border({ width: 1, color: this.palette().borderSubtle })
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
              .fontColor(this.statusBannerIsError ? this.palette().errorRed : this.palette().successGreen)
              .width('100%')
              .padding(10)
              .backgroundColor(this.statusBannerIsError ? this.palette().errorBg : this.palette().successBg)
              .border({ width: 1, color: this.statusBannerIsError ? this.palette().errorBorder : this.palette().successGreen })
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
                .fontColor(this.palette().textMuted)
                .width('100%')

              ForEach(this.subscriptions, (sub: StoredSubscriptionMeta) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(sub.name)
                      .fontSize(13)
                      .fontWeight(600)
                      .fontColor(this.palette().textPrimary)
                    Text(`${sub.maskedHost} · ${sub.nodeCount} 节点 · ${ClientFormatters.formatDateTimeShort(sub.lastUpdatedAtMs)}`)
                      .fontSize(11)
                      .fontColor(this.palette().textHint)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (sub.hasSavedUrlInVault) {
                    Button('更新')
                      .height(30)
                      .fontSize(11)
                      .fontColor(this.palette().glowBlue)
                      .backgroundColor(this.palette().activeBlueBg)
                      .borderRadius(8)
                      .enabled(!this.isFetchingSubscription)
                      .onClick(() => {
                        this.onRefreshSubscription(sub.sourceId);
                      })
                  }

                  Button('删除')
                    .height(30)
                    .fontSize(11)
                    .fontColor(this.palette().errorRed)
                    .backgroundColor(this.palette().errorBg)
                    .borderRadius(8)
                    .onClick(() => {
                      this.onDeleteSubscription(sub.sourceId);
                    })
                }
                .width('100%')
                .padding(10)
                .backgroundColor(this.palette().bgCard)
                .border({ width: 1, color: this.palette().borderSubtle })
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
                .fontColor(this.palette().textPrimary)
              Text(this.searchQuery.trim().length > 0
                ? '请尝试更换搜索关键词。'
                : '点击下方“+ 添加连接配置”，直接粘贴单节点、混合多行、订阅正文或 HTTPS 订阅地址。')
                .fontSize(12)
                .fontColor(this.palette().textMuted)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(24)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
            .borderRadius(14)
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.profiles, (item: StoredProfileMeta) => {
              Column({ space: 8 }) {
                Row({ space: 10 }) {
                  // Left protocol badge
                  Text(item.hasReality ? 'R' : item.protocol.substring(0, 1).toUpperCase())
                    .width(34)
                    .height(34)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(item.profileId === this.selectedProfileId ? this.palette().textOnAccent : this.palette().glowBlue)
                    .textAlign(TextAlign.Center)
                    .backgroundColor(item.profileId === this.selectedProfileId ? this.palette().buttonBlue : this.palette().bgElevated)
                    .borderRadius(10)

                  Column({ space: 4 }) {
                    Row({ space: 6 }) {
                      Text(item.name)
                        .fontSize(14)
                        .fontWeight(600)
                        .fontColor(this.palette().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .constraintSize({ maxWidth: '66%' })
                      Text(item.regionTag)
                        .fontSize(10)
                        .fontColor(this.palette().glowBlue)
                        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                        .backgroundColor(this.palette().activeBlueBg)
                        .borderRadius(6)
                    }
                    Text(`已授权 ${item.maskedServer}:${item.serverPort} · ${item.protocol.toUpperCase()}${item.hasReality ? ' REALITY' : ''}`)
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Column({ space: 4 }) {
                    Text(item.lastVerifiedLatencyMs > 0 ? `${item.lastVerifiedLatencyMs} ms` : '未测速')
                      .fontSize(11)
                      .fontColor(item.lastVerifiedLatencyMs > 0 ? this.palette().successGreen : this.palette().textHint)
                    Text(item.profileId === this.selectedProfileId ? '●' : '○')
                      .fontSize(18)
                      .fontColor(item.profileId === this.selectedProfileId ? this.palette().primaryBlue : this.palette().textHint)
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
                      .fontColor(this.palette().textPrimary)
                      .backgroundColor(this.palette().bgInput)
                      .border({ width: 1, color: this.palette().primaryBlue })
                      .borderRadius(8)
                      .layoutWeight(1)
                      .onChange((v: string) => {
                        this.renameDraft = v;
                      })
                    Button('保存')
                      .height(34).fontSize(11).fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().buttonBlue).borderRadius(8)
                      .onClick(() => {
                        this.onRenameProfile(item.profileId, this.renameDraft);
                        this.renamingId = '';
                      })
                    Button('取消')
                      .height(34).fontSize(11).fontColor(this.palette().textMuted)
                      .backgroundColor(this.palette().bgElevated).borderRadius(8)
                      .onClick(() => {
                        this.renamingId = '';
                      })
                  }
                  .width('100%')
                } else if (this.confirmDeleteId === item.profileId) {
                  Row({ space: 8 }) {
                    Text('确认删除此配置及加密凭据？')
                      .fontSize(11).fontColor(this.palette().errorRed).layoutWeight(1)
                    Button('确认删除')
                      .height(30).fontSize(11).fontColor(this.palette().textOnAccent)
                      .backgroundColor(this.palette().errorRed).borderRadius(8)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                        this.onDeleteProfile(item.profileId);
                      })
                    Button('取消')
                      .height(30).fontSize(11).fontColor(this.palette().textMuted)
                      .backgroundColor(this.palette().bgElevated).borderRadius(8)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                      })
                  }
                  .width('100%')
                } else {
                  Row({ space: 12 }) {
                    Text('重命名')
                      .fontSize(11)
                      .fontColor(this.palette().textMuted)
                      .onClick(() => {
                        this.confirmDeleteId = '';
                        this.renamingId = item.profileId;
                        this.renameDraft = item.name;
                      })
                    Text('删除')
                      .fontSize(11)
                      .fontColor(this.palette().errorRed)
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
              .backgroundColor(item.profileId === this.selectedProfileId ? this.palette().activeBlueBg : this.palette().bgCard)
              .border({
                width: 1,
                color: item.profileId === this.selectedProfileId ? this.palette().primaryBlue : this.palette().borderSubtle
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
            .fontColor(this.palette().glowBlue)
            .backgroundColor(this.palette().bgCard)
            .border({ width: 1, color: this.palette().borderSubtle })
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
    .backgroundColor(this.palette().bgCanvas)
  }
}
