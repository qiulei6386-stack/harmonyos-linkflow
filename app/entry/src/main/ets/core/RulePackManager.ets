import type { JsonStorageBackend } from './FileStorageBackend';
import { SmartRoutingRules } from './SmartRoutingRules';
import type { ServiceGroupsDocument } from './SmartRoutingRules';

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

interface PlainRuleEntry {
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  ip_cidr?: Array<string>;
}

interface PlainRuleSetDoc {
  version?: number;
  rules?: Array<PlainRuleEntry>;
}

const ACTIVE_MANIFEST_KEY: string = 'rules_active_manifest.json';
const ACTIVE_CN_DOMAINS_KEY: string = 'rules_active_cn_domains.json';
const ACTIVE_CN_IP_KEY: string = 'rules_active_cn_ip.json';
const ACTIVE_SERVICES_KEY: string = 'rules_active_service_groups.json';

const BACKUP_MANIFEST_KEY: string = 'rules_backup_manifest.json';
const BACKUP_CN_DOMAINS_KEY: string = 'rules_backup_cn_domains.json';
const BACKUP_CN_IP_KEY: string = 'rules_backup_cn_ip.json';
const BACKUP_SERVICES_KEY: string = 'rules_backup_service_groups.json';

/**
 * Offline-first, SHA-256-verified, rollback-capable versioned routing rule-pack manager.
 * Zero background polling or periodic timers; updates occur ONLY on explicit user invocation.
 */
export class RulePackManager {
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

  public initialize(): void {
    const activeLoaded: boolean = this.tryLoadFromKeys(
      ACTIVE_MANIFEST_KEY,
      ACTIVE_CN_DOMAINS_KEY,
      ACTIVE_CN_IP_KEY,
      ACTIVE_SERVICES_KEY,
      'active_sandbox'
    );
    if (activeLoaded) {
      // Auto-upgrade stale sandbox rule pack when the installed HAP ships a strictly newer verified baseline
      // (preserves previous pack in backup for rollback, never downgrades user-imported newer packs,
      // and never alters user split-tunnel scope or enabled services).
      if (this.bundledBaseline !== null && this.cachedManifest !== null) {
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
          const prevBundle: RulePackBundleInput | null = this.readBundleFromKeys(
            ACTIVE_MANIFEST_KEY,
            ACTIVE_CN_DOMAINS_KEY,
            ACTIVE_CN_IP_KEY,
            ACTIVE_SERVICES_KEY
          );
          if (prevBundle !== null && this.validateBundle(prevBundle).ok) {
            this.writeBundleToKeys(
              prevBundle,
              BACKUP_MANIFEST_KEY,
              BACKUP_CN_DOMAINS_KEY,
              BACKUP_CN_IP_KEY,
              BACKUP_SERVICES_KEY
            );
          }
          this.writeBundleToKeys(
            this.bundledBaseline,
            ACTIVE_MANIFEST_KEY,
            ACTIVE_CN_DOMAINS_KEY,
            ACTIVE_CN_IP_KEY,
            ACTIVE_SERVICES_KEY
          );
          if (
            this.tryLoadFromKeys(
              ACTIVE_MANIFEST_KEY,
              ACTIVE_CN_DOMAINS_KEY,
              ACTIVE_CN_IP_KEY,
              ACTIVE_SERVICES_KEY,
              'bundled_offline'
            )
          ) {
            this.lastNote = `检测到内置新版规则包 v${bundledVersion}（原 v${activeVersion} 已备份），已自动升级并完成 SHA-256 校验。`;
          }
        }
      }
      return;
    }

    // Active pack missing or corrupted -> try rollback backup first!
    const backupBundle: RulePackBundleInput | null = this.readBundleFromKeys(
      BACKUP_MANIFEST_KEY,
      BACKUP_CN_DOMAINS_KEY,
      BACKUP_CN_IP_KEY,
      BACKUP_SERVICES_KEY
    );
    if (backupBundle !== null && this.validateBundle(backupBundle).ok) {
      this.writeBundleToKeys(
        backupBundle,
        ACTIVE_MANIFEST_KEY,
        ACTIVE_CN_DOMAINS_KEY,
        ACTIVE_CN_IP_KEY,
        ACTIVE_SERVICES_KEY
      );
      if (
        this.tryLoadFromKeys(
          ACTIVE_MANIFEST_KEY,
          ACTIVE_CN_DOMAINS_KEY,
          ACTIVE_CN_IP_KEY,
          ACTIVE_SERVICES_KEY,
          'active_sandbox'
        )
      ) {
        this.lastNote = '检测到活动规则包损坏，已自动回滚至上一已校验版本。';
        return;
      }
    }

    // Next stage bundled offline rawfile baseline cleanly
    if (this.bundledBaseline !== null) {
      const check: RulePackOpResult = this.validateBundle(this.bundledBaseline);
      if (check.ok) {
        this.writeBundleToKeys(
          this.bundledBaseline,
          ACTIVE_MANIFEST_KEY,
          ACTIVE_CN_DOMAINS_KEY,
          ACTIVE_CN_IP_KEY,
          ACTIVE_SERVICES_KEY
        );
        if (
          this.tryLoadFromKeys(
            ACTIVE_MANIFEST_KEY,
            ACTIVE_CN_DOMAINS_KEY,
            ACTIVE_CN_IP_KEY,
            ACTIVE_SERVICES_KEY,
            'bundled_offline'
          )
        ) {
          this.lastNote = `已离线加载并校验内置规则包 v${this.cachedManifest?.packVersion ?? 'baseline'}（SHA-256 通过）。`;
          return;
        }
      }
    }

    // Final deterministic builtin fallback (never crashes or leaves rules empty)
    this.cachedManifest = null;
    this.cachedServices = SmartRoutingRules.createBuiltinServiceGroups();
    this.cachedCnFull = [];
    this.cachedCnSuffixes = [];
    this.cachedCnCidrs = [];
    this.source = 'builtin_fallback';
    this.verifiedSha256 = false;
    this.lastNote = '未发现沙箱规则文件，已回退内置精简离线基线规则。';
  }

  public getStatus(): RulePackStatus {
    const backupManifestRaw: string | null = this.storage.readText(BACKUP_MANIFEST_KEY);
    let backupVer: string = '';
    if (backupManifestRaw !== null && backupManifestRaw.trim().length > 0) {
      try {
        const bm: RulePackManifest = JSON.parse(backupManifestRaw) as RulePackManifest;
        backupVer = typeof bm.packVersion === 'string' ? bm.packVersion : '';
      } catch (_err) {
        backupVer = '';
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

  public getActiveCnDomainsPath(): string {
    if (this.activeDirPath.length === 0 || !this.verifiedSha256) {
      return '';
    }
    return `${this.activeDirPath}/${ACTIVE_CN_DOMAINS_KEY}`;
  }

  public getActiveCnIpPath(): string {
    if (this.activeDirPath.length === 0 || !this.verifiedSha256) {
      return '';
    }
    return `${this.activeDirPath}/${ACTIVE_CN_IP_KEY}`;
  }

  /**
   * Validates a candidate rule-pack update (schema, sing-box PlainRuleSet v3, non-empty rules,
   * IPv4/IPv6 coverage, required services, AND exact SHA-256 of every file) BEFORE replacing active rules.
   * On any validation failure, rejects atomically and leaves current active rules completely intact!
   */
  public applyVerifiedUpdate(candidate: RulePackBundleInput): RulePackOpResult {
    const check: RulePackOpResult = this.validateBundle(candidate);
    if (!check.ok) {
      this.lastNote = `规则更新校验未通过（已保留当前版本 ${this.getStatus().activeVersion}）：${check.message}`;
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getStatus().activeVersion,
        errorCode: check.errorCode,
        message: check.message
      };
    }

    // Snapshot current active pack into backup before overwriting
    const prevBundle: RulePackBundleInput | null = this.readBundleFromKeys(
      ACTIVE_MANIFEST_KEY,
      ACTIVE_CN_DOMAINS_KEY,
      ACTIVE_CN_IP_KEY,
      ACTIVE_SERVICES_KEY
    );
    if (prevBundle !== null && this.validateBundle(prevBundle).ok) {
      this.writeBundleToKeys(
        prevBundle,
        BACKUP_MANIFEST_KEY,
        BACKUP_CN_DOMAINS_KEY,
        BACKUP_CN_IP_KEY,
        BACKUP_SERVICES_KEY
      );
    }

    const wrote: boolean = this.writeBundleToKeys(
      candidate,
      ACTIVE_MANIFEST_KEY,
      ACTIVE_CN_DOMAINS_KEY,
      ACTIVE_CN_IP_KEY,
      ACTIVE_SERVICES_KEY
    );
    if (!wrote) {
      // Atomic failure -> restore previous bundle if available
      if (prevBundle !== null) {
        this.writeBundleToKeys(
          prevBundle,
          ACTIVE_MANIFEST_KEY,
          ACTIVE_CN_DOMAINS_KEY,
          ACTIVE_CN_IP_KEY,
          ACTIVE_SERVICES_KEY
        );
      }
      this.lastNote = '写入新规则包失败，已自动保留原版本。';
      return {
        ok: false,
        rolledBack: true,
        activeVersion: this.getStatus().activeVersion,
        errorCode: 'ERR_RULE_WRITE_FAILED',
        message: this.lastNote
      };
    }

    const reloaded: boolean = this.tryLoadFromKeys(
      ACTIVE_MANIFEST_KEY,
      ACTIVE_CN_DOMAINS_KEY,
      ACTIVE_CN_IP_KEY,
      ACTIVE_SERVICES_KEY,
      'active_sandbox'
    );
    if (!reloaded) {
      // Unexpected post-write read/verify failure -> automatic rollback to backup!
      return this.rollbackToPrevious('新规则包加载复检失败，已自动回滚至上一版本。');
    }

    this.lastNote = `规则包已更新至 v${this.cachedManifest?.packVersion ?? ''}（SHA-256 校验通过，上一版本已备份可回退）。`;
    return {
      ok: true,
      rolledBack: false,
      activeVersion: this.cachedManifest !== null ? this.cachedManifest.packVersion : '',
      errorCode: '',
      message: this.lastNote
    };
  }

  public rollbackToPrevious(reasonPrefix: string = '已手动回退至上一已校验规则版本。'): RulePackOpResult {
    const backupBundle: RulePackBundleInput | null = this.readBundleFromKeys(
      BACKUP_MANIFEST_KEY,
      BACKUP_CN_DOMAINS_KEY,
      BACKUP_CN_IP_KEY,
      BACKUP_SERVICES_KEY
    );
    if (backupBundle === null) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getStatus().activeVersion,
        errorCode: 'ERR_NO_BACKUP',
        message: '暂无可回退的历史规则备份版本。'
      };
    }
    const check: RulePackOpResult = this.validateBundle(backupBundle);
    if (!check.ok) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getStatus().activeVersion,
        errorCode: 'ERR_BACKUP_CORRUPT',
        message: `备份规则包校验失败：${check.message}`
      };
    }
    this.writeBundleToKeys(
      backupBundle,
      ACTIVE_MANIFEST_KEY,
      ACTIVE_CN_DOMAINS_KEY,
      ACTIVE_CN_IP_KEY,
      ACTIVE_SERVICES_KEY
    );
    this.tryLoadFromKeys(
      ACTIVE_MANIFEST_KEY,
      ACTIVE_CN_DOMAINS_KEY,
      ACTIVE_CN_IP_KEY,
      ACTIVE_SERVICES_KEY,
      'active_sandbox'
    );
    this.lastNote = `${reasonPrefix} 当前版本：v${this.getStatus().activeVersion}`;
    return {
      ok: true,
      rolledBack: true,
      activeVersion: this.getStatus().activeVersion,
      errorCode: '',
      message: this.lastNote
    };
  }

  public resetToBundledBaseline(): RulePackOpResult {
    if (this.bundledBaseline === null) {
      return {
        ok: false,
        rolledBack: false,
        activeVersion: this.getStatus().activeVersion,
        errorCode: 'ERR_NO_BUNDLED_BASELINE',
        message: '当前运行环境未注入打包内置规则基线。'
      };
    }
    return this.applyVerifiedUpdate(this.bundledBaseline);
  }

  public validateBundle(bundle: RulePackBundleInput): RulePackOpResult {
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

  private tryLoadFromKeys(
    manifestKey: string,
    cnDomKey: string,
    cnIpKey: string,
    svcKey: string,
    src: 'active_sandbox' | 'bundled_offline'
  ): boolean {
    const bundle: RulePackBundleInput | null = this.readBundleFromKeys(manifestKey, cnDomKey, cnIpKey, svcKey);
    if (bundle === null) {
      return false;
    }
    const check: RulePackOpResult = this.validateBundle(bundle);
    if (!check.ok) {
      return false;
    }
    try {
      this.cachedManifest = JSON.parse(bundle.manifestJson) as RulePackManifest;
      const cnDomDoc: PlainRuleSetDoc = JSON.parse(bundle.cnDomainsJson) as PlainRuleSetDoc;
      const cnIpDoc: PlainRuleSetDoc = JSON.parse(bundle.cnIpJson) as PlainRuleSetDoc;
      this.cachedServices = JSON.parse(bundle.serviceGroupsJson) as ServiceGroupsDocument;
      const firstDom: PlainRuleEntry = cnDomDoc.rules![0];
      this.cachedCnFull = Array.isArray(firstDom.domain) ? firstDom.domain : [];
      this.cachedCnSuffixes = Array.isArray(firstDom.domain_suffix) ? firstDom.domain_suffix : [];
      this.cachedCnCidrs = Array.isArray(cnIpDoc.rules![0].ip_cidr) ? cnIpDoc.rules![0].ip_cidr! : [];
      this.source = src;
      this.verifiedSha256 = true;
      this.lastNote = `已加载规则包 v${this.cachedManifest.packVersion}（SHA-256 校验通过）。`;
      return true;
    } catch (_err) {
      return false;
    }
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

  private writeBundleToKeys(
    bundle: RulePackBundleInput,
    manifestKey: string,
    cnDomKey: string,
    cnIpKey: string,
    svcKey: string
  ): boolean {
    const ok1: boolean = this.storage.writeTextAtomic(cnDomKey, bundle.cnDomainsJson);
    const ok2: boolean = this.storage.writeTextAtomic(cnIpKey, bundle.cnIpJson);
    const ok3: boolean = this.storage.writeTextAtomic(svcKey, bundle.serviceGroupsJson);
    const ok4: boolean = this.storage.writeTextAtomic(manifestKey, bundle.manifestJson);
    return ok1 && ok2 && ok3 && ok4;
  }

  private countServices(doc: ServiceGroupsDocument): number {
    let total: number = 0;
    for (let i = 0; i < doc.groups.length; i++) {
      total += doc.groups[i].services.length;
    }
    return total;
  }
}
