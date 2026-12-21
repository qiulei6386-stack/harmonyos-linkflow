import type { JsonStorageBackend } from './FileStorageBackend';
import { SmartRoutingRules } from './SmartRoutingRules';
import type { ServiceGroupDefinition, ServiceGroupsDocument, ServiceRuleItem } from './SmartRoutingRules';

// Rules broader than these would send (almost) everything direct or through one service rule.
const RULE_PACK_MIN_IPV4_PREFIX: number = 8;
const RULE_PACK_MIN_IPV6_PREFIX: number = 16;
const BROAD_SUFFIXES: Array<string> = [
  'com', 'net', 'org', 'info', 'biz', 'io', 'co', 'app', 'dev', 'me', 'xyz', 'top', 'cc', 'tv', 'ai',
  'us', 'uk', 'jp', 'kr', 'hk', 'tw', 'sg', 'de', 'fr', 'ru', 'edu', 'gov', 'mil', 'int', 'arpa',
  'local', 'localhost', 'lan', 'home', 'internal', 'onion'
];
const DOMAIN_RE: RegExp = /^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$/;

export interface RuleImportIssue {
  errorCode: 'ERR_PACK_CONTENT' | 'ERR_PACK_TOO_MANY_RULES';
  detailCode: string;
}

export interface RulePackUpstreamMeta {
  name: string;
  repository: string;
  commitSha: string;
  license: string;
  usage: string;
}

export interface RulePackFileEntry {
  name: string;
  sizeBytes: number;
  sha256: string;
}

export interface RulePackStats {
  cnDomainSuffixCount: number;
  cnDomainFullCount: number;
  cnIpv4CidrCount: number;
  cnIpv6CidrCount: number;
  serviceGroupCount: number;
  serviceItemCount: number;
}

export interface RulePackManifest {
  schemaVersion: number;
  packVersion: string;
  builtAtUtc: string;
  singBoxRuleSetVersion: number;
  upstreams: Array<RulePackUpstreamMeta>;
  stats: RulePackStats;
  files: Array<RulePackFileEntry>;
}

export interface RulePackBundleInput {
  manifestJson: string;
  cnDomainsJson: string;
  cnIpJson: string;
  serviceGroupsJson: string;
}

export interface RulePackStatus {
  ready: boolean;
  source: 'active_sandbox' | 'bundled_offline' | 'builtin_fallback';
  activeVersion: string;
  backupVersion: string;
  hasRollbackBackup: boolean;
  verifiedSha256: boolean;
  activeDirPath: string;
  stats: RulePackStats;
  upstreams: Array<RulePackUpstreamMeta>;
  lastOperationNote: string;
}

export interface RulePackOpResult {
  ok: boolean;
  rolledBack: boolean;
  activeVersion: string;
  errorCode: string;
  message: string;
}

export interface Sha256Hasher {
  sha256Hex(contentUtf8: string): string;
}

export interface PlainRuleEntry {
  type?: string;
  invert?: boolean;
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  ip_cidr?: Array<string>;
}

export interface PlainRuleSetDoc {
  version?: number;
  rules?: Array<PlainRuleEntry>;
}

interface RulePackPointerDoc {
  schemaVersion: number;
  nextGen: number;
  activeGen: number;
  backupGen: number;
  activeSource: 'active_sandbox' | 'bundled_offline';
}

interface RulePackSlotKeys {
  manifestKey: string;
  cnDomainsKey: string;
  cnIpKey: string;
  servicesKey: string;
}

interface ParsedRulePackSnapshot {
  manifest: RulePackManifest;
  services: ServiceGroupsDocument;
  cnFull: Array<string>;
  cnSuffixes: Array<string>;
  cnCidrs: Array<string>;
}

const POINTER_KEY: string = 'rules_pack_pointer_v1.json';

const LEGACY_ACTIVE_MANIFEST_KEY: string = 'rules_active_manifest.json';
const LEGACY_ACTIVE_CN_DOMAINS_KEY: string = 'rules_active_cn_domains.json';
const LEGACY_ACTIVE_CN_IP_KEY: string = 'rules_active_cn_ip.json';
const LEGACY_ACTIVE_SERVICES_KEY: string = 'rules_active_service_groups.json';

const LEGACY_BACKUP_MANIFEST_KEY: string = 'rules_backup_manifest.json';
const LEGACY_BACKUP_CN_DOMAINS_KEY: string = 'rules_backup_cn_domains.json';
const LEGACY_BACKUP_CN_IP_KEY: string = 'rules_backup_cn_ip.json';
const LEGACY_BACKUP_SERVICES_KEY: string = 'rules_backup_service_groups.json';

/**
 * Offline-first, SHA-256-verified, rollback-capable versioned routing rule-pack manager.
 *
 * Atomic persistence model:
 * - Every published version lives in its own immutable generation slot (`rules_v<gen>_*.json`).
 * - A single atomic pointer file (`rules_pack_pointer_v1.json`) selects `activeGen` and `backupGen`.
 * - Staging writes all 4 files to a fresh generation and re-reads + re-verifies SHA-256 from storage
 *   BEFORE publishing the pointer. Any staging, backup, verify, or pointer failure leaves the active
 *   generation and backup generation 100% consistent on disk and in memory (zero mixed-version state).
 * - Running connections reference immutable versioned paths (`rules_v<gen>_cn_domains.json` /
 *   `rules_v<gen>_cn_ip.json`), so updating or rolling back rules never mutates files in use.
 * - Zero background polling or periodic timers; updates occur ONLY on explicit user invocation.
 */
export class RulePackManager {
  public static readonly RULE_PACK_MAX_DOMAIN_RULES: number = 60000;
  public static readonly RULE_PACK_MAX_CIDR_RULES: number = 40000;
  public static readonly RULE_PACK_MAX_SERVICE_GROUPS: number = 64;
  public static readonly RULE_PACK_MAX_SERVICES: number = 2000;
  public static readonly RULE_PACK_MAX_SERVICE_RULES: number = 20000;

  private readonly storage: JsonStorageBackend;
  private readonly hasher: Sha256Hasher;
  private readonly activeDirPath: string;
  private bundledBaseline: RulePackBundleInput | null = null;
  private cachedManifest: RulePackManifest | null = null;
  private cachedServices: ServiceGroupsDocument = SmartRoutingRules.createBuiltinServiceGroups();
  private cachedCnFull: Array<string> = [];
  private cachedCnSuffixes: Array<string> = [];
  private cachedCnCidrs: Array<string> = [];
  private source: 'active_sandbox' | 'bundled_offline' | 'builtin_fallback' = 'builtin_fallback';
  private verifiedSha256: boolean = false;
  private lastNote: string = '使用内置离线兜底规则基线';
  private activeGen: number = 0;
  private backupGen: number = 0;
  private nextGen: number = 1;
  private readonly pinnedSessionGens: Set<number> = new Set<number>();

  public constructor(
    storage: JsonStorageBackend,
    hasher: Sha256Hasher,
    activeDirPath: string = '',
    bundledBaseline: RulePackBundleInput | null = null
  ) {
    this.storage = storage;
    this.hasher = hasher;
    this.activeDirPath = activeDirPath;
    this.bundledBaseline = bundledBaseline;
    this.initialize();
  }

  /**
   * Compares version strings such as "2026.12.18-r3" vs "2026.12.18-r2" deterministically.
   * Returns > 0 if a is newer than b, < 0 if older, 0 if equal.
   */
  public static comparePackVersions(verA: string, verB: string): number {
    const segsA: Array<number> = RulePackManager.extractVersionNumbers(verA);
    const segsB: Array<number> = RulePackManager.extractVersionNumbers(verB);
    const maxLen: number = segsA.length > segsB.length ? segsA.length : segsB.length;
    for (let i = 0; i < maxLen; i++) {
      const a: number = i < segsA.length ? segsA[i] : 0;
      const b: number = i < segsB.length ? segsB[i] : 0;
      if (a !== b) {
        return a > b ? 1 : -1;
      }
    }
    const ta: string = verA.trim();
    const tb: string = verB.trim();
    return ta === tb ? 0 : (ta > tb ? 1 : -1);
  }

  public static buildSlotKeys(gen: number): RulePackSlotKeys {
    return {
      manifestKey: `rules_v${gen}_manifest.json`,
      cnDomainsKey: `rules_v${gen}_cn_domains.json`,
      cnIpKey: `rules_v${gen}_cn_ip.json`,
      servicesKey: `rules_v${gen}_service_groups.json`
    };
  }

  private static extractVersionNumbers(ver: string): Array<number> {
    const out: Array<number> = [];
    const matches: RegExpMatchArray | null = ver.match(/\d+/g);
    if (matches === null) {
      return out;
    }
    for (let i = 0; i < matches.length; i++) {
      const parsed: number = parseInt(matches[i], 10);
      out.push(isNaN(parsed) ? 0 : parsed);
    }
    return out;
  }

  public getActiveSlotGeneration(): number {
    return this.activeGen;
  }

  public getBackupSlotGeneration(): number {
    return this.backupGen;
  }

  public pinGenerationForRunningSession(gen: number = this.activeGen): void {
    if (gen > 0) {
      this.pinnedSessionGens.add(gen);
    }
  }

  public releasePinnedGenerationsExcept(keepGen: number = this.activeGen): void {
    const toRemove: Array<number> = [];
    this.pinnedSessionGens.forEach((g: number) => {
      if (g !== keepGen) {
        toRemove.push(g);
      }
    });
    for (let i = 0; i < toRemove.length; i++) {
      const g: number = toRemove[i];
      this.pinnedSessionGens.delete(g);
      if (g !== this.activeGen && g !== this.backupGen) {
        this.deleteSlot(g);
      }
    }
  }

  public initialize(): void {
    this.resetInMemoryFallback();

    const pointer: RulePackPointerDoc | null = this.readPointer();
    if (pointer !== null) {
      this.nextGen = pointer.nextGen > 0 ? pointer.nextGen : Math.max(pointer.activeGen, pointer.backupGen) + 1;
      const legacyActiveCorrupted: boolean = this.detectCorruptLegacyActiveFiles();
      if (!legacyActiveCorrupted && pointer.activeGen > 0) {
        const activeSnap: ParsedRulePackSnapshot | null = this.readAndParseSlot(pointer.activeGen);
        if (activeSnap !== null) {
          this.applySnapshotInMemory(
            activeSnap,
            pointer.activeGen,
            pointer.backupGen,
            this.nextGen,
            pointer.activeSource,
            `已加载规则包 v${activeSnap.manifest.packVersion}（SHA-256 校验通过）。`
          );
          this.cleanupOrphanStagedSlots(this.nextGen);
          this.tryAutoUpgradeBundledBaseline();
          return;
        }
      }

      // Active slot corrupted or tampered -> auto-recover atomically from verified backupGen!
      if (legacyActiveCorrupted) {
        this.deleteLegacyActiveKeys();
      }
      if (pointer.backupGen > 0) {
        const backupSnap: ParsedRulePackSnapshot | null = this.readAndParseSlot(pointer.backupGen);
        if (backupSnap !== null) {
          const recoveredNextGen: number = Math.max(this.nextGen, pointer.activeGen + 1, pointer.backupGen + 1);
          const recoveredPtr: RulePackPointerDoc = {
            schemaVersion: 1,
            nextGen: recoveredNextGen,
            activeGen: pointer.backupGen,
            backupGen: 0,
            activeSource: 'active_sandbox'
          };
          this.writePointer(recoveredPtr);
          if (pointer.activeGen > 0 && pointer.activeGen !== pointer.backupGen) {
            this.deleteSlot(pointer.activeGen);
          }
          this.applySnapshotInMemory(
            backupSnap,
            pointer.backupGen,
            0,
            recoveredNextGen,
            'active_sandbox',
            '检测到活动规则包损坏，已自动回滚至上一已校验版本。'
          );
          return;
        }
      }
    }

    // Legacy flat-file upgrade path (devices upgrading from pre-slot rules_active_* / rules_backup_*)
    const legacyActiveBundle: RulePackBundleInput | null = this.readLegacyActiveBundle();
    const legacyBackupBundle: RulePackBundleInput | null = this.readLegacyBackupBundle();
    if (legacyActiveBundle !== null && this.validateBundle(legacyActiveBundle).ok) {
      let migratedBackupGen: number = 0;
      if (legacyBackupBundle !== null && this.validateBundle(legacyBackupBundle).ok) {
        const bGen: number = this.nextGen;
        if (this.stageAndVerifySlot(bGen, legacyBackupBundle) !== null) {
          migratedBackupGen = bGen;
          this.nextGen = bGen + 1;
        }
      }
      const aGen: number = this.nextGen;
      const migratedSnap: ParsedRulePackSnapshot | null = this.stageAndVerifySlot(aGen, legacyActiveBundle);
      if (migratedSnap !== null) {
        const ptr: RulePackPointerDoc = {
          schemaVersion: 1,
          nextGen: aGen + 1,
          activeGen: aGen,
          backupGen: migratedBackupGen,
          activeSource: 'active_sandbox'
        };
        if (this.writePointer(ptr)) {
          this.deleteLegacyActiveKeys();
          this.deleteLegacyBackupKeys();
          this.applySnapshotInMemory(
            migratedSnap,
            aGen,
            migratedBackupGen,
            aGen + 1,
            'active_sandbox',
            `已加载规则包 v${migratedSnap.manifest.packVersion}（SHA-256 校验通过）。`
          );
          this.tryAutoUpgradeBundledBaseline();
          return;
        }
        this.deleteSlot(aGen);
      }
    } else if (legacyBackupBundle !== null && this.validateBundle(legacyBackupBundle).ok) {
      const aGen: number = this.nextGen;
      const recoveredSnap: ParsedRulePackSnapshot | null = this.stageAndVerifySlot(aGen, legacyBackupBundle);
      if (recoveredSnap !== null) {
        const ptr: RulePackPointerDoc = {
          schemaVersion: 1,
          nextGen: aGen + 1,
          activeGen: aGen,
          backupGen: 0,
          activeSource: 'active_sandbox'
        };
        if (this.writePointer(ptr)) {
          this.deleteLegacyActiveKeys();
          this.deleteLegacyBackupKeys();
          this.applySnapshotInMemory(
            recoveredSnap,
            aGen,
            0,
            aGen + 1,
            'active_sandbox',
            '检测到活动规则包损坏，已自动回滚至上一已校验版本。'
          );
          return;
        }
        this.deleteSlot(aGen);
      }
    }

    // Power-loss recovery fallback if pointer itself was corrupted while a verified slot exists on disk
    if (pointer === null) {
      const recoveredGen: number = this.scanHighestValidSlot();
      if (recoveredGen > 0) {
        const recoveredSnap: ParsedRulePackSnapshot | null = this.readAndParseSlot(recoveredGen);
        if (recoveredSnap !== null) {
          const ptr: RulePackPointerDoc = {
            schemaVersion: 1,
            nextGen: recoveredGen + 1,
            activeGen: recoveredGen,
            backupGen: 0,
            activeSource: 'active_sandbox'
          };
          this.writePointer(ptr);
          this.applySnapshotInMemory(
            recoveredSnap,
            recoveredGen,
            0,
            recoveredGen + 1,
            'active_sandbox',
            '检测到规则版本指针异常，已自动恢复最近一次已校验规则槽位。'
          );
          this.tryAutoUpgradeBundledBaseline();
          return;
        }
      }
    }

    // Fresh install or unrecoverable disk state -> stage bundled offline rawfile baseline atomically
    if (this.bundledBaseline !== null) {
      const check: RulePackOpResult = this.validateBundle(this.bundledBaseline);
      if (check.ok) {
        const initRes: RulePackOpResult = this.commitBundleAtomically(
          this.bundledBaseline,
          'bundled_offline',
          false
        );
        if (initRes.ok) {
          this.lastNote = `已离线加载并校验内置规则包 v${this.cachedManifest?.packVersion ?? 'baseline'}（SHA-256 通过）。`;
          return;
        }
      }
    }

    // Final deterministic builtin fallback (never crashes or leaves rules empty)
    this.resetInMemoryFallback();
  }

  public getStatus(): RulePackStatus {
    let backupVer: string = '';
    if (this.backupGen > 0) {
      const backupSnap: ParsedRulePackSnapshot | null = this.readAndParseSlot(this.backupGen);
      if (backupSnap !== null) {
        backupVer = backupSnap.manifest.packVersion;
      }
    }
    const defaultStats: RulePackStats = {
      cnDomainSuffixCount: this.cachedCnSuffixes.length,
      cnDomainFullCount: this.cachedCnFull.length,
      cnIpv4CidrCount: 0,
      cnIpv6CidrCount: 0,
      serviceGroupCount: this.cachedServices.groups.length,
      serviceItemCount: this.countServices(this.cachedServices)
    };
    return {
      ready: this.cachedManifest !== null || this.cachedServices.groups.length > 0,
      source: this.source,
      activeVersion: this.cachedManifest !== null ? this.cachedManifest.packVersion : 'builtin-fallback',
      backupVersion: backupVer,
      hasRollbackBackup: backupVer.length > 0,
      verifiedSha256: this.verifiedSha256,
      activeDirPath: this.activeDirPath,
      stats: this.cachedManifest !== null ? this.cachedManifest.stats : defaultStats,
      upstreams: this.cachedManifest !== null ? this.cachedManifest.upstreams : [],
      lastOperationNote: this.lastNote
    };
  }

  public getServiceGroups(): ServiceGroupsDocument {
    return this.cachedServices;
  }

  public getCnFullDomains(): Array<string> {
    return this.cachedCnFull;
  }

  public getCnDomainSuffixes(): Array<string> {
    return this.cachedCnSuffixes;
  }

  public getCnIpCidrs(): Array<string> {
    return this.cachedCnCidrs;
  }

  public getActiveCnDomainsPath(pinForSession: boolean = true): string {
    if (this.activeDirPath.length === 0 || !this.verifiedSha256 || this.activeGen <= 0) {
      return '';
    }
    if (pinForSession) {
      this.pinnedSessionGens.add(this.activeGen);
    }
    const keys: RulePackSlotKeys = RulePackManager.buildSlotKeys(this.activeGen);
    return `${this.activeDirPath}/${keys.cnDomainsKey}`;
  }

  public getActiveCnIpPath(pinForSession: boolean = true): string {
    if (this.activeDirPath.length === 0 || !this.verifiedSha256 || this.activeGen <= 0) {
      return '';
    }
    if (pinForSession) {
      this.pinnedSessionGens.add(this.activeGen);
    }
    const keys: RulePackSlotKeys = RulePackManager.buildSlotKeys(this.activeGen);
    return `${this.activeDirPath}/${keys.cnIpKey}`;
  }

  /**
   * Validates a candidate rule-pack update (schema, sing-box PlainRuleSet v3, non-empty rules,
   * IPv4/IPv6 coverage, required services, AND exact SHA-256 of every file), stages all 4 files
   * into a new immutable generation slot, re-reads & re-verifies the entire staged set from storage,
   * and atomically publishes via a single pointer write.
   *
   * On ANY validation, backup-verification, write, reload, or pointer failure, cleans up staged
   * files, preserves the prior active version 100% intact on disk and in memory, and NEVER
   * fabricates success!
   */
  public applyVerifiedUpdate(candidate: RulePackBundleInput): RulePackOpResult {
    const check: RulePackOpResult = this.validateBundle(candidate, true);
    if (!check.ok) {
      this.lastNote = `规则更新校验未通过（已保留当前版本 ${this.getActiveVersionLabel()}）：${check.message}`;
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: check.errorCode,
        message: check.message
      };
    }

    const res: RulePackOpResult = this.commitBundleAtomically(candidate, 'active_sandbox', true);
    if (res.ok) {
      this.lastNote = `规则包已更新至 v${this.cachedManifest?.packVersion ?? ''}（SHA-256 校验通过，上一版本已备份可回退）。`;
      return {
        ok: true,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: '',
        message: this.lastNote
      };
    }
    return res;
  }

  public rollbackToPrevious(reasonPrefix: string = '已手动回退至上一已校验规则版本。'): RulePackOpResult {
    if (this.backupGen <= 0) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_NO_BACKUP',
        message: '暂无可回退的历史规则备份版本。'
      };
    }

    const targetBackupGen: number = this.backupGen;
    const backupBundle: RulePackBundleInput | null = this.readSlotBundle(targetBackupGen);
    if (backupBundle === null) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_NO_BACKUP',
        message: '暂无可回退的历史规则备份版本。'
      };
    }
    const check: RulePackOpResult = this.validateBundle(backupBundle);
    if (!check.ok) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_BACKUP_CORRUPT',
        message: `备份规则包校验失败：${check.message}`
      };
    }
    const parsedBackup: ParsedRulePackSnapshot | null = this.parseValidatedBundle(backupBundle);
    if (parsedBackup === null) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_BACKUP_CORRUPT',
        message: '备份规则包解析失败，已保留当前活动版本。'
      };
    }

    const prevActiveGen: number = this.activeGen;
    const nextPtr: RulePackPointerDoc = {
      schemaVersion: 1,
      nextGen: this.nextGen,
      activeGen: targetBackupGen,
      backupGen: prevActiveGen > 0 && prevActiveGen !== targetBackupGen ? prevActiveGen : 0,
      activeSource: 'active_sandbox'
    };
    if (!this.writePointer(nextPtr)) {
      this.lastNote = '回退规则包指针写入失败，已完整保留当前活动版本。';
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_RULE_ROLLBACK_WRITE_FAILED',
        message: this.lastNote
      };
    }

    // Re-verify persisted pointer and target slot integrity from storage before committing in memory
    const verifyPtr: RulePackPointerDoc | null = this.readPointer();
    const verifySnap: ParsedRulePackSnapshot | null = this.readAndParseSlot(targetBackupGen);
    if (verifyPtr === null || verifyPtr.activeGen !== targetBackupGen || verifySnap === null) {
      // Restore pointer back to previous active generation if readback is inconsistent
      if (prevActiveGen > 0) {
        this.writePointer({
          schemaVersion: 1,
          nextGen: this.nextGen,
          activeGen: prevActiveGen,
          backupGen: targetBackupGen,
          activeSource: this.source === 'bundled_offline' ? 'bundled_offline' : 'active_sandbox'
        });
      }
      this.lastNote = '回退规则包复检失败，已保持当前活动版本。';
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_RULE_ROLLBACK_RELOAD_FAILED',
        message: this.lastNote
      };
    }

    this.applySnapshotInMemory(
      verifySnap,
      targetBackupGen,
      nextPtr.backupGen,
      this.nextGen,
      'active_sandbox',
      `${reasonPrefix} 当前版本：v${verifySnap.manifest.packVersion}`
    );
    return {
      ok: true,
      rolledBack: true,
      activeVersion: this.getActiveVersionLabel(),
      errorCode: '',
      message: this.lastNote
    };
  }

  public resetToBundledBaseline(): RulePackOpResult {
    if (this.bundledBaseline === null) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_NO_BUNDLED_BASELINE',
        message: '当前运行环境未注入打包内置规则基线。'
      };
    }
    return this.applyVerifiedUpdate(this.bundledBaseline);
  }

  // New imports must only contain conditions the offline preview can represent.
  // Keep the existing disk, migration, backup and rollback validation unchanged.
  public static isPreviewableCnEntry(raw: Object, domains: boolean): boolean {
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
      return false;
    }
    const row: PlainRuleEntry = raw as PlainRuleEntry;
    if ((row.type !== undefined && row.type !== 'default') ||
      (row.invert !== undefined && row.invert !== false) ||
      (domains && row.domain !== undefined && !Array.isArray(row.domain))) {
      return false;
    }
    const names: Array<string> = Object.keys(row);
    for (let i = 0; i < names.length; i++) {
      const field: string = names[i];
      if (field === 'type' || field === 'invert') {
        continue;
      }
      if (domains ? (field !== 'domain' && field !== 'domain_suffix') : field !== 'ip_cidr') {
        return false;
      }
    }
    return true;
  }

  public static checkImportContent(
    domainsDoc: PlainRuleSetDoc,
    ipDoc: PlainRuleSetDoc,
    svcDoc: ServiceGroupsDocument
  ): RuleImportIssue | null {
    // One rule entry per file: the route predictor and sing-box then read exactly the same lists.
    if (!Array.isArray(domainsDoc.rules) || domainsDoc.rules.length !== 1 ||
      !Array.isArray(ipDoc.rules) || ipDoc.rules.length !== 1 ||
      !RulePackManager.isPreviewableCnEntry(domainsDoc.rules[0], true) ||
      !RulePackManager.isPreviewableCnEntry(ipDoc.rules[0], false)) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'rules_layout' };
    }
    const dom: PlainRuleEntry = domainsDoc.rules[0];
    const full: Array<string> = Array.isArray(dom.domain) ? dom.domain : [];
    const suffixes: Array<string> = Array.isArray(dom.domain_suffix) ? dom.domain_suffix : [];
    if (full.length + suffixes.length > RulePackManager.RULE_PACK_MAX_DOMAIN_RULES) {
      return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'domains' };
    }
    const fullIssue: string = RulePackManager.checkDomainList(full, false);
    if (fullIssue.length > 0) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: fullIssue };
    }
    const suffixIssue: string = RulePackManager.checkDomainList(suffixes, true);
    if (suffixIssue.length > 0) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: suffixIssue };
    }
    const cidrs: Array<string> = Array.isArray(ipDoc.rules[0].ip_cidr) ? ipDoc.rules[0].ip_cidr : [];
    if (cidrs.length > RulePackManager.RULE_PACK_MAX_CIDR_RULES) {
      return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'cidrs' };
    }
    const cidrIssue: string = RulePackManager.checkCidrList(cidrs, true);
    if (cidrIssue.length > 0) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: cidrIssue };
    }
    if (!Array.isArray(svcDoc.groups) || svcDoc.groups.length > RulePackManager.RULE_PACK_MAX_SERVICE_GROUPS) {
      return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'groups' };
    }
    const ids: Set<string> = new Set<string>();
    let serviceCount: number = 0;
    let serviceRules: number = 0;
    for (let g = 0; g < svcDoc.groups.length; g++) {
      const group: ServiceGroupDefinition = svcDoc.groups[g];
      if (group === null || typeof group !== 'object' || !Array.isArray(group.services)) {
        return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'bad_service' };
      }
      for (let s = 0; s < group.services.length; s++) {
        const item: ServiceRuleItem = group.services[s];
        serviceCount += 1;
        if (serviceCount > RulePackManager.RULE_PACK_MAX_SERVICES) {
          return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'services' };
        }
        if (item === null || typeof item !== 'object' || typeof item.id !== 'string' || item.id.trim().length === 0 ||
          !Array.isArray(item.domains) || !Array.isArray(item.domainSuffixes) || !Array.isArray(item.ipCidrs)) {
          return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'bad_service' };
        }
        if (ids.has(item.id)) {
          return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'duplicate_service' };
        }
        if ((item.sharedCdnNoteZh !== undefined && typeof item.sharedCdnNoteZh !== 'string') ||
          (item.dependencyServiceIds !== undefined && !Array.isArray(item.dependencyServiceIds))) {
          return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'bad_service' };
        }
        const deps: Array<string> = item.dependencyServiceIds ?? [];
        for (let k = 0; k < deps.length; k++) {
          if (typeof deps[k] !== 'string' || deps[k].trim().length === 0) {
            return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'bad_service' };
          }
        }
        ids.add(item.id);
        serviceRules += item.domains.length + item.domainSuffixes.length + item.ipCidrs.length;
        if (serviceRules > RulePackManager.RULE_PACK_MAX_SERVICE_RULES) {
          return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'service_rules' };
        }
        const itemIssues: Array<string> = [
          RulePackManager.checkDomainList(item.domains, false),
          RulePackManager.checkDomainList(item.domainSuffixes, true),
          RulePackManager.checkCidrList(item.ipCidrs, false)
        ];
        for (let k = 0; k < itemIssues.length; k++) {
          if (itemIssues[k].length > 0) {
            return { errorCode: 'ERR_PACK_CONTENT', detailCode: itemIssues[k] };
          }
        }
      }
    }
    return null;
  }

  /** '' when every entry is a plain lower-case host name; suffix lists must not hold a generic TLD. */
  private static checkDomainList(list: Array<string>, isSuffix: boolean): string {
    for (let i = 0; i < list.length; i++) {
      const d: string = list[i];
      if (typeof d !== 'string' || d.length === 0 || d.length > 253 || !DOMAIN_RE.test(d) || /^[0-9.]+$/.test(d)) {
        return 'bad_domain';
      }
      if (isSuffix && BROAD_SUFFIXES.indexOf(d) >= 0) {
        return 'broad_suffix';
      }
    }
    return '';
  }

  // Raw cn_ip files reach sing-box unchanged. Service CIDRs are normalized
  // by SmartRoutingRules before sorting and publishing the individual rules.
  private static checkCidrList(list: Array<string>, rawFile: boolean): string {
    for (let i = 0; i < list.length; i++) {
      const c: string = list[i];
      if (typeof c !== 'string' || c.length > 49) {
        return 'bad_cidr';
      }
      const slash: number = c.indexOf('/');
      if (slash <= 0 || !/^(0|[1-9][0-9]{0,2})$/.test(c.substring(slash + 1))) {
        return 'bad_cidr';
      }
      const addr: string = c.substring(0, slash);
      const prefix: number = Number(c.substring(slash + 1));
      if (addr.indexOf(':') < 0) {
        const ip: number | null = SmartRoutingRules.parseIpv4ToUint32(addr);
        if (ip === null || prefix > 32) {
          return 'bad_cidr';
        }
        if (prefix < RULE_PACK_MIN_IPV4_PREFIX) {
          return 'broad_cidr';
        }
        if (prefix < 32 && (ip & (0xffffffff >>> prefix)) !== 0) {
          return 'bad_cidr';
        }
        continue;
      }

      const words: Array<number> | null = SmartRoutingRules.expandIpv6ToWords(addr);
      if (words === null || prefix > 128) {
        return 'bad_cidr';
      }
      if (prefix < RULE_PACK_MIN_IPV6_PREFIX) {
        return 'broad_cidr';
      }
      if (SmartRoutingRules.unmapIpv4Target(addr) !== addr) {
        // The first 96 bits are the IPv4 marker, not part of the IPv4 mask.
        if (prefix < 96 + RULE_PACK_MIN_IPV4_PREFIX) {
          return 'broad_cidr';
        }
        if (rawFile) {
          return 'bad_cidr';
        }
      }
      for (let k = Math.floor(prefix / 16); k < 8; k++) {
        const bits: number = Math.max(0, prefix - k * 16);
        if ((words[k] & (0xffff >>> bits)) !== 0) {
          return 'bad_cidr';
        }
      }
    }
    return '';
  }

  // Complete the optional fields on the parsed copy only. Older local packs
  // supplied exact domains but omitted the empty lists used by the selector.
  private static completeLegacyServices(doc: ServiceGroupsDocument): void {
    for (let g = 0; g < doc.groups.length; g++) {
      const group: ServiceGroupDefinition = doc.groups[g];
      if (!group || !Array.isArray(group.services)) {
        continue;
      }
      for (let i = 0; i < group.services.length; i++) {
        const item: ServiceRuleItem = group.services[i];
        if (!item || typeof item !== 'object') {
          continue;
        }
        if (item.domainSuffixes === undefined) {
          item.domainSuffixes = [];
        }
        if (item.ipCidrs === undefined) {
          item.ipCidrs = [];
        }
        if (item.dependencyServiceIds === undefined) {
          item.dependencyServiceIds = [];
        }
        if (item.sharedCdnNoteZh === undefined) {
          item.sharedCdnNoteZh = '';
        }
        if (item.groupId === undefined) {
          item.groupId = group.id;
        }
        if (item.titleZh === undefined) {
          item.titleZh = item.id;
        }
      }
    }
  }

  public validateBundle(bundle: RulePackBundleInput, forImport: boolean = false): RulePackOpResult {
    let manifest: RulePackManifest | null = null;
    try {
      manifest = JSON.parse(bundle.manifestJson) as RulePackManifest;
    } catch (_err) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: '',
        errorCode: 'ERR_MANIFEST_JSON',
        message: '规则清单 manifest.json 语法非法。'
      };
    }
    if (
      manifest === null ||
      manifest.schemaVersion !== 1 ||
      manifest.singBoxRuleSetVersion !== 3 ||
      typeof manifest.packVersion !== 'string' ||
      manifest.packVersion.trim().length === 0 ||
      !Array.isArray(manifest.files) ||
      manifest.files.length < 3
    ) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: '',
        errorCode: 'ERR_MANIFEST_SCHEMA',
        message: '规则清单缺少必需版本字段或文件列表不完整。'
      };
    }

    const contentByName: Map<string, string> = new Map<string, string>();
    contentByName.set('cn_domains.json', bundle.cnDomainsJson);
    contentByName.set('cn_ip.json', bundle.cnIpJson);
    contentByName.set('service_groups.json', bundle.serviceGroupsJson);

    const verifiedNames: Set<string> = new Set<string>();
    for (let i = 0; i < manifest.files.length; i++) {
      const f: RulePackFileEntry = manifest.files[i];
      const raw: string | undefined = contentByName.get(f.name);
      if (raw === undefined || raw.length === 0) {
        return {
          ok: false,
          rolledBack: false,
          activeVersion: '',
          errorCode: 'ERR_RULE_FILE_MISSING',
          message: `规则包缺少文件：${f.name}`
        };
      }
      const actualHash: string = this.hasher.sha256Hex(raw).toLowerCase();
      if (actualHash !== f.sha256.toLowerCase()) {
        return {
          ok: false,
          rolledBack: false,
          activeVersion: '',
          errorCode: 'ERR_RULE_SHA256_MISMATCH',
          message: `文件 ${f.name} SHA-256 校验不匹配，已拒绝加载。`
        };
      }
      verifiedNames.add(f.name);
    }

    if (!verifiedNames.has('cn_domains.json') || !verifiedNames.has('cn_ip.json') || !verifiedNames.has('service_groups.json')) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: '',
        errorCode: 'ERR_REQUIRED_FILES_UNVERIFIED',
        message: '规则清单未覆盖全部必需规则文件（cn_domains / cn_ip / service_groups）。'
      };
    }

    // Validate PlainRuleSet v3 structure for cn_domains.json and cn_ip.json
    try {
      const cnDomDoc: PlainRuleSetDoc = JSON.parse(bundle.cnDomainsJson) as PlainRuleSetDoc;
      if (
        cnDomDoc.version !== 3 ||
        !Array.isArray(cnDomDoc.rules) ||
        cnDomDoc.rules.length === 0 ||
        !Array.isArray(cnDomDoc.rules[0].domain_suffix) ||
        cnDomDoc.rules[0].domain_suffix.length === 0
      ) {
        return {
          ok: false,
          rolledBack: false,
          activeVersion: '',
          errorCode: 'ERR_CN_DOMAINS_INVALID',
          message: 'cn_domains.json 不符合 sing-box PlainRuleSet v3 或规则为空。'
        };
      }

      const cnIpDoc: PlainRuleSetDoc = JSON.parse(bundle.cnIpJson) as PlainRuleSetDoc;
      if (
        cnIpDoc.version !== 3 ||
        !Array.isArray(cnIpDoc.rules) ||
        cnIpDoc.rules.length === 0 ||
        !Array.isArray(cnIpDoc.rules[0].ip_cidr) ||
        cnIpDoc.rules[0].ip_cidr.length === 0
      ) {
        return {
          ok: false,
          rolledBack: false,
          activeVersion: '',
          errorCode: 'ERR_CN_IP_INVALID',
          message: 'cn_ip.json 不符合 sing-box PlainRuleSet v3 或地址段为空。'
        };
      }

      if (forImport && (cnDomDoc.rules.length !== 1 || cnIpDoc.rules.length !== 1 ||
        !RulePackManager.isPreviewableCnEntry(cnDomDoc.rules[0], true) ||
        !RulePackManager.isPreviewableCnEntry(cnIpDoc.rules[0], false))) {
        return {
          ok: false,
          rolledBack: false,
          activeVersion: '',
          errorCode: 'ERR_RULE_LAYOUT',
          message: '规则包包含无法预览的条件。国内域名和 IP 文件各只支持一条普通规则，已保留当前规则。'
        };
      }

      const svcDoc: ServiceGroupsDocument = JSON.parse(bundle.serviceGroupsJson) as ServiceGroupsDocument;
      if (svcDoc.schemaVersion !== 1 || !Array.isArray(svcDoc.groups) || svcDoc.groups.length === 0) {
        return {
          ok: false,
          rolledBack: false,
          activeVersion: '',
          errorCode: 'ERR_SERVICE_GROUPS_INVALID',
          message: 'service_groups.json 结构无效或服务组为空。'
        };
      }
      if (forImport) {
        RulePackManager.completeLegacyServices(svcDoc);
        const issue: RuleImportIssue | null = RulePackManager.checkImportContent(cnDomDoc, cnIpDoc, svcDoc);
        if (issue !== null) {
          return {
            ok: false,
            rolledBack: false,
            activeVersion: '',
            errorCode: issue.errorCode,
            message: '规则包包含不支持的域名、地址范围或服务条目，已保留当前规则。'
          };
        }
      }
    } catch (_err) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: '',
        errorCode: 'ERR_RULE_JSON_PARSE',
        message: '规则文件 JSON 解析失败。'
      };
    }

    return {
      ok: true,
      rolledBack: false,
      activeVersion: manifest.packVersion,
      errorCode: '',
      message: 'ok'
    };
  }

  private tryAutoUpgradeBundledBaseline(): void {
    if (this.bundledBaseline === null || this.cachedManifest === null) {
      return;
    }
    let bundledVersion: string = '';
    try {
      const bm: RulePackManifest = JSON.parse(this.bundledBaseline.manifestJson) as RulePackManifest;
      bundledVersion = typeof bm.packVersion === 'string' ? bm.packVersion.trim() : '';
    } catch (_parseErr) {
      bundledVersion = '';
    }
    const activeVersion: string = this.cachedManifest.packVersion.trim();
    if (
      bundledVersion.length > 0 &&
      activeVersion.length > 0 &&
      RulePackManager.comparePackVersions(bundledVersion, activeVersion) > 0 &&
      this.validateBundle(this.bundledBaseline).ok
    ) {
      const res: RulePackOpResult = this.commitBundleAtomically(this.bundledBaseline, 'bundled_offline', true);
      if (res.ok) {
        this.lastNote = `检测到内置新版规则包 v${bundledVersion}（原 v${activeVersion} 已备份），已自动升级并完成 SHA-256 校验。`;
      }
    }
  }

  private commitBundleAtomically(
    candidate: RulePackBundleInput,
    targetSource: 'active_sandbox' | 'bundled_offline',
    preserveCurrentAsBackup: boolean
  ): RulePackOpResult {
    const prevActiveGen: number = this.activeGen;
    const prevBackupGen: number = this.backupGen;

    // Step 1: If preserving current active pack as rollback backup, verify its immutable slot on disk is intact!
    let verifiedBackupGen: number = 0;
    if (preserveCurrentAsBackup && prevActiveGen > 0) {
      const activeDiskBundle: RulePackBundleInput | null = this.readSlotBundle(prevActiveGen);
      if (activeDiskBundle === null || !this.validateBundle(activeDiskBundle).ok) {
        this.lastNote = '当前活动规则包备份校验失败，已中止更新并保留现状。';
        return {
          ok: false,
          rolledBack: false,
          activeVersion: this.getActiveVersionLabel(),
          errorCode: 'ERR_RULE_BACKUP_UNVERIFIED',
          message: this.lastNote
        };
      }
      verifiedBackupGen = prevActiveGen;
    }

    // Step 2: Stage all 4 files into a brand-new generation slot (never touching activeGen or backupGen!)
    const stageGen: number = this.nextGen > 0 ? this.nextGen : 1;
    const stageKeys: RulePackSlotKeys = RulePackManager.buildSlotKeys(stageGen);
    const wroteAll: boolean = this.writeBundleToSlotKeys(candidate, stageKeys);
    if (!wroteAll) {
      this.deleteSlot(stageGen);
      this.lastNote = '写入新规则包失败，已完整保留原版本。';
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_RULE_WRITE_FAILED',
        message: this.lastNote
      };
    }

    // Step 3: Re-read and re-validate the entire staged slot from storage BEFORE flipping pointer!
    const verifiedSnap: ParsedRulePackSnapshot | null = this.readAndParseSlot(stageGen);
    if (verifiedSnap === null) {
      this.deleteSlot(stageGen);
      this.lastNote = '新规则包写入后复检未通过，已清理暂存文件并保留当前活动版本。';
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_RULE_STAGE_VERIFY_FAILED',
        message: this.lastNote
      };
    }

    // Step 4: Atomically publish via SINGLE pointer file write
    const nextGenAfter: number = stageGen + 1;
    const nextPtr: RulePackPointerDoc = {
      schemaVersion: 1,
      nextGen: nextGenAfter,
      activeGen: stageGen,
      backupGen: verifiedBackupGen,
      activeSource: targetSource
    };
    if (!this.writePointer(nextPtr)) {
      this.deleteSlot(stageGen);
      this.lastNote = '发布新规则版本指针失败，已完整保留原版本。';
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_RULE_WRITE_FAILED',
        message: this.lastNote
      };
    }

    // Step 5: Verify persisted pointer readback matches stageGen before updating in-memory cache
    const readbackPtr: RulePackPointerDoc | null = this.readPointer();
    if (readbackPtr === null || readbackPtr.activeGen !== stageGen) {
      if (prevActiveGen > 0) {
        this.writePointer({
          schemaVersion: 1,
          nextGen: nextGenAfter,
          activeGen: prevActiveGen,
          backupGen: prevBackupGen,
          activeSource: this.source === 'bundled_offline' ? 'bundled_offline' : 'active_sandbox'
        });
      }
      this.deleteSlot(stageGen);
      this.lastNote = '新规则版本指针复检失败，已恢复原版本指针并保留当前活动版本。';
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getActiveVersionLabel(),
        errorCode: 'ERR_RULE_STAGE_VERIFY_FAILED',
        message: this.lastNote
      };
    }

    // Step 6: Commit in-memory caches and garbage-collect ONLY obsolete unpinned older backup slots
    this.applySnapshotInMemory(
      verifiedSnap,
      stageGen,
      verifiedBackupGen,
      nextGenAfter,
      targetSource,
      `已加载规则包 v${verifiedSnap.manifest.packVersion}（SHA-256 校验通过）。`
    );
    if (
      prevBackupGen > 0 &&
      prevBackupGen !== this.activeGen &&
      prevBackupGen !== this.backupGen &&
      !this.pinnedSessionGens.has(prevBackupGen)
    ) {
      this.deleteSlot(prevBackupGen);
    }
    this.deleteLegacyActiveKeys();
    this.deleteLegacyBackupKeys();

    return {
      ok: true,
      rolledBack: false,
      activeVersion: this.getActiveVersionLabel(),
      errorCode: '',
      message: this.lastNote
    };
  }

  private stageAndVerifySlot(gen: number, bundle: RulePackBundleInput): ParsedRulePackSnapshot | null {
    const keys: RulePackSlotKeys = RulePackManager.buildSlotKeys(gen);
    if (!this.writeBundleToSlotKeys(bundle, keys)) {
      this.deleteSlot(gen);
      return null;
    }
    const snap: ParsedRulePackSnapshot | null = this.readAndParseSlot(gen);
    if (snap === null) {
      this.deleteSlot(gen);
      return null;
    }
    return snap;
  }

  private applySnapshotInMemory(
    snap: ParsedRulePackSnapshot,
    activeGen: number,
    backupGen: number,
    nextGen: number,
    src: 'active_sandbox' | 'bundled_offline',
    note: string
  ): void {
    this.cachedManifest = snap.manifest;
    this.cachedServices = snap.services;
    this.cachedCnFull = snap.cnFull;
    this.cachedCnSuffixes = snap.cnSuffixes;
    this.cachedCnCidrs = snap.cnCidrs;
    this.activeGen = activeGen;
    this.backupGen = backupGen;
    this.nextGen = nextGen;
    this.source = src;
    this.verifiedSha256 = true;
    this.lastNote = note;
  }

  private resetInMemoryFallback(): void {
    this.cachedManifest = null;
    this.cachedServices = SmartRoutingRules.createBuiltinServiceGroups();
    this.cachedCnFull = [];
    this.cachedCnSuffixes = [];
    this.cachedCnCidrs = [];
    this.activeGen = 0;
    this.backupGen = 0;
    this.source = 'builtin_fallback';
    this.verifiedSha256 = false;
    this.lastNote = '未发现沙箱规则文件，已回退内置精简离线基线规则。';
  }

  private getActiveVersionLabel(): string {
    return this.cachedManifest !== null ? this.cachedManifest.packVersion : 'builtin-fallback';
  }

  private readPointer(): RulePackPointerDoc | null {
    const raw: string | null = this.storage.readText(POINTER_KEY);
    if (raw === null || raw.trim().length === 0) {
      return null;
    }
    try {
      const parsed: RulePackPointerDoc = JSON.parse(raw) as RulePackPointerDoc;
      if (
        parsed === null ||
        parsed.schemaVersion !== 1 ||
        typeof parsed.activeGen !== 'number' ||
        typeof parsed.backupGen !== 'number' ||
        typeof parsed.nextGen !== 'number' ||
        !Number.isFinite(parsed.activeGen) ||
        !Number.isFinite(parsed.backupGen) ||
        !Number.isFinite(parsed.nextGen) ||
        parsed.activeGen < 0 ||
        parsed.backupGen < 0 ||
        parsed.nextGen < 1
      ) {
        return null;
      }
      const src: 'active_sandbox' | 'bundled_offline' = parsed.activeSource === 'bundled_offline'
        ? 'bundled_offline'
        : 'active_sandbox';
      return {
        schemaVersion: 1,
        nextGen: Math.floor(parsed.nextGen),
        activeGen: Math.floor(parsed.activeGen),
        backupGen: Math.floor(parsed.backupGen),
        activeSource: src
      };
    } catch (_err) {
      return null;
    }
  }

  private writePointer(ptr: RulePackPointerDoc): boolean {
    return this.storage.writeTextAtomic(POINTER_KEY, JSON.stringify(ptr));
  }

  private readSlotBundle(gen: number): RulePackBundleInput | null {
    if (gen <= 0) {
      return null;
    }
    const keys: RulePackSlotKeys = RulePackManager.buildSlotKeys(gen);
    return this.readBundleFromKeys(keys.manifestKey, keys.cnDomainsKey, keys.cnIpKey, keys.servicesKey);
  }

  private readAndParseSlot(gen: number): ParsedRulePackSnapshot | null {
    const bundle: RulePackBundleInput | null = this.readSlotBundle(gen);
    if (bundle === null) {
      return null;
    }
    if (!this.validateBundle(bundle).ok) {
      return null;
    }
    return this.parseValidatedBundle(bundle);
  }

  private parseValidatedBundle(bundle: RulePackBundleInput): ParsedRulePackSnapshot | null {
    try {
      const manifest: RulePackManifest = JSON.parse(bundle.manifestJson) as RulePackManifest;
      const cnDomDoc: PlainRuleSetDoc = JSON.parse(bundle.cnDomainsJson) as PlainRuleSetDoc;
      const cnIpDoc: PlainRuleSetDoc = JSON.parse(bundle.cnIpJson) as PlainRuleSetDoc;
      const services: ServiceGroupsDocument = JSON.parse(bundle.serviceGroupsJson) as ServiceGroupsDocument;
      RulePackManager.completeLegacyServices(services);
      const firstDom: PlainRuleEntry = cnDomDoc.rules![0];
      return {
        manifest: manifest,
        services: services,
        cnFull: Array.isArray(firstDom.domain) ? firstDom.domain : [],
        cnSuffixes: Array.isArray(firstDom.domain_suffix) ? firstDom.domain_suffix : [],
        cnCidrs: Array.isArray(cnIpDoc.rules![0].ip_cidr) ? cnIpDoc.rules![0].ip_cidr! : []
      };
    } catch (_err) {
      return null;
    }
  }

  private writeBundleToSlotKeys(bundle: RulePackBundleInput, keys: RulePackSlotKeys): boolean {
    if (!this.storage.writeTextAtomic(keys.cnDomainsKey, bundle.cnDomainsJson)) {
      return false;
    }
    if (!this.storage.writeTextAtomic(keys.cnIpKey, bundle.cnIpJson)) {
      return false;
    }
    if (!this.storage.writeTextAtomic(keys.servicesKey, bundle.serviceGroupsJson)) {
      return false;
    }
    if (!this.storage.writeTextAtomic(keys.manifestKey, bundle.manifestJson)) {
      return false;
    }
    return true;
  }

  private deleteSlot(gen: number): void {
    if (gen <= 0) {
      return;
    }
    const keys: RulePackSlotKeys = RulePackManager.buildSlotKeys(gen);
    this.storage.deleteKey(keys.manifestKey);
    this.storage.deleteKey(keys.cnDomainsKey);
    this.storage.deleteKey(keys.cnIpKey);
    this.storage.deleteKey(keys.servicesKey);
  }

  private cleanupOrphanStagedSlots(fromNextGen: number): void {
    const start: number = Math.max(1, fromNextGen);
    for (let g = start; g < start + 4; g++) {
      if (g !== this.activeGen && g !== this.backupGen && !this.pinnedSessionGens.has(g)) {
        const keys: RulePackSlotKeys = RulePackManager.buildSlotKeys(g);
        if (
          this.storage.readText(keys.manifestKey) !== null ||
          this.storage.readText(keys.cnDomainsKey) !== null ||
          this.storage.readText(keys.cnIpKey) !== null ||
          this.storage.readText(keys.servicesKey) !== null
        ) {
          this.deleteSlot(g);
        }
      }
    }
  }

  private scanHighestValidSlot(): number {
    let highest: number = 0;
    for (let g = 1; g <= 32; g++) {
      if (this.readAndParseSlot(g) !== null) {
        highest = g;
      }
    }
    return highest;
  }

  private detectCorruptLegacyActiveFiles(): boolean {
    const m: string | null = this.storage.readText(LEGACY_ACTIVE_MANIFEST_KEY);
    const d: string | null = this.storage.readText(LEGACY_ACTIVE_CN_DOMAINS_KEY);
    const ip: string | null = this.storage.readText(LEGACY_ACTIVE_CN_IP_KEY);
    const s: string | null = this.storage.readText(LEGACY_ACTIVE_SERVICES_KEY);
    if (m === null && d === null && ip === null && s === null) {
      return false;
    }
    if (m === null || d === null || ip === null || s === null) {
      return true;
    }
    const bundle: RulePackBundleInput = {
      manifestJson: m,
      cnDomainsJson: d,
      cnIpJson: ip,
      serviceGroupsJson: s
    };
    return !this.validateBundle(bundle).ok;
  }

  private readLegacyActiveBundle(): RulePackBundleInput | null {
    return this.readBundleFromKeys(
      LEGACY_ACTIVE_MANIFEST_KEY,
      LEGACY_ACTIVE_CN_DOMAINS_KEY,
      LEGACY_ACTIVE_CN_IP_KEY,
      LEGACY_ACTIVE_SERVICES_KEY
    );
  }

  private readLegacyBackupBundle(): RulePackBundleInput | null {
    return this.readBundleFromKeys(
      LEGACY_BACKUP_MANIFEST_KEY,
      LEGACY_BACKUP_CN_DOMAINS_KEY,
      LEGACY_BACKUP_CN_IP_KEY,
      LEGACY_BACKUP_SERVICES_KEY
    );
  }

  private deleteLegacyActiveKeys(): void {
    this.storage.deleteKey(LEGACY_ACTIVE_MANIFEST_KEY);
    this.storage.deleteKey(LEGACY_ACTIVE_CN_DOMAINS_KEY);
    this.storage.deleteKey(LEGACY_ACTIVE_CN_IP_KEY);
    this.storage.deleteKey(LEGACY_ACTIVE_SERVICES_KEY);
  }

  private deleteLegacyBackupKeys(): void {
    this.storage.deleteKey(LEGACY_BACKUP_MANIFEST_KEY);
    this.storage.deleteKey(LEGACY_BACKUP_CN_DOMAINS_KEY);
    this.storage.deleteKey(LEGACY_BACKUP_CN_IP_KEY);
    this.storage.deleteKey(LEGACY_BACKUP_SERVICES_KEY);
  }

  private readBundleFromKeys(
    manifestKey: string,
    cnDomKey: string,
    cnIpKey: string,
    svcKey: string
  ): RulePackBundleInput | null {
    const m: string | null = this.storage.readText(manifestKey);
    const d: string | null = this.storage.readText(cnDomKey);
    const ip: string | null = this.storage.readText(cnIpKey);
    const s: string | null = this.storage.readText(svcKey);
    if (m === null || d === null || ip === null || s === null) {
      return null;
    }
    return {
      manifestJson: m,
      cnDomainsJson: d,
      cnIpJson: ip,
      serviceGroupsJson: s
    };
  }

  private countServices(doc: ServiceGroupsDocument): number {
    let total: number = 0;
    for (let i = 0; i < doc.groups.length; i++) {
      total += doc.groups[i].services.length;
    }
    return total;
  }
}
