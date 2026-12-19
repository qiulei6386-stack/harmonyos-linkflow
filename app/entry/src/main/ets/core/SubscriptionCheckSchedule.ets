import { ProfileStore, SUB_CHECK_DEFAULT_INTERVAL_HOURS, SUB_CHECK_INTERVAL_OPTIONS_HOURS } from './ProfileStore';
import type { StoredSubscriptionMeta } from './ProfileStore';

/**
 * The ONLY check intervals a subscription can have: 6 / 12 / 24 / 72 hours and 7 days.
 * This is the very list `ProfileStore` stores with, not a copy.
 */
export const SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS: Array<number> = SUB_CHECK_INTERVAL_OPTIONS_HOURS;
export const SUBSCRIPTION_CHECK_DEFAULT_INTERVAL_HOURS: number = SUB_CHECK_DEFAULT_INTERVAL_HOURS;

const HOUR_MS: number = 3600 * 1000;

/** One subscription's running failure back-off, as reported by the refresh coordinator. */
export interface SubscriptionBackoffEntry {
  sourceId: string;
  backoffUntilMs: number;
}

export interface SubscriptionCheckScheduleView {
  /** False when the subscription address was not saved, so it can never be checked automatically. */
  canAutoCheck: boolean;
  enabled: boolean;
  intervalHours: number;
  /** Last successful check or update; 0 when there has been none. */
  lastCheckedAtMs: number;
  /** Earliest time the next foreground check may run; 0 when automatic checks are off. */
  nextEarliestAtMs: number;
  /** End of a failure back-off that is still running; 0 when there is none. */
  backoffUntilMs: number;
  isDueNow: boolean;
}

/**
 * Shared interval rules for subscription update checks.
 *
 * Storage (`ProfileStore`), scheduling (`SubscriptionAutoRefreshCoordinator`) and this page helper
 * all normalize through `ProfileStore.normalizeSubscriptionCheckIntervalHours`, so a stored interval
 * always means the same thing when it is scheduled and shown. The rule lives in ProfileStore because
 * archived suites load ProfileStore with a fixed module list; a new file there would break them.
 * This is planning only: it starts no timer and no request. Checks run solely from the existing
 * "app is visible and online" trigger.
 */
export class SubscriptionCheckSchedule {
  /** Same rule as storage: see `ProfileStore.normalizeSubscriptionCheckIntervalHours`. */
  public static normalizeIntervalHours(hours?: number): number {
    return ProfileStore.normalizeSubscriptionCheckIntervalHours(hours);
  }

  public static isAllowedInterval(hours: number): boolean {
    return SUBSCRIPTION_CHECK_INTERVAL_OPTIONS_HOURS.indexOf(hours) >= 0;
  }

  public static findBackoffUntilMs(entries: Array<SubscriptionBackoffEntry>, sourceId: string): number {
    for (let i = 0; i < entries.length; i++) {
      if (entries[i].sourceId === sourceId) {
        return entries[i].backoffUntilMs;
      }
    }
    return 0;
  }

  /** `HH:mm` for a time on the same day as `nowMs`, otherwise `MM-DD HH:mm` (device local time). */
  public static formatClock(tsMs: number, nowMs: number): string {
    const d: Date = new Date(tsMs);
    const n: Date = new Date(nowMs);
    const hh: string = d.getHours() < 10 ? `0${d.getHours()}` : `${d.getHours()}`;
    const mm: string = d.getMinutes() < 10 ? `0${d.getMinutes()}` : `${d.getMinutes()}`;
    const sameDay: boolean = d.getFullYear() === n.getFullYear() &&
      d.getMonth() === n.getMonth() &&
      d.getDate() === n.getDate();
    if (sameDay) {
      return `${hh}:${mm}`;
    }
    const month: number = d.getMonth() + 1;
    const mo: string = month < 10 ? `0${month}` : `${month}`;
    const dd: string = d.getDate() < 10 ? `0${d.getDate()}` : `${d.getDate()}`;
    return `${mo}-${dd} ${hh}:${mm}`;
  }

  /** Last successful check or content update, whichever is newer (0 when neither happened). */
  public static lastCheckedAtMs(sub: StoredSubscriptionMeta): number {
    const lastUpdated: number = sub.lastUpdatedAtMs > 0 ? sub.lastUpdatedAtMs : 0;
    const lastChecked: number = sub.lastAutoRefreshCheckedAtMs !== undefined && sub.lastAutoRefreshCheckedAtMs > 0
      ? sub.lastAutoRefreshCheckedAtMs
      : 0;
    return lastChecked > lastUpdated ? lastChecked : lastUpdated;
  }

  public static describe(
    sub: StoredSubscriptionMeta,
    nowMs: number,
    backoffUntilMs: number
  ): SubscriptionCheckScheduleView {
    const canAutoCheck: boolean = sub.hasSavedUrlInVault === true;
    const enabled: boolean = canAutoCheck && sub.autoRefreshEnabled === true;
    const intervalHours: number = SubscriptionCheckSchedule.normalizeIntervalHours(sub.autoRefreshIntervalHours);
    const lastChecked: number = SubscriptionCheckSchedule.lastCheckedAtMs(sub);
    const activeBackoff: number = backoffUntilMs > nowMs ? backoffUntilMs : 0;
    if (!enabled) {
      return {
        canAutoCheck: canAutoCheck,
        enabled: false,
        intervalHours: intervalHours,
        lastCheckedAtMs: lastChecked,
        nextEarliestAtMs: 0,
        backoffUntilMs: 0,
        isDueNow: false
      };
    }
    const byInterval: number = lastChecked > 0 && lastChecked <= nowMs
      ? lastChecked + intervalHours * HOUR_MS
      : nowMs;
    const nextEarliest: number = activeBackoff > byInterval ? activeBackoff : byInterval;
    return {
      canAutoCheck: true,
      enabled: true,
      intervalHours: intervalHours,
      lastCheckedAtMs: lastChecked,
      nextEarliestAtMs: nextEarliest,
      backoffUntilMs: activeBackoff,
      isDueNow: nextEarliest <= nowMs
    };
  }
}
