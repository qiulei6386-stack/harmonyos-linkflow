export type QuotaHealthLevel = 'unknown' | 'normal' | 'low' | 'exhausted';
export type ExpiryHealthLevel = 'unknown' | 'valid' | 'expiring_soon' | 'expired';

export interface SubscriptionQuotaInput {
  uploadBytes?: number;
  downloadBytes?: number;
  totalBytes?: number;
  expireAtSec?: number;
}

export interface SubscriptionQuotaEvaluation {
  hasQuotaData: boolean;
  hasUsedData: boolean;
  usedBytes: number;
  totalBytes: number;
  /** Remaining bytes (>= 0) ONLY when BOTH totalBytes > 0 AND at least one usage field is genuinely present; -1 when unknown. */
  remainingBytes: number;
  usedPercent: number;
  remainingPercent: number;
  quotaStatus: QuotaHealthLevel;
  expiryStatus: ExpiryHealthLevel;
  daysUntilExpire: number;
  summaryLineZh: string;
  warningBadgeZh: string;
  hasWarning: boolean;
}

const ONE_GIB_BYTES: number = 1024 * 1024 * 1024;
const ONE_DAY_MS: number = 24 * 60 * 60 * 1000;
const EXPIRING_SOON_DAYS: number = 7;
const LOW_QUOTA_PERCENT_THRESHOLD: number = 10;

/**
 * Honest subscription quota, remaining-allowance, and expiry evaluator.
 *
 * Honesty guarantees:
 * - NEVER treats missing `uploadBytes` / `downloadBytes` or missing `totalBytes` as 0 to infer full remaining quota!
 * - Explicitly reports `unknown` ("剩余流量未知") whenever provider headers omit usage or total fields.
 * - Flags low remaining allowance (<= 10% or <= 1 GiB), exhausted quota, expiring soon (<= 7 days), and expired.
 */
export class SubscriptionQuotaEvaluator {
  public static formatBytes(bytes: number): string {
    if (bytes < 0 || !Number.isFinite(bytes)) {
      return '未知';
    }
    if (bytes < 1024) {
      return `${Math.round(bytes)} B`;
    }
    if (bytes < 1024 * 1024) {
      return `${(bytes / 1024).toFixed(1)} KB`;
    }
    if (bytes < ONE_GIB_BYTES) {
      return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    }
    return `${(bytes / ONE_GIB_BYTES).toFixed(2)} GB`;
  }

  public static evaluate(input: SubscriptionQuotaInput, nowMs: number = Date.now()): SubscriptionQuotaEvaluation {
    const hasUpload: boolean = typeof input.uploadBytes === 'number' && Number.isFinite(input.uploadBytes) && input.uploadBytes >= 0;
    const hasDownload: boolean = typeof input.downloadBytes === 'number' && Number.isFinite(input.downloadBytes) && input.downloadBytes >= 0;
    const hasTotal: boolean = typeof input.totalBytes === 'number' && Number.isFinite(input.totalBytes) && input.totalBytes > 0;
    const hasUsed: boolean = hasUpload || hasDownload;

    const usedBytes: number = hasUsed
      ? (hasUpload ? (input.uploadBytes as number) : 0) + (hasDownload ? (input.downloadBytes as number) : 0)
      : -1;
    const totalBytes: number = hasTotal ? (input.totalBytes as number) : -1;

    let remainingBytes: number = -1;
    let usedPercent: number = -1;
    let remainingPercent: number = -1;
    let quotaStatus: QuotaHealthLevel = 'unknown';

    // Strictly require BOTH valid total AND real usage field before computing remaining quota!
    if (hasTotal && hasUsed) {
      remainingBytes = Math.max(0, totalBytes - usedBytes);
      usedPercent = Math.min(100, Math.max(0, Math.round((usedBytes / totalBytes) * 100)));
      remainingPercent = Math.max(0, 100 - usedPercent);
      if (remainingBytes <= 0) {
        quotaStatus = 'exhausted';
      } else if (remainingPercent <= LOW_QUOTA_PERCENT_THRESHOLD || remainingBytes <= ONE_GIB_BYTES) {
        quotaStatus = 'low';
      } else {
        quotaStatus = 'normal';
      }
    }

    let expiryStatus: ExpiryHealthLevel = 'unknown';
    let daysUntilExpire: number = -1;
    let expiryPart: string = '到期时间未知';

    if (typeof input.expireAtSec === 'number' && Number.isFinite(input.expireAtSec) && input.expireAtSec > 0) {
      const expireMs: number = input.expireAtSec * 1000;
      const d: Date = new Date(expireMs);
      const yyyy: number = d.getFullYear();
      const mo: string = (d.getMonth() + 1) < 10 ? `0${d.getMonth() + 1}` : `${d.getMonth() + 1}`;
      const dd: string = d.getDate() < 10 ? `0${d.getDate()}` : `${d.getDate()}`;
      const dateStr: string = `${yyyy}-${mo}-${dd}`;

      if (expireMs <= nowMs) {
        expiryStatus = 'expired';
        daysUntilExpire = 0;
        expiryPart = `已过期（${dateStr}）`;
      } else {
        daysUntilExpire = Math.ceil((expireMs - nowMs) / ONE_DAY_MS);
        if (daysUntilExpire <= EXPIRING_SOON_DAYS) {
          expiryStatus = 'expiring_soon';
          expiryPart = `临期（还剩 ${daysUntilExpire} 天 · ${dateStr}）`;
        } else {
          expiryStatus = 'valid';
          expiryPart = `到期 ${dateStr}（剩 ${daysUntilExpire} 天）`;
        }
      }
    }

    let quotaPart: string = '剩余流量未知';
    if (hasTotal && hasUsed) {
      quotaPart = `剩余 ${SubscriptionQuotaEvaluator.formatBytes(remainingBytes)}（已用 ${SubscriptionQuotaEvaluator.formatBytes(usedBytes)} / ${SubscriptionQuotaEvaluator.formatBytes(totalBytes)}）`;
    } else if (hasTotal && !hasUsed) {
      quotaPart = `总量 ${SubscriptionQuotaEvaluator.formatBytes(totalBytes)} · 已用与剩余未知`;
    } else if (!hasTotal && hasUsed) {
      quotaPart = `累计已用 ${SubscriptionQuotaEvaluator.formatBytes(usedBytes)} · 总量与剩余未知`;
    }

    const warnings: Array<string> = [];
    if (expiryStatus === 'expired') {
      warnings.push('订阅已过期');
    } else if (expiryStatus === 'expiring_soon') {
      warnings.push(`临期（${daysUntilExpire} 天内到期）`);
    }
    if (quotaStatus === 'exhausted') {
      warnings.push('流量已用完');
    } else if (quotaStatus === 'low') {
      warnings.push(`流量即将用完（余 ${SubscriptionQuotaEvaluator.formatBytes(remainingBytes)}）`);
    }

    return {
      hasQuotaData: hasTotal && hasUsed,
      hasUsedData: hasUsed,
      usedBytes: usedBytes,
      totalBytes: totalBytes,
      remainingBytes: remainingBytes,
      usedPercent: usedPercent,
      remainingPercent: remainingPercent,
      quotaStatus: quotaStatus,
      expiryStatus: expiryStatus,
      daysUntilExpire: daysUntilExpire,
      summaryLineZh: `${quotaPart} · ${expiryPart}`,
      warningBadgeZh: warnings.join(' · '),
      hasWarning: warnings.length > 0
    };
  }
}
