import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';
import { TelemetryMetrics } from './TelemetryMetrics';
import type {
  CoreRoutingDecisionCounts,
  CoreRuntimeMetricsSnapshot,
  StabilityTelemetrySnapshot
} from './TelemetryMetrics';

/** One count line of the diagnostics page's routing card. */
export interface RoutingDecisionLine {
  /** 'named' | 'dnsKept' | 'refusedQuic' | 'undetermined' */
  key: string;
  /** The localized label with the count filled in. */
  text: string;
  count: number;
  /** Requests that could not be identified: listed apart and never folded into the decided ones. */
  undetermined: boolean;
}

export interface RoutingDecisionView {
  /** When the core sampled these counts; 0 when there is nothing to show. */
  sampledAtMs: number;
  /** Empty unless the core routes each flow by name and reported four valid counts. */
  lines: Array<RoutingDecisionLine>;
}

/**
 * The routing decision counts of the latest core metrics, as lines for the diagnostics page. Pure: it reads
 * only the snapshot it is given, so the page shows exactly what the core reported and nothing for a core
 * that reports none (sing-box, or mini-box in global proxy mode).
 */
export class RoutingDecisionPresenter {
  public static empty(): RoutingDecisionView {
    return { sampledAtMs: 0, lines: [] };
  }

  public static fromTelemetry(
    telemetry: StabilityTelemetrySnapshot | null,
    bundle: LocalizedStringsBundle
  ): RoutingDecisionView {
    const metrics: CoreRuntimeMetricsSnapshot | null = telemetry !== null ? telemetry.latestCoreMetrics : null;
    if (telemetry === null || metrics === null) {
      return RoutingDecisionPresenter.empty();
    }
    const counts: CoreRoutingDecisionCounts | undefined =
      TelemetryMetrics.normalizeRoutingDecisions(metrics.routingDecisions);
    if (counts === undefined) {
      return RoutingDecisionPresenter.empty();
    }
    const lines: Array<RoutingDecisionLine> = [
      RoutingDecisionPresenter.line('named', bundle.diagRoutingNamed, counts.named, false),
      RoutingDecisionPresenter.line('dnsKept', bundle.diagRoutingDnsKept, counts.dnsKept, false),
      RoutingDecisionPresenter.line('refusedQuic', bundle.diagRoutingRefusedQuic, counts.refusedQuic, false),
      // Last and apart: neither a name nor a DNS record was known, so only the IP rules decided.
      RoutingDecisionPresenter.line('undetermined', bundle.diagRoutingUndetermined, counts.undetermined, true)
    ];
    return { sampledAtMs: telemetry.lastMetricsSampledAtMs, lines: lines };
  }

  private static line(key: string, template: string, count: number, undetermined: boolean): RoutingDecisionLine {
    return {
      key: key,
      text: LocaleManager.fillCount(template, count),
      count: count,
      undetermined: undetermined
    };
  }
}
