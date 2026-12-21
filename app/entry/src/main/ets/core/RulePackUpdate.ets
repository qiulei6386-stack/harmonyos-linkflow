import type { JsonStorageBackend } from './FileStorageBackend';
import { EncryptedBackupService } from './EncryptedBackupService';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';
import { RulePackManager } from './RulePackManager';
import type { RulePackBundleInput, RulePackOpResult, Sha256Hasher } from './RulePackManager';
import type { ServiceGroupDefinition, ServiceGroupsDocument, ServiceRuleItem } from './SmartRoutingRules';

/** Single-file pack the user imports or a trusted update source serves. */
export const RULE_PACK_ENVELOPE_KIND: string = 'linkflow-rule-pack';
export const RULE_PACK_ENVELOPE_FORMAT: number = 1;
/** The publisher signs exactly this prefix followed by the manifest text. */
export const RULE_PACK_SIGNED_PREFIX: string = 'linkflow-rule-pack-v1\n';
/** Key ID = first 16 hex chars of SHA-256 over this prefix plus the SPKI public key in Base64. */
export const RULE_PACK_PUBLISHER_ID_PREFIX: string = 'linkflow-rule-publisher:';
export const RULE_PACK_MAX_BYTES: number = 2 * 1024 * 1024;
export const RULE_PACK_MAX_FILE_BYTES: number = 1024 * 1024;
export const RULE_PACK_MAX_DOMAIN_RULES: number = 60000;
export const RULE_PACK_MAX_CIDR_RULES: number = 40000;
export const RULE_PACK_MAX_SERVICE_GROUPS: number = 64;
export const RULE_PACK_MAX_SERVICES: number = 2000;
export const RULE_PACK_MAX_SERVICE_RULES: number = 20000;
/** Rule features this app understands; a pack may ask for a newer engine and is then refused. */
export const RULE_ENGINE_VERSION: number = 1;
export const RULE_PACK_TRUST_STORAGE_KEY: string = 'linkflow_rule_pack_trust_v1.json';
export const RULE_PACK_MAX_PUBLISHERS: number = 4;
export const RULE_PACK_FILE_SUFFIXES: Array<string> = ['.json'];
export const RULE_PACK_MAX_URL_CHARS: number = 512;

// Rules broader than these would send (almost) everything direct or through one service rule.
const RULE_PACK_MIN_IPV4_PREFIX: number = 8;
const RULE_PACK_MIN_IPV6_PREFIX: number = 16;
const BROAD_SUFFIXES: Array<string> = [
  'com', 'net', 'org', 'info', 'biz', 'io', 'co', 'app', 'dev', 'me', 'xyz', 'top', 'cc', 'tv', 'ai',
  'us', 'uk', 'jp', 'kr', 'hk', 'tw', 'sg', 'de', 'fr', 'ru', 'edu', 'gov', 'mil', 'int', 'arpa',
  'local', 'localhost', 'lan', 'home', 'internal', 'onion'
];
const REQUIRED_FILES: Array<string> = ['cn_domains.json', 'cn_ip.json', 'service_groups.json'];
const ED25519_SPKI_PREFIX: string = 'MCowBQYDK2VwAyEA';
const ED25519_SPKI_B64_CHARS: number = 60;
const P256_SPKI_PREFIX: string = 'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE';
const P256_SPKI_B64_CHARS: number = 124;
const DOMAIN_RE: RegExp = /^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$/;
const BASE64_RE: RegExp = /^[A-Za-z0-9+/]+={0,2}$/;

export type RulePackSignatureAlgorithm = 'ed25519' | 'ecdsa-p256-sha256';

export interface RulePackPublisher {
  keyId: string;
  name: string;
  algorithm: RulePackSignatureAlgorithm;
  /** SPKI DER public key, Base64. */
  publicKeyBase64: string;
  /** Optional https address the user entered; only requested when the user taps "check". */
  updateUrl: string;
  addedAtMs: number;
}

export type RulePackTrustErrorCode =
  | ''
  | 'ERR_TRUST_NAME'
  | 'ERR_TRUST_ALGORITHM'
  | 'ERR_TRUST_KEY'
  | 'ERR_TRUST_URL'
  | 'ERR_TRUST_DUPLICATE'
  | 'ERR_TRUST_TOO_MANY'
  | 'ERR_TRUST_PERSIST'
  | 'ERR_TRUST_NOT_FOUND';

export interface RulePackTrustSaveResult {
  ok: boolean;
  errorCode: RulePackTrustErrorCode;
  /** What is really stored after the call. */
  publishers: Array<RulePackPublisher>;
}

/** Implemented with the system crypto service; the check itself never sees key material otherwise. */
export interface RulePackSignatureVerifier {
  verify(algorithm: string, publicKeyBase64: string, payloadUtf8: string, signatureBase64: string): Promise<boolean>;
}

export type RulePackCheckErrorCode =
  | ''
  | 'ERR_PACK_EMPTY'
  | 'ERR_PACK_TOO_LARGE'
  | 'ERR_PACK_NOT_TEXT'
  | 'ERR_PACK_READ'
  | 'ERR_PACK_PICKER'
  | 'ERR_PACK_NOT_JSON'
  | 'ERR_PACK_FORMAT'
  | 'ERR_PACK_FILE_TOO_LARGE'
  | 'ERR_PACK_NO_TRUSTED_PUBLISHER'
  | 'ERR_PACK_UNKNOWN_PUBLISHER'
  | 'ERR_PACK_SIGNATURE'
  | 'ERR_PACK_VERIFY_UNAVAILABLE'
  | 'ERR_PACK_INCOMPATIBLE'
  | 'ERR_PACK_SAME_VERSION'
  | 'ERR_PACK_NOT_NEWER'
  | 'ERR_PACK_INTEGRITY'
  | 'ERR_PACK_CONTENT'
  | 'ERR_PACK_TOO_MANY_RULES'
  | 'ERR_PACK_REMOVES_SERVICE';

export interface RulePackDiff {
  domainRulesBefore: number;
  domainRulesAfter: number;
  domainAdded: number;
  domainRemoved: number;
  cidrBefore: number;
  cidrAfter: number;
  cidrAdded: number;
  cidrRemoved: number;
  servicesBefore: number;
  servicesAfter: number;
  servicesAdded: Array<string>;
  servicesRemoved: Array<string>;
}

export interface RulePackCheckContext {
  publishers: Array<RulePackPublisher>;
  verifier: RulePackSignatureVerifier;
  activeVersion: string;
  activeCnFull: Array<string>;
  activeCnSuffixes: Array<string>;
  activeCnCidrs: Array<string>;
  activeServices: ServiceGroupsDocument;
  /** Services the user's split settings use (enabled, or bound to a dedicated node). */
  protectedServiceIds: Array<string>;
  /** `RulePackManager.validateBundle`: file hashes against the (signed) manifest and rule-set structure. */
  structureCheck: (bundle: RulePackBundleInput) => RulePackOpResult;
}

export interface RulePackPreview {
  ok: boolean;
  errorCode: RulePackCheckErrorCode;
  /** Narrower reason, e.g. the structure error code or the kind of bad rule. */
  detailCode: string;
  sourceLabel: string;
  publisherName: string;
  publisherKeyId: string;
  activeVersion: string;
  candidateVersion: string;
  builtAtUtc: string;
  diff: RulePackDiff | null;
  removedProtectedServices: Array<string>;
  /** Recheck the user's current service bindings against the verified candidate on confirmation. */
  verifiedServiceIds: Array<string>;
  /** Set only when every check passed. */
  bundle: RulePackBundleInput | null;
}

export type RulePackApplyErrorCode =
  | ''
  | 'ERR_PACK_NO_PREVIEW'
  | 'ERR_PACK_SESSION_ACTIVE'
  | 'ERR_PACK_STALE_PREVIEW'
  | 'ERR_PACK_APPLY_FAILED';

export interface RulePackApplyResult {
  ok: boolean;
  errorCode: RulePackApplyErrorCode;
  detailCode: string;
  activeVersion: string;
  rolledBack: boolean;
}

export interface RulePackBytesResult {
  ok: boolean;
  errorCode: RulePackCheckErrorCode;
  text: string;
  byteLength: number;
}

interface RulePackEnvelopeFile {
  name: string;
  content: string;
}

interface RulePackEnvelopeSignature {
  algorithm: string;
  keyId: string;
  value: string;
}

interface RulePackEnvelope {
  kind: string;
  formatVersion: number;
  manifest: string;
  files: Array<RulePackEnvelopeFile>;
  signature: RulePackEnvelopeSignature;
}

interface ManifestCompat {
  schemaVersion?: number;
  singBoxRuleSetVersion?: number;
  minEngineVersion?: number;
  packVersion?: string;
  builtAtUtc?: string;
}

interface PlainRuleEntryLike {
  domain?: Array<string>;
  domain_suffix?: Array<string>;
  ip_cidr?: Array<string>;
}

interface PlainRuleSetLike {
  version?: number;
  rules?: Array<PlainRuleEntryLike>;
}

interface RulePackTrustFile {
  version: number;
  publishers: Array<RulePackPublisher>;
}

interface ContentIssue {
  errorCode: RulePackCheckErrorCode;
  detailCode: string;
}

/**
 * The user's list of rule publishers whose signatures are accepted. Starts empty: the project ships no
 * publisher key and no update server. Every change is written at once; a failed write keeps the old list.
 */
export class RulePackTrustStore {
  private readonly storage: JsonStorageBackend;
  private readonly hasher: Sha256Hasher;
  private publishers: Array<RulePackPublisher> = [];

  public constructor(storage: JsonStorageBackend, hasher: Sha256Hasher) {
    this.storage = storage;
    this.hasher = hasher;
  }

  public static computeKeyId(hasher: Sha256Hasher, publicKeyBase64: string): string {
    return hasher.sha256Hex(`${RULE_PACK_PUBLISHER_ID_PREFIX}${publicKeyBase64.trim()}`).toLowerCase().substring(0, 16);
  }

  public static isSupportedAlgorithm(algorithm: string): boolean {
    return algorithm === 'ed25519' || algorithm === 'ecdsa-p256-sha256';
  }

  /** Shape check of an SPKI public key for the algorithm (the crypto service still parses it). */
  public static isValidPublicKey(algorithm: string, publicKeyBase64: string): boolean {
    const key: string = publicKeyBase64.trim();
    if (!BASE64_RE.test(key)) {
      return false;
    }
    if (algorithm === 'ed25519') {
      return key.length === ED25519_SPKI_B64_CHARS && key.startsWith(ED25519_SPKI_PREFIX);
    }
    if (algorithm === 'ecdsa-p256-sha256') {
      return key.length === P256_SPKI_B64_CHARS && key.startsWith(P256_SPKI_PREFIX);
    }
    return false;
  }

  public load(): Array<RulePackPublisher> {
    this.publishers = [];
    const raw: string | null = this.storage.readText(RULE_PACK_TRUST_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      return this.getPublishers();
    }
    let parsed: RulePackTrustFile | null = null;
    try {
      parsed = JSON.parse(raw) as RulePackTrustFile;
    } catch (_parseErr) {
      parsed = null;
    }
    if (parsed === null || typeof parsed !== 'object' || !Array.isArray(parsed.publishers)) {
      return this.getPublishers();
    }
    for (let i = 0; i < parsed.publishers.length && this.publishers.length < RULE_PACK_MAX_PUBLISHERS; i++) {
      const p: RulePackPublisher = parsed.publishers[i];
      if (p === null || typeof p !== 'object' || typeof p.name !== 'string' || typeof p.algorithm !== 'string' ||
        typeof p.publicKeyBase64 !== 'string') {
        continue;
      }
      const name: string = p.name.trim();
      const url: string = typeof p.updateUrl === 'string' ? p.updateUrl.trim() : '';
      if (name.length === 0 || name.length > 40 || !RulePackTrustStore.isSupportedAlgorithm(p.algorithm) ||
        !RulePackTrustStore.isValidPublicKey(p.algorithm, p.publicKeyBase64) ||
        (url.length > 0 && !RulePackUpdate.validateUpdateUrl(url))) {
        continue;
      }
      const keyId: string = RulePackTrustStore.computeKeyId(this.hasher, p.publicKeyBase64);
      if (this.findIndex(keyId) >= 0) {
        continue;
      }
      this.publishers.push({
        keyId: keyId,
        name: name,
        algorithm: p.algorithm as RulePackSignatureAlgorithm,
        publicKeyBase64: p.publicKeyBase64.trim(),
        updateUrl: url,
        addedAtMs: typeof p.addedAtMs === 'number' && Number.isFinite(p.addedAtMs) ? p.addedAtMs : 0
      });
    }
    return this.getPublishers();
  }

  public getPublishers(): Array<RulePackPublisher> {
    return this.publishers.map((p: RulePackPublisher): RulePackPublisher => RulePackTrustStore.copy(p));
  }

  public addPublisher(
    name: string,
    algorithm: string,
    publicKeyBase64: string,
    updateUrl: string,
    nowMs: number
  ): RulePackTrustSaveResult {
    const cleanName: string = name.trim();
    if (cleanName.length === 0 || cleanName.length > 40) {
      return this.result(false, 'ERR_TRUST_NAME');
    }
    if (!RulePackTrustStore.isSupportedAlgorithm(algorithm)) {
      return this.result(false, 'ERR_TRUST_ALGORITHM');
    }
    const key: string = publicKeyBase64.trim();
    if (!RulePackTrustStore.isValidPublicKey(algorithm, key)) {
      return this.result(false, 'ERR_TRUST_KEY');
    }
    const url: string = updateUrl.trim();
    if (url.length > 0 && !RulePackUpdate.validateUpdateUrl(url)) {
      return this.result(false, 'ERR_TRUST_URL');
    }
    const keyId: string = RulePackTrustStore.computeKeyId(this.hasher, key);
    if (this.findIndex(keyId) >= 0) {
      return this.result(false, 'ERR_TRUST_DUPLICATE');
    }
    if (this.publishers.length >= RULE_PACK_MAX_PUBLISHERS) {
      return this.result(false, 'ERR_TRUST_TOO_MANY');
    }
    const next: Array<RulePackPublisher> = this.getPublishers();
    next.push({
      keyId: keyId,
      name: cleanName,
      algorithm: algorithm as RulePackSignatureAlgorithm,
      publicKeyBase64: key,
      updateUrl: url,
      addedAtMs: nowMs
    });
    return this.save(next);
  }

  public removePublisher(keyId: string): RulePackTrustSaveResult {
    const idx: number = this.findIndex(keyId);
    if (idx < 0) {
      return this.result(false, 'ERR_TRUST_NOT_FOUND');
    }
    const next: Array<RulePackPublisher> = this.getPublishers();
    next.splice(idx, 1);
    return this.save(next);
  }

  private save(next: Array<RulePackPublisher>): RulePackTrustSaveResult {
    const file: RulePackTrustFile = { version: 1, publishers: next };
    if (!this.storage.writeTextAtomic(RULE_PACK_TRUST_STORAGE_KEY, JSON.stringify(file))) {
      return this.result(false, 'ERR_TRUST_PERSIST');
    }
    this.publishers = next.map((p: RulePackPublisher): RulePackPublisher => RulePackTrustStore.copy(p));
    return this.result(true, '');
  }

  private result(ok: boolean, errorCode: RulePackTrustErrorCode): RulePackTrustSaveResult {
    return { ok: ok, errorCode: errorCode, publishers: this.getPublishers() };
  }

  private findIndex(keyId: string): number {
    for (let i = 0; i < this.publishers.length; i++) {
      if (this.publishers[i].keyId === keyId) {
        return i;
      }
    }
    return -1;
  }

  private static copy(p: RulePackPublisher): RulePackPublisher {
    return {
      keyId: p.keyId,
      name: p.name,
      algorithm: p.algorithm,
      publicKeyBase64: p.publicKeyBase64,
      updateUrl: p.updateUrl,
      addedAtMs: p.addedAtMs
    };
  }
}

/**
 * Checks a rule pack before anything is replaced. Order: size and format, publisher signature over the
 * manifest (against a key the user trusts), compatibility and version, file hashes against the signed
 * manifest, rule content, the user's services, then the preview. Never requests anything.
 */
export class RulePackUpdate {
  public static decodePackBytes(bytes: Uint8Array | null): RulePackBytesResult {
    if (bytes === null) {
      return { ok: false, errorCode: 'ERR_PACK_READ', text: '', byteLength: 0 };
    }
    if (bytes.byteLength > RULE_PACK_MAX_BYTES) {
      return { ok: false, errorCode: 'ERR_PACK_TOO_LARGE', text: '', byteLength: bytes.byteLength };
    }
    let body: Uint8Array = bytes;
    if (body.byteLength >= 3 && body[0] === 0xef && body[1] === 0xbb && body[2] === 0xbf) {
      body = body.slice(3);
    }
    if (body.byteLength === 0) {
      return { ok: false, errorCode: 'ERR_PACK_EMPTY', text: '', byteLength: bytes.byteLength };
    }
    for (let i = 0; i < body.byteLength; i++) {
      if (body[i] === 0) {
        return { ok: false, errorCode: 'ERR_PACK_NOT_TEXT', text: '', byteLength: bytes.byteLength };
      }
    }
    const text: string | null = EncryptedBackupService.decodeUtf8(body);
    if (text === null) {
      return { ok: false, errorCode: 'ERR_PACK_NOT_TEXT', text: '', byteLength: bytes.byteLength };
    }
    if (text.trim().length === 0) {
      return { ok: false, errorCode: 'ERR_PACK_EMPTY', text: '', byteLength: bytes.byteLength };
    }
    return { ok: true, errorCode: '', text: text, byteLength: bytes.byteLength };
  }

  public static utf8ByteLength(text: string): number {
    return EncryptedBackupService.encodeUtf8(text).byteLength;
  }

  /** https only, no account in the address, no spaces, bounded length. */
  public static validateUpdateUrl(url: string): boolean {
    const u: string = url.trim();
    if (u.length === 0 || u.length > RULE_PACK_MAX_URL_CHARS || /\s/.test(u)) {
      return false;
    }
    if (!u.toLowerCase().startsWith('https://')) {
      return false;
    }
    const rest: string = u.substring('https://'.length);
    const end: number = RulePackUpdate.firstIndexOfAny(rest, ['/', '?', '#']);
    const authority: string = end >= 0 ? rest.substring(0, end) : rest;
    if (authority.length === 0 || authority.indexOf('@') >= 0) {
      return false;
    }
    return /^[A-Za-z0-9.-]+(:[0-9]{1,5})?$/.test(authority);
  }

  public static maskUrlHost(url: string): string {
    const u: string = url.trim();
    const lower: string = u.toLowerCase();
    const start: number = lower.startsWith('https://') ? 'https://'.length : (lower.startsWith('http://') ? 'http://'.length : 0);
    const rest: string = u.substring(start);
    const end: number = RulePackUpdate.firstIndexOfAny(rest, ['/', '?', '#']);
    let host: string = end >= 0 ? rest.substring(0, end) : rest;
    const at: number = host.lastIndexOf('@');
    if (at >= 0) {
      host = host.substring(at + 1);
    }
    const colon: number = host.indexOf(':');
    if (colon >= 0) {
      host = host.substring(0, colon);
    }
    return host.toLowerCase();
  }

  /** Enabled services plus services bound to a dedicated node: a new pack must keep them all. */
  public static collectProtectedServiceIds(
    enabledServiceIds: Array<string>,
    boundServiceIds: Array<string>,
    overrideServiceIds: Array<string>
  ): Array<string> {
    const set: Set<string> = new Set<string>();
    const add = (list: Array<string>): void => {
      for (let i = 0; i < list.length; i++) {
        const id: string = list[i].trim();
        if (id.length > 0) {
          set.add(id);
        }
      }
    };
    add(enabledServiceIds);
    add(boundServiceIds);
    add(overrideServiceIds);
    const out: Array<string> = [];
    set.forEach((id: string) => {
      out.push(id);
    });
    out.sort();
    return out;
  }

  public static async checkPackText(
    text: string,
    byteLength: number,
    sourceLabel: string,
    ctx: RulePackCheckContext
  ): Promise<RulePackPreview> {
    if (byteLength > RULE_PACK_MAX_BYTES) {
      return RulePackUpdate.failure('ERR_PACK_TOO_LARGE', '', sourceLabel, ctx.activeVersion);
    }
    if (text.trim().length === 0) {
      return RulePackUpdate.failure('ERR_PACK_EMPTY', '', sourceLabel, ctx.activeVersion);
    }
    let env: RulePackEnvelope | null = null;
    try {
      env = JSON.parse(text) as RulePackEnvelope;
    } catch (_parseErr) {
      return RulePackUpdate.failure('ERR_PACK_NOT_JSON', '', sourceLabel, ctx.activeVersion);
    }
    if (
      env === null || typeof env !== 'object' || env.kind !== RULE_PACK_ENVELOPE_KIND ||
      env.formatVersion !== RULE_PACK_ENVELOPE_FORMAT || typeof env.manifest !== 'string' ||
      !Array.isArray(env.files) || env.signature === null || typeof env.signature !== 'object'
    ) {
      return RulePackUpdate.failure('ERR_PACK_FORMAT', '', sourceLabel, ctx.activeVersion);
    }
    const contents: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < env.files.length; i++) {
      const f: RulePackEnvelopeFile = env.files[i];
      if (f === null || typeof f !== 'object' || typeof f.name !== 'string' || typeof f.content !== 'string' ||
        REQUIRED_FILES.indexOf(f.name) < 0 || contents.has(f.name)) {
        return RulePackUpdate.failure('ERR_PACK_FORMAT', 'files', sourceLabel, ctx.activeVersion);
      }
      contents.set(f.name, f.content);
    }
    if (contents.size !== REQUIRED_FILES.length) {
      return RulePackUpdate.failure('ERR_PACK_FORMAT', 'files', sourceLabel, ctx.activeVersion);
    }
    if (RulePackUpdate.utf8ByteLength(env.manifest) > RULE_PACK_MAX_FILE_BYTES) {
      return RulePackUpdate.failure('ERR_PACK_FILE_TOO_LARGE', 'manifest.json', sourceLabel, ctx.activeVersion);
    }
    for (let i = 0; i < REQUIRED_FILES.length; i++) {
      const c: string = contents.get(REQUIRED_FILES[i]) ?? '';
      if (RulePackUpdate.utf8ByteLength(c) > RULE_PACK_MAX_FILE_BYTES) {
        return RulePackUpdate.failure('ERR_PACK_FILE_TOO_LARGE', REQUIRED_FILES[i], sourceLabel, ctx.activeVersion);
      }
    }

    // Origin: only a signature by a publisher the user added counts. The hashes in the manifest are
    // checked later and only prove that the files belong to this (signed) manifest.
    if (ctx.publishers.length === 0) {
      return RulePackUpdate.failure('ERR_PACK_NO_TRUSTED_PUBLISHER', '', sourceLabel, ctx.activeVersion);
    }
    const sig: RulePackEnvelopeSignature = env.signature;
    let publisher: RulePackPublisher | null = null;
    for (let i = 0; i < ctx.publishers.length; i++) {
      if (typeof sig.keyId === 'string' && ctx.publishers[i].keyId === sig.keyId) {
        publisher = ctx.publishers[i];
        break;
      }
    }
    if (publisher === null) {
      return RulePackUpdate.failure('ERR_PACK_UNKNOWN_PUBLISHER', '', sourceLabel, ctx.activeVersion);
    }
    if (typeof sig.value !== 'string' || sig.value.length === 0 || sig.algorithm !== publisher.algorithm) {
      return RulePackUpdate.failure('ERR_PACK_SIGNATURE', '', sourceLabel, ctx.activeVersion);
    }
    let verified: boolean = false;
    try {
      verified = await ctx.verifier.verify(
        publisher.algorithm,
        publisher.publicKeyBase64,
        `${RULE_PACK_SIGNED_PREFIX}${env.manifest}`,
        sig.value
      );
    } catch (_verifyErr) {
      return RulePackUpdate.failure('ERR_PACK_VERIFY_UNAVAILABLE', '', sourceLabel, ctx.activeVersion);
    }
    if (verified !== true) {
      return RulePackUpdate.failure('ERR_PACK_SIGNATURE', '', sourceLabel, ctx.activeVersion);
    }

    let manifest: ManifestCompat | null = null;
    try {
      manifest = JSON.parse(env.manifest) as ManifestCompat;
    } catch (_manifestErr) {
      manifest = null;
    }
    if (manifest === null || typeof manifest !== 'object') {
      return RulePackUpdate.failure('ERR_PACK_FORMAT', 'manifest.json', sourceLabel, ctx.activeVersion);
    }
    const minEngine: number = typeof manifest.minEngineVersion === 'number' ? manifest.minEngineVersion : 1;
    const candidateVersion: string = typeof manifest.packVersion === 'string' ? manifest.packVersion.trim() : '';
    if (manifest.schemaVersion !== 1 || manifest.singBoxRuleSetVersion !== 3 || minEngine > RULE_ENGINE_VERSION ||
      candidateVersion.length === 0) {
      return RulePackUpdate.failure('ERR_PACK_INCOMPATIBLE', '', sourceLabel, ctx.activeVersion);
    }
    const cmp: number = RulePackManager.comparePackVersions(candidateVersion, ctx.activeVersion);
    if (cmp === 0) {
      return RulePackUpdate.failure('ERR_PACK_SAME_VERSION', candidateVersion, sourceLabel, ctx.activeVersion);
    }
    if (cmp < 0) {
      return RulePackUpdate.failure('ERR_PACK_NOT_NEWER', candidateVersion, sourceLabel, ctx.activeVersion);
    }

    const bundle: RulePackBundleInput = {
      manifestJson: env.manifest,
      cnDomainsJson: contents.get('cn_domains.json') ?? '',
      cnIpJson: contents.get('cn_ip.json') ?? '',
      serviceGroupsJson: contents.get('service_groups.json') ?? ''
    };
    const structure: RulePackOpResult = ctx.structureCheck(bundle);
    if (!structure.ok) {
      return RulePackUpdate.failure('ERR_PACK_INTEGRITY', structure.errorCode, sourceLabel, ctx.activeVersion);
    }

    let domainsDoc: PlainRuleSetLike;
    let ipDoc: PlainRuleSetLike;
    let svcDoc: ServiceGroupsDocument;
    try {
      domainsDoc = JSON.parse(bundle.cnDomainsJson) as PlainRuleSetLike;
      ipDoc = JSON.parse(bundle.cnIpJson) as PlainRuleSetLike;
      svcDoc = JSON.parse(bundle.serviceGroupsJson) as ServiceGroupsDocument;
    } catch (_docErr) {
      return RulePackUpdate.failure('ERR_PACK_INTEGRITY', 'ERR_RULE_JSON_PARSE', sourceLabel, ctx.activeVersion);
    }
    const issue: ContentIssue | null = RulePackUpdate.checkContent(domainsDoc, ipDoc, svcDoc);
    if (issue !== null) {
      return RulePackUpdate.failure(issue.errorCode, issue.detailCode, sourceLabel, ctx.activeVersion);
    }

    const newServiceIds: Set<string> = new Set<string>();
    RulePackUpdate.forEachService(svcDoc, (item: ServiceRuleItem) => {
      newServiceIds.add(item.id);
    });
    const missing: Array<string> = [];
    for (let i = 0; i < ctx.protectedServiceIds.length; i++) {
      if (!newServiceIds.has(ctx.protectedServiceIds[i])) {
        missing.push(RulePackUpdate.serviceTitle(ctx.activeServices, ctx.protectedServiceIds[i]));
      }
    }
    if (missing.length > 0) {
      const blocked: RulePackPreview = RulePackUpdate.failure('ERR_PACK_REMOVES_SERVICE', '', sourceLabel, ctx.activeVersion);
      blocked.removedProtectedServices = missing;
      return blocked;
    }

    return {
      ok: true,
      errorCode: '',
      detailCode: '',
      sourceLabel: sourceLabel,
      publisherName: publisher.name,
      publisherKeyId: publisher.keyId,
      activeVersion: ctx.activeVersion,
      candidateVersion: candidateVersion,
      builtAtUtc: typeof manifest.builtAtUtc === 'string' ? manifest.builtAtUtc.substring(0, 32) : '',
      diff: RulePackUpdate.computeDiff(ctx, domainsDoc, ipDoc, svcDoc),
      removedProtectedServices: [],
      verifiedServiceIds: Array.from(newServiceIds),
      bundle: bundle
    };
  }

  /** Rules are replaced only while no session runs, so the running connection keeps its rules. */
  public static gateRuleReplacement(sessionActive: boolean): RulePackApplyErrorCode {
    return sessionActive ? 'ERR_PACK_SESSION_ACTIVE' : '';
  }

  /**
   * The manager writes and verifies all four files in a fresh slot, then switches the pointer.
   * The previous active slot remains untouched as the backup.
   */
  public static applyPreview(
    preview: RulePackPreview | null,
    manager: RulePackManager,
    sessionActive: boolean,
    publishers: Array<RulePackPublisher>,
    protectedServiceIds: Array<string>
  ): RulePackApplyResult {
    const current: string = manager.getStatus().activeVersion;
    if (preview === null || !preview.ok || preview.bundle === null) {
      return { ok: false, errorCode: 'ERR_PACK_NO_PREVIEW', detailCode: '', activeVersion: current, rolledBack: false };
    }
    const gate: RulePackApplyErrorCode = RulePackUpdate.gateRuleReplacement(sessionActive);
    if (gate.length > 0) {
      return { ok: false, errorCode: gate, detailCode: '', activeVersion: current, rolledBack: false };
    }
    // The user may have removed the signer or bound a service after checking the file.
    const signerId: string = preview.publisherKeyId;
    const services: Set<string> = new Set<string>(preview.verifiedServiceIds);
    if (current !== preview.activeVersion ||
      !publishers.some((p: RulePackPublisher): boolean => p.keyId === signerId) ||
      protectedServiceIds.some((id: string): boolean => !services.has(id))) {
      return { ok: false, errorCode: 'ERR_PACK_STALE_PREVIEW', detailCode: '', activeVersion: current, rolledBack: false };
    }
    const op: RulePackOpResult = manager.applyVerifiedUpdate(preview.bundle);
    if (!op.ok) {
      return {
        ok: false,
        errorCode: 'ERR_PACK_APPLY_FAILED',
        detailCode: op.errorCode,
        activeVersion: manager.getStatus().activeVersion,
        rolledBack: op.rolledBack
      };
    }
    return { ok: true, errorCode: '', detailCode: '', activeVersion: op.activeVersion, rolledBack: false };
  }

  public static describePreview(preview: RulePackPreview, bundle: LocalizedStringsBundle): Array<string> {
    const fill = (template: string, names: Array<string>, values: Array<string>): string =>
      LocaleManager.fillTemplate(template, names, values);
    const lines: Array<string> = [];
    lines.push(fill(
      bundle.rulePackPreviewVersion,
      ['from', 'to', 'built'],
      [preview.activeVersion, preview.candidateVersion, preview.builtAtUtc.length > 0 ? preview.builtAtUtc : '—']
    ));
    lines.push(fill(bundle.rulePackPreviewPublisher, ['name', 'key'], [preview.publisherName, preview.publisherKeyId]));
    const d: RulePackDiff | null = preview.diff;
    if (d !== null) {
      lines.push(fill(
        bundle.rulePackPreviewDomains,
        ['before', 'after', 'added', 'removed'],
        [String(d.domainRulesBefore), String(d.domainRulesAfter), String(d.domainAdded), String(d.domainRemoved)]
      ));
      lines.push(fill(
        bundle.rulePackPreviewCidrs,
        ['before', 'after', 'added', 'removed'],
        [String(d.cidrBefore), String(d.cidrAfter), String(d.cidrAdded), String(d.cidrRemoved)]
      ));
      lines.push(fill(
        bundle.rulePackPreviewServices,
        ['before', 'after', 'added', 'removed'],
        [String(d.servicesBefore), String(d.servicesAfter), String(d.servicesAdded.length), String(d.servicesRemoved.length)]
      ));
      if (d.servicesAdded.length > 0) {
        lines.push(fill(bundle.rulePackPreviewServicesAdded, ['list'], [RulePackUpdate.joinNames(d.servicesAdded, bundle)]));
      }
      if (d.servicesRemoved.length > 0) {
        lines.push(fill(bundle.rulePackPreviewServicesRemoved, ['list'], [RulePackUpdate.joinNames(d.servicesRemoved, bundle)]));
      }
    }
    lines.push(bundle.rulePackPreviewKeeps);
    lines.push(bundle.rulePackPreviewEffect);
    return lines;
  }

  public static describeError(
    code: string,
    version: string,
    serviceTitles: Array<string>,
    httpStatus: number,
    bundle: LocalizedStringsBundle
  ): string {
    const fill = (template: string, names: Array<string>, values: Array<string>): string =>
      LocaleManager.fillTemplate(template, names, values);
    switch (code) {
      case 'ERR_PACK_EMPTY':
        return bundle.rulePackErrEmpty;
      case 'ERR_PACK_TOO_LARGE':
        return bundle.rulePackErrTooLarge;
      case 'ERR_PACK_NOT_TEXT':
        return bundle.rulePackErrNotText;
      case 'ERR_PACK_NOT_JSON':
      case 'ERR_PACK_FORMAT':
        return bundle.rulePackErrFormat;
      case 'ERR_PACK_FILE_TOO_LARGE':
        return bundle.rulePackErrFileTooLarge;
      case 'ERR_PACK_NO_TRUSTED_PUBLISHER':
        return bundle.rulePackErrNoTrust;
      case 'ERR_PACK_UNKNOWN_PUBLISHER':
        return bundle.rulePackErrUnknownPublisher;
      case 'ERR_PACK_SIGNATURE':
        return bundle.rulePackErrSignature;
      case 'ERR_PACK_VERIFY_UNAVAILABLE':
        return bundle.rulePackErrVerifyUnavailable;
      case 'ERR_PACK_INCOMPATIBLE':
        return bundle.rulePackErrIncompatible;
      case 'ERR_PACK_SAME_VERSION':
        return fill(bundle.rulePackErrSameVersion, ['ver'], [version]);
      case 'ERR_PACK_NOT_NEWER':
        return bundle.rulePackErrNotNewer;
      case 'ERR_PACK_INTEGRITY':
        return bundle.rulePackErrIntegrity;
      case 'ERR_PACK_CONTENT':
        return bundle.rulePackErrContent;
      case 'ERR_PACK_TOO_MANY_RULES':
        return bundle.rulePackErrTooMany;
      case 'ERR_PACK_REMOVES_SERVICE':
        return fill(bundle.rulePackErrRemovesService, ['list'], [RulePackUpdate.joinNames(serviceTitles, bundle)]);
      case 'ERR_PACK_SESSION_ACTIVE':
        return bundle.rulePackNeedDisconnect;
      case 'ERR_PACK_STALE_PREVIEW':
        return bundle.rulePackErrStale;
      case 'ERR_PACK_NO_PREVIEW':
        return bundle.rulePackErrNoPreview;
      case 'ERR_PACK_APPLY_FAILED':
        return bundle.rulePackErrApplyFailed;
      case 'ERR_PACK_PICKER':
        return bundle.rulePackErrPicker;
      case 'ERR_PACK_READ':
        return bundle.rulePackErrRead;
      case 'ERR_PACK_FETCH_URL':
        return bundle.rulePackErrFetchUrl;
      case 'ERR_PACK_FETCH_REDIRECT':
        return bundle.rulePackErrFetchRedirect;
      case 'ERR_PACK_FETCH_HTTP':
        return fill(bundle.rulePackErrFetchHttp, ['code'], [String(httpStatus)]);
      case 'ERR_PACK_FETCH_NETWORK':
        return bundle.rulePackErrFetchNetwork;
      case 'ERR_TRUST_NAME':
        return bundle.rulePackErrTrustName;
      case 'ERR_TRUST_ALGORITHM':
        return bundle.rulePackErrTrustAlgorithm;
      case 'ERR_TRUST_KEY':
        return bundle.rulePackErrTrustKey;
      case 'ERR_TRUST_URL':
        return bundle.rulePackErrTrustUrl;
      case 'ERR_TRUST_DUPLICATE':
        return bundle.rulePackErrTrustDuplicate;
      case 'ERR_TRUST_TOO_MANY':
        return LocaleManager.fillCount(bundle.rulePackErrTrustTooMany, RULE_PACK_MAX_PUBLISHERS);
      case 'ERR_TRUST_PERSIST':
        return bundle.rulePackErrTrustPersist;
      case 'ERR_TRUST_NOT_FOUND':
        return bundle.rulePackErrTrustNotFound;
      default:
        return bundle.rulePackErrApplyFailed;
    }
  }

  private static failure(
    code: RulePackCheckErrorCode,
    detail: string,
    sourceLabel: string,
    activeVersion: string
  ): RulePackPreview {
    return {
      ok: false,
      errorCode: code,
      detailCode: detail,
      sourceLabel: sourceLabel,
      publisherName: '',
      publisherKeyId: '',
      activeVersion: activeVersion,
      candidateVersion: '',
      builtAtUtc: '',
      diff: null,
      removedProtectedServices: [],
      verifiedServiceIds: [],
      bundle: null
    };
  }

  private static checkContent(
    domainsDoc: PlainRuleSetLike,
    ipDoc: PlainRuleSetLike,
    svcDoc: ServiceGroupsDocument
  ): ContentIssue | null {
    // One rule entry per file: the route predictor and sing-box then read exactly the same lists.
    if (!Array.isArray(domainsDoc.rules) || domainsDoc.rules.length !== 1 ||
      !Array.isArray(ipDoc.rules) || ipDoc.rules.length !== 1 ||
      !RulePackManager.isPreviewableCnEntry(domainsDoc.rules[0], true) ||
      !RulePackManager.isPreviewableCnEntry(ipDoc.rules[0], false)) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'rules_layout' };
    }
    const dom: PlainRuleEntryLike = domainsDoc.rules[0];
    const full: Array<string> = Array.isArray(dom.domain) ? dom.domain : [];
    const suffixes: Array<string> = Array.isArray(dom.domain_suffix) ? dom.domain_suffix : [];
    if (full.length + suffixes.length > RULE_PACK_MAX_DOMAIN_RULES) {
      return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'domains' };
    }
    const fullIssue: string = RulePackUpdate.checkDomainList(full, false);
    if (fullIssue.length > 0) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: fullIssue };
    }
    const suffixIssue: string = RulePackUpdate.checkDomainList(suffixes, true);
    if (suffixIssue.length > 0) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: suffixIssue };
    }
    const cidrs: Array<string> = Array.isArray(ipDoc.rules[0].ip_cidr) ? ipDoc.rules[0].ip_cidr : [];
    if (cidrs.length > RULE_PACK_MAX_CIDR_RULES) {
      return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'cidrs' };
    }
    const cidrIssue: string = RulePackUpdate.checkCidrList(cidrs);
    if (cidrIssue.length > 0) {
      return { errorCode: 'ERR_PACK_CONTENT', detailCode: cidrIssue };
    }
    if (!Array.isArray(svcDoc.groups) || svcDoc.groups.length > RULE_PACK_MAX_SERVICE_GROUPS) {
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
        if (serviceCount > RULE_PACK_MAX_SERVICES) {
          return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'services' };
        }
        if (item === null || typeof item !== 'object' || typeof item.id !== 'string' || item.id.trim().length === 0 ||
          !Array.isArray(item.domains) || !Array.isArray(item.domainSuffixes) || !Array.isArray(item.ipCidrs)) {
          return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'bad_service' };
        }
        if (ids.has(item.id)) {
          return { errorCode: 'ERR_PACK_CONTENT', detailCode: 'duplicate_service' };
        }
        ids.add(item.id);
        serviceRules += item.domains.length + item.domainSuffixes.length + item.ipCidrs.length;
        if (serviceRules > RULE_PACK_MAX_SERVICE_RULES) {
          return { errorCode: 'ERR_PACK_TOO_MANY_RULES', detailCode: 'service_rules' };
        }
        const itemIssues: Array<string> = [
          RulePackUpdate.checkDomainList(item.domains, false),
          RulePackUpdate.checkDomainList(item.domainSuffixes, true),
          RulePackUpdate.checkCidrList(item.ipCidrs)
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
      if (typeof d !== 'string' || d.length === 0 || d.length > 253 || !DOMAIN_RE.test(d)) {
        return 'bad_domain';
      }
      if (isSuffix && BROAD_SUFFIXES.indexOf(d) >= 0) {
        return 'broad_suffix';
      }
    }
    return '';
  }

  private static checkCidrList(list: Array<string>): string {
    for (let i = 0; i < list.length; i++) {
      const c: string = list[i];
      if (typeof c !== 'string') {
        return 'bad_cidr';
      }
      const slash: number = c.indexOf('/');
      if (slash <= 0 || slash !== c.lastIndexOf('/')) {
        return 'bad_cidr';
      }
      const addr: string = c.substring(0, slash);
      const prefixText: string = c.substring(slash + 1);
      if (!/^[0-9]{1,3}$/.test(prefixText)) {
        return 'bad_cidr';
      }
      const prefix: number = parseInt(prefixText, 10);
      if (addr.indexOf(':') >= 0) {
        if (prefix > 128 || !RulePackUpdate.isIpv6(addr)) {
          return 'bad_cidr';
        }
        if (prefix < RULE_PACK_MIN_IPV6_PREFIX) {
          return 'broad_cidr';
        }
      } else {
        if (prefix > 32 || !RulePackUpdate.isIpv4(addr)) {
          return 'bad_cidr';
        }
        if (prefix < RULE_PACK_MIN_IPV4_PREFIX) {
          return 'broad_cidr';
        }
      }
    }
    return '';
  }

  private static isIpv4(addr: string): boolean {
    const parts: Array<string> = addr.split('.');
    if (parts.length !== 4) {
      return false;
    }
    for (let i = 0; i < parts.length; i++) {
      if (!/^[0-9]{1,3}$/.test(parts[i]) || parseInt(parts[i], 10) > 255) {
        return false;
      }
    }
    return true;
  }

  private static isIpv6(addr: string): boolean {
    if (addr.length < 2 || addr.length > 39) {
      return false;
    }
    const doubleAt: number = addr.indexOf('::');
    if (doubleAt >= 0 && addr.indexOf('::', doubleAt + 1) >= 0) {
      return false;
    }
    const groups: Array<string> = [];
    if (doubleAt >= 0) {
      const head: string = addr.substring(0, doubleAt);
      const tail: string = addr.substring(doubleAt + 2);
      const headParts: Array<string> = head.length > 0 ? head.split(':') : [];
      const tailParts: Array<string> = tail.length > 0 ? tail.split(':') : [];
      if (headParts.length + tailParts.length > 7) {
        return false;
      }
      for (let i = 0; i < headParts.length; i++) {
        groups.push(headParts[i]);
      }
      for (let i = 0; i < tailParts.length; i++) {
        groups.push(tailParts[i]);
      }
    } else {
      const parts: Array<string> = addr.split(':');
      if (parts.length !== 8) {
        return false;
      }
      for (let i = 0; i < parts.length; i++) {
        groups.push(parts[i]);
      }
    }
    for (let i = 0; i < groups.length; i++) {
      if (!/^[0-9a-fA-F]{1,4}$/.test(groups[i])) {
        return false;
      }
    }
    return true;
  }

  private static computeDiff(
    ctx: RulePackCheckContext,
    domainsDoc: PlainRuleSetLike,
    ipDoc: PlainRuleSetLike,
    svcDoc: ServiceGroupsDocument
  ): RulePackDiff {
    const before: Set<string> = new Set<string>();
    for (let i = 0; i < ctx.activeCnFull.length; i++) {
      before.add(`f:${ctx.activeCnFull[i]}`);
    }
    for (let i = 0; i < ctx.activeCnSuffixes.length; i++) {
      before.add(`s:${ctx.activeCnSuffixes[i]}`);
    }
    const after: Set<string> = new Set<string>();
    const dom: PlainRuleEntryLike = domainsDoc.rules !== undefined ? domainsDoc.rules[0] : {};
    const full: Array<string> = Array.isArray(dom.domain) ? dom.domain : [];
    const suffixes: Array<string> = Array.isArray(dom.domain_suffix) ? dom.domain_suffix : [];
    for (let i = 0; i < full.length; i++) {
      after.add(`f:${full[i]}`);
    }
    for (let i = 0; i < suffixes.length; i++) {
      after.add(`s:${suffixes[i]}`);
    }
    const cidrBefore: Set<string> = new Set<string>(ctx.activeCnCidrs);
    const ipEntry: PlainRuleEntryLike = ipDoc.rules !== undefined ? ipDoc.rules[0] : {};
    const cidrAfter: Set<string> = new Set<string>(Array.isArray(ipEntry.ip_cidr) ? ipEntry.ip_cidr : []);

    const oldIds: Set<string> = new Set<string>();
    RulePackUpdate.forEachService(ctx.activeServices, (item: ServiceRuleItem) => {
      oldIds.add(item.id);
    });
    const newIds: Set<string> = new Set<string>();
    const added: Array<string> = [];
    RulePackUpdate.forEachService(svcDoc, (item: ServiceRuleItem) => {
      newIds.add(item.id);
      if (!oldIds.has(item.id)) {
        added.push(typeof item.titleZh === 'string' && item.titleZh.length > 0 ? item.titleZh : item.id);
      }
    });
    const removed: Array<string> = [];
    RulePackUpdate.forEachService(ctx.activeServices, (item: ServiceRuleItem) => {
      if (!newIds.has(item.id)) {
        removed.push(typeof item.titleZh === 'string' && item.titleZh.length > 0 ? item.titleZh : item.id);
      }
    });
    return {
      domainRulesBefore: before.size,
      domainRulesAfter: after.size,
      domainAdded: RulePackUpdate.countMissingFrom(after, before),
      domainRemoved: RulePackUpdate.countMissingFrom(before, after),
      cidrBefore: cidrBefore.size,
      cidrAfter: cidrAfter.size,
      cidrAdded: RulePackUpdate.countMissingFrom(cidrAfter, cidrBefore),
      cidrRemoved: RulePackUpdate.countMissingFrom(cidrBefore, cidrAfter),
      servicesBefore: oldIds.size,
      servicesAfter: newIds.size,
      servicesAdded: added,
      servicesRemoved: removed
    };
  }

  /** Entries of `a` that are not in `b`. */
  private static countMissingFrom(a: Set<string>, b: Set<string>): number {
    let n: number = 0;
    a.forEach((v: string) => {
      if (!b.has(v)) {
        n += 1;
      }
    });
    return n;
  }

  private static forEachService(doc: ServiceGroupsDocument, cb: (item: ServiceRuleItem) => void): void {
    if (doc === null || typeof doc !== 'object' || !Array.isArray(doc.groups)) {
      return;
    }
    for (let g = 0; g < doc.groups.length; g++) {
      const group: ServiceGroupDefinition = doc.groups[g];
      if (group === null || typeof group !== 'object' || !Array.isArray(group.services)) {
        continue;
      }
      for (let s = 0; s < group.services.length; s++) {
        const item: ServiceRuleItem = group.services[s];
        if (item !== null && typeof item === 'object' && typeof item.id === 'string') {
          cb(item);
        }
      }
    }
  }

  private static serviceTitle(doc: ServiceGroupsDocument, serviceId: string): string {
    let title: string = serviceId;
    RulePackUpdate.forEachService(doc, (item: ServiceRuleItem) => {
      if (item.id === serviceId && typeof item.titleZh === 'string' && item.titleZh.length > 0) {
        title = item.titleZh;
      }
    });
    return title;
  }

  private static joinNames(names: Array<string>, bundle: LocalizedStringsBundle): string {
    const sep: string = bundle.locale === 'en' ? ', ' : '、';
    const shown: Array<string> = names.slice(0, 6);
    const more: string = names.length > shown.length ? (bundle.locale === 'en' ? ', …' : '…') : '';
    return `${shown.join(sep)}${more}`;
  }

  private static firstIndexOfAny(text: string, chars: Array<string>): number {
    let best: number = -1;
    for (let i = 0; i < chars.length; i++) {
      const idx: number = text.indexOf(chars[i]);
      if (idx >= 0 && (best < 0 || idx < best)) {
        best = idx;
      }
    }
    return best;
  }
}
