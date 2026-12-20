import type { JsonStorageBackend } from './FileStorageBackend';

export const TRAFFIC_HISTORY_STORAGE_KEY: string = 'linkflow_traffic_history_v1.json';
const MAX_DAYS_RETAINED: number = 14;
const MAX_SESSIONS_RETAINED: number = 30;

export interface DailyTrafficRecord {
  /** YYYY-MM-DD in local time. */
  dayKey: string;
  /** 24 hourly down (rx) buckets in bytes. */
  hourlyRx: Array<number>;
  /** 24 hourly up (tx) buckets in bytes. */
  hourlyTx: Array<number>;
  totalRxBytes: number;
  totalTxBytes: number;
}

export interface TrafficSessionRecord {
  sessionId: string;
  profileName: string;
  startedAtMs: number;
  endedAtMs: number;
  durationMs: number;
  rxBytes: number;
  txBytes: number;
  endReason: string;
  active: boolean;
}

interface StoredTrafficHistoryDocument {
  clearedThroughMs?: number;
  schemaVersion: number;
  days: Array<DailyTrafficRecord>;
  sessions: Array<TrafficSessionRecord>;
  updatedAtMs: number;
}

export interface TrafficChartPoint {
  label: string;
  rxBytes: number;
  txBytes: number;
  isFuture?: boolean;
}

export interface TrafficPeriodView {
  periodKind: 'daily' | 'weekly';
  titleLabel: string;
  hasData: boolean;
  totalRxBytes: number;
  totalTxBytes: number;
  totalDurationMs: number;
  points: Array<TrafficChartPoint>;
  sessions: Array<TrafficSessionRecord>;
}

export class TrafficHistoryStore {
  private readonly storage: JsonStorageBackend;
  private days: Array<DailyTrafficRecord> = [];
  private sessions: Array<TrafficSessionRecord> = [];
  private activeSessionId: string = '';
  private dirtySincePersist: boolean = false;
  private lastPersistAtMs: number = 0;
  private clearedThroughMs: number = 0;

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
    this.reload();
  }

  public reload(): void {
    const raw: string | null = this.storage.readText(TRAFFIC_HISTORY_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      this.days = [];
      this.sessions = [];
      this.activeSessionId = '';
      return;
    }
    try {
      const parsed: StoredTrafficHistoryDocument = JSON.parse(raw) as StoredTrafficHistoryDocument;
      this.clearedThroughMs = parsed.clearedThroughMs !== undefined && Number.isFinite(parsed.clearedThroughMs)
        ? parsed.clearedThroughMs : 0;
      this.days = Array.isArray(parsed.days) ? parsed.days : [];
      this.sessions = Array.isArray(parsed.sessions) ? parsed.sessions : [];
      this.activeSessionId = '';
      for (let i = 0; i < this.sessions.length; i++) {
        if (this.sessions[i].active) {
          this.activeSessionId = this.sessions[i].sessionId;
          break;
        }
      }
    } catch (_err) {
      this.days = [];
      this.sessions = [];
      this.activeSessionId = '';
    }
  }

  public static formatDayKey(timestampMs: number): string {
    const d: Date = new Date(timestampMs);
    const y: number = d.getFullYear();
    const m: string = String(d.getMonth() + 1).padStart(2, '0');
    const day: string = String(d.getDate()).padStart(2, '0');
    return `${y}-${m}-${day}`;
  }

  public startSession(profileName: string, startedAtMs: number): string {
    // Close any stale active session record from a prior run cleanly
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].active) {
        this.sessions[i].active = false;
        if (this.sessions[i].endedAtMs === 0) {
          this.sessions[i].endedAtMs = startedAtMs;
          this.sessions[i].durationMs = Math.max(0, startedAtMs - this.sessions[i].startedAtMs);
        }
      }
    }
    const id: string = `sess_${startedAtMs}`;
    this.sessions.unshift({
      sessionId: id,
      profileName: profileName.length > 0 ? profileName : '未命名节点',
      startedAtMs: startedAtMs,
      endedAtMs: 0,
      durationMs: 0,
      rxBytes: 0,
      txBytes: 0,
      endReason: '',
      active: true
    });
    if (this.sessions.length > MAX_SESSIONS_RETAINED) {
      this.sessions.length = MAX_SESSIONS_RETAINED;
    }
    this.activeSessionId = id;
    this.persistNow(startedAtMs);
    return id;
  }

  public endActiveSession(endedAtMs: number, reason: string): void {
    if (this.activeSessionId.length === 0) {
      return;
    }
    for (let i = 0; i < this.sessions.length; i++) {
      const s: TrafficSessionRecord = this.sessions[i];
      if (s.sessionId === this.activeSessionId) {
        s.active = false;
        s.endedAtMs = endedAtMs;
        s.durationMs = Math.max(s.durationMs, endedAtMs - s.startedAtMs);
        s.endReason = reason;
        break;
      }
    }
    this.activeSessionId = '';
    this.persistNow(endedAtMs);
  }

  /**
   * Records ONLY genuine positive same-session TUN byte deltas (never fabricates or subtracts across resets).
   */
  public recordRealTrafficDelta(
    nowMs: number,
    rxDeltaBytes: number,
    txDeltaBytes: number,
    profileName: string,
    intervalStartMs: number = nowMs
  ): void {
    // A late snapshot or a fresh UI reading an existing tunnel's cumulative counters
    // must not rebuild the part of a session that the user just cleared.
    if (this.clearedThroughMs > 0 && (nowMs <= this.clearedThroughMs || intervalStartMs < this.clearedThroughMs)) {
      return;
    }
    const safeRx: number = rxDeltaBytes > 0 ? Math.floor(rxDeltaBytes) : 0;
    const safeTx: number = txDeltaBytes > 0 ? Math.floor(txDeltaBytes) : 0;
    if (safeRx === 0 && safeTx === 0) {
      return;
    }

    const dayKey: string = TrafficHistoryStore.formatDayKey(nowMs);
    const hour: number = new Date(nowMs).getHours();
    let dayRec: DailyTrafficRecord | null = this.findDayRecord(dayKey);
    if (dayRec === null) {
      dayRec = this.createEmptyDay(dayKey);
      this.days.push(dayRec);
      this.days.sort((a: DailyTrafficRecord, b: DailyTrafficRecord) => a.dayKey.localeCompare(b.dayKey));
      while (this.days.length > MAX_DAYS_RETAINED) {
        this.days.shift();
      }
    }
    if (hour >= 0 && hour < 24) {
      dayRec.hourlyRx[hour] += safeRx;
      dayRec.hourlyTx[hour] += safeTx;
    }
    dayRec.totalRxBytes += safeRx;
    dayRec.totalTxBytes += safeTx;

    if (this.activeSessionId.length === 0) {
      this.startSession(profileName, nowMs);
    }
    for (let i = 0; i < this.sessions.length; i++) {
      if (this.sessions[i].sessionId === this.activeSessionId) {
        this.sessions[i].rxBytes += safeRx;
        this.sessions[i].txBytes += safeTx;
        this.sessions[i].durationMs = Math.max(0, nowMs - this.sessions[i].startedAtMs);
        break;
      }
    }

    this.dirtySincePersist = true;
    // Throttle disk writes to at most once every 15s during active traffic to protect battery/flash
    if (nowMs - this.lastPersistAtMs >= 15000) {
      this.persistNow(nowMs);
    }
  }

  public flush(nowMs: number = Date.now()): void {
    if (this.dirtySincePersist) {
      this.persistNow(nowMs);
    }
  }

  public getDailyView(anchorTimestampMs: number, nowMs: number = Date.now()): TrafficPeriodView {
    const dayKey: string = TrafficHistoryStore.formatDayKey(anchorTimestampMs);
    const d: Date = new Date(anchorTimestampMs);
    const dayStartMs: number = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 0, 0, 0, 0).getTime();
    const dayEndMs: number = dayStartMs + 86400000;
    const titleLabel: string = `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日`;
    const rec: DailyTrafficRecord | null = this.findDayRecord(dayKey);

    // 6 clean 4-hour intervals matching design (00:00, 04:00, 08:00, 12:00, 16:00, 20:00)
    // Future intervals (slotStartMs > nowMs) are explicitly marked isFuture=true so the chart leaves them blank!
    const slotLabels: Array<string> = ['00:00', '04:00', '08:00', '12:00', '16:00', '20:00'];
    const points: Array<TrafficChartPoint> = [];
    for (let slot = 0; slot < 6; slot++) {
      const slotStartMs: number = dayStartMs + slot * 4 * 3600000;
      const isFuture: boolean = slotStartMs > nowMs;
      let rxSum: number = 0;
      let txSum: number = 0;
      if (!isFuture && rec !== null) {
        for (let h = slot * 4; h < slot * 4 + 4; h++) {
          rxSum += rec.hourlyRx[h] ?? 0;
          txSum += rec.hourlyTx[h] ?? 0;
        }
      }
      points.push({
        label: slotLabels[slot],
        rxBytes: rxSum,
        txBytes: txSum,
        isFuture: isFuture
      });
    }

    // Clip every session against [dayStartMs, dayEndMs] so sessions crossing midnight are accurately summed on BOTH days!
    const daySessions: Array<TrafficSessionRecord> = [];
    let totalDurationMs: number = 0;
    for (let i = 0; i < this.sessions.length; i++) {
      const s: TrafficSessionRecord = this.sessions[i];
      const sessEnd: number = this.resolveSessionEffectiveEndMs(s, nowMs);
      const overlapStart: number = s.startedAtMs > dayStartMs ? s.startedAtMs : dayStartMs;
      const overlapEnd: number = sessEnd < dayEndMs ? sessEnd : dayEndMs;
      const clippedDuration: number = overlapEnd > overlapStart ? overlapEnd - overlapStart : 0;
      const startedInDay: boolean = s.startedAtMs >= dayStartMs && s.startedAtMs < dayEndMs;
      if (clippedDuration > 0 || startedInDay) {
        const cloned: TrafficSessionRecord = this.cloneSession(s);
        if (clippedDuration > 0) {
          cloned.durationMs = clippedDuration;
        }
        daySessions.push(cloned);
        totalDurationMs += clippedDuration;
      }
    }

    const totalRx: number = rec !== null ? rec.totalRxBytes : 0;
    const totalTx: number = rec !== null ? rec.totalTxBytes : 0;
    return {
      periodKind: 'daily',
      titleLabel: titleLabel,
      hasData: totalRx > 0 || totalTx > 0 || daySessions.length > 0,
      totalRxBytes: totalRx,
      totalTxBytes: totalTx,
      totalDurationMs: totalDurationMs,
      points: points,
      sessions: daySessions
    };
  }

  public getWeeklyView(anchorTimestampMs: number, nowMs: number = Date.now()): TrafficPeriodView {
    const endDate: Date = new Date(anchorTimestampMs);
    const endDayStartMs: number = new Date(endDate.getFullYear(), endDate.getMonth(), endDate.getDate(), 0, 0, 0, 0).getTime();
    const weekStartMs: number = endDayStartMs - 6 * 86400000;
    const weekEndMs: number = endDayStartMs + 86400000;
    const startDate: Date = new Date(weekStartMs);
    const titleLabel: string = `${startDate.getMonth() + 1}月${startDate.getDate()}日 - ${endDate.getMonth() + 1}月${endDate.getDate()}日`;

    const points: Array<TrafficChartPoint> = [];
    let totalRx: number = 0;
    let totalTx: number = 0;

    for (let offset = 6; offset >= 0; offset--) {
      const slotDayStartMs: number = endDayStartMs - offset * 86400000;
      const isFuture: boolean = slotDayStartMs > nowMs;
      const key: string = TrafficHistoryStore.formatDayKey(slotDayStartMs);
      const dt: Date = new Date(slotDayStartMs);
      const rec: DailyTrafficRecord | null = isFuture ? null : this.findDayRecord(key);
      const rx: number = rec !== null ? rec.totalRxBytes : 0;
      const tx: number = rec !== null ? rec.totalTxBytes : 0;
      totalRx += rx;
      totalTx += tx;
      points.push({
        label: `${dt.getMonth() + 1}/${dt.getDate()}`,
        rxBytes: rx,
        txBytes: tx,
        isFuture: isFuture
      });
    }

    // Clip sessions against [weekStartMs, weekEndMs] so sessions crossing midnight into the period are summed accurately
    const weekSessions: Array<TrafficSessionRecord> = [];
    let totalDurationMs: number = 0;
    for (let i = 0; i < this.sessions.length; i++) {
      const s: TrafficSessionRecord = this.sessions[i];
      const sessEnd: number = this.resolveSessionEffectiveEndMs(s, nowMs);
      const overlapStart: number = s.startedAtMs > weekStartMs ? s.startedAtMs : weekStartMs;
      const overlapEnd: number = sessEnd < weekEndMs ? sessEnd : weekEndMs;
      const clippedDuration: number = overlapEnd > overlapStart ? overlapEnd - overlapStart : 0;
      const startedInWeek: boolean = s.startedAtMs >= weekStartMs && s.startedAtMs < weekEndMs;
      if (clippedDuration > 0 || startedInWeek) {
        const cloned: TrafficSessionRecord = this.cloneSession(s);
        if (clippedDuration > 0) {
          cloned.durationMs = clippedDuration;
        }
        weekSessions.push(cloned);
        totalDurationMs += clippedDuration;
      }
    }

    return {
      periodKind: 'weekly',
      titleLabel: titleLabel,
      hasData: totalRx > 0 || totalTx > 0 || weekSessions.length > 0,
      totalRxBytes: totalRx,
      totalTxBytes: totalTx,
      totalDurationMs: totalDurationMs,
      points: points,
      sessions: weekSessions
    };
  }

  private resolveSessionEffectiveEndMs(s: TrafficSessionRecord, nowMs: number): number {
    if (s.active) {
      const byDur: number = s.startedAtMs + (s.durationMs > 0 ? s.durationMs : 0);
      return nowMs > byDur ? nowMs : byDur;
    }
    if (s.endedAtMs > s.startedAtMs) {
      return s.endedAtMs;
    }
    return s.startedAtMs + (s.durationMs > 0 ? s.durationMs : 0);
  }

  public clearHistory(nowMs: number = Date.now()): boolean {
    const empty: StoredTrafficHistoryDocument = {
      schemaVersion: 1, days: [], sessions: [], updatedAtMs: nowMs, clearedThroughMs: nowMs
    };
    if (!this.storage.writeTextAtomic(TRAFFIC_HISTORY_STORAGE_KEY, JSON.stringify(empty))) {
      return false;
    }
    this.days = [];
    this.sessions = [];
    this.activeSessionId = '';
    this.clearedThroughMs = nowMs;
    this.lastPersistAtMs = nowMs;
    this.dirtySincePersist = false;
    return true;
  }

  private findDayRecord(dayKey: string): DailyTrafficRecord | null {
    for (let i = 0; i < this.days.length; i++) {
      if (this.days[i].dayKey === dayKey) {
        return this.days[i];
      }
    }
    return null;
  }

  private createEmptyDay(dayKey: string): DailyTrafficRecord {
    const rx: Array<number> = [];
    const tx: Array<number> = [];
    for (let i = 0; i < 24; i++) {
      rx.push(0);
      tx.push(0);
    }
    return {
      dayKey: dayKey,
      hourlyRx: rx,
      hourlyTx: tx,
      totalRxBytes: 0,
      totalTxBytes: 0
    };
  }

  private cloneSession(s: TrafficSessionRecord): TrafficSessionRecord {
    return {
      sessionId: s.sessionId,
      profileName: s.profileName,
      startedAtMs: s.startedAtMs,
      endedAtMs: s.endedAtMs,
      durationMs: s.durationMs,
      rxBytes: s.rxBytes,
      txBytes: s.txBytes,
      endReason: s.endReason,
      active: s.active
    };
  }

  private persistNow(nowMs: number): void {
    const doc: StoredTrafficHistoryDocument = {
      schemaVersion: 1,
      clearedThroughMs: this.clearedThroughMs,
      days: this.days,
      sessions: this.sessions,
      updatedAtMs: nowMs
    };
    if (this.storage.writeTextAtomic(TRAFFIC_HISTORY_STORAGE_KEY, JSON.stringify(doc))) {
      this.dirtySincePersist = false;
      this.lastPersistAtMs = nowMs;
    }
  }
}
