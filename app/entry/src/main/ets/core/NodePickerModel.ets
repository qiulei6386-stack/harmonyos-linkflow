import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';
import { ProfileStore } from './ProfileStore';
import type { ProfileLatencyDisplayState, StoredProfileMeta, StoredSubscriptionMeta } from './ProfileStore';

/** Source filter value meaning "every source". */
export const NODE_PICKER_ALL_SOURCES: string = '';
/** Source filter value for nodes that belong to no saved subscription. */
export const NODE_PICKER_MANUAL_SOURCE: string = '__manual__';
/** Rows rendered at once; the rest are reachable through the search box and filters. */
export const NODE_PICKER_MAX_ROWS: number = 40;

export type NodePickerStatusTone = 'ok' | 'neutral' | 'warn' | 'error';

export interface NodePickerFilter {
  keyword: string;
  sourceId: string;
  favoritesOnly: boolean;
}

export interface NodePickerLatencyText {
  statusLabel: string;
  statusTone: NodePickerStatusTone;
  /** Older value kept for reference and labelled as old; empty when there is none. */
  staleNote: string;
}

export interface NodePickerSourceOption {
  sourceId: string;
  label: string;
  nodeCount: number;
}

export interface NodePickerRow {
  profileId: string;
  name: string;
  metaLabel: string;
  statusLabel: string;
  statusTone: NodePickerStatusTone;
  staleNote: string;
  isFavorite: boolean;
  isPrimary: boolean;
  isAssigned: boolean;
}

export interface NodePickerView {
  rows: Array<NodePickerRow>;
  /** Saved nodes before any filter. */
  totalCount: number;
  /** Nodes matching the filters (may exceed `rows.length`). */
  matchedCount: number;
  /** Matching nodes not rendered because of NODE_PICKER_MAX_ROWS. */
  hiddenCount: number;
  favoriteCount: number;
  sources: Array<NodePickerSourceOption>;
  filterActive: boolean;
}

/**
 * Single model behind every "pick a node" entry of the split page.
 *
 * - Filtering never changes which profile id a row stands for, and never reorders nodes.
 * - Latency text is derived ONLY from `ProfileStore.evaluateLatencyDisplayState`, so a newer failure
 *   always wins over an older success and a port check is never worded as a verified exit.
 */
export class NodePickerModel {
  public static emptyFilter(): NodePickerFilter {
    return {
      keyword: '',
      sourceId: NODE_PICKER_ALL_SOURCES,
      favoritesOnly: false
    };
  }

  public static describeLatency(meta: StoredProfileMeta, bundle: LocalizedStringsBundle): NodePickerLatencyText {
    const st: ProfileLatencyDisplayState = ProfileStore.evaluateLatencyDisplayState(meta);
    if (st.effectiveStatus === 'verified_ok') {
      return {
        statusLabel: `${bundle.profilesLatencyVerifiedPrefix} ${st.effectiveMs} ms`,
        statusTone: 'ok',
        staleNote: ''
      };
    }
    if (st.effectiveStatus === 'tcp_ok') {
      return {
        statusLabel: `TCP ${st.effectiveMs} ms · ${bundle.profilesLatencyTcpOnlySub}`,
        statusTone: 'neutral',
        staleNote: ''
      };
    }
    if (st.effectiveStatus === 'tcp_failed') {
      return {
        statusLabel: bundle.profilesLatencyTcpUnreachable,
        statusTone: 'error',
        staleNote: st.hasNewerTcpFailureOverVerified && st.olderVerifiedMs > 0
          ? LocaleManager.fillCount(bundle.nodePickerStaleVerified, st.olderVerifiedMs)
          : ''
      };
    }
    if (st.effectiveStatus === 'verified_failed') {
      return {
        statusLabel: bundle.profilesLatencyUnreachable,
        statusTone: 'error',
        staleNote: st.hasNewerVerifiedFailureOverTcp && st.tcpMs > 0
          ? LocaleManager.fillCount(bundle.nodePickerStaleTcp, st.tcpMs)
          : ''
      };
    }
    if (st.effectiveStatus === 'legacy_unverified') {
      return {
        statusLabel: `${bundle.profilesLatencyLegacyReview} ${st.effectiveMs} ms`,
        statusTone: 'warn',
        staleNote: bundle.profilesLatencyLegacyReviewSub
      };
    }
    return {
      statusLabel: bundle.nodePickerUntested,
      statusTone: 'neutral',
      staleNote: ''
    };
  }

  public static buildView(
    nodes: Array<StoredProfileMeta>,
    subscriptions: Array<StoredSubscriptionMeta>,
    filter: NodePickerFilter,
    primaryProfileId: string,
    assignedProfileId: string,
    bundle: LocalizedStringsBundle
  ): NodePickerView {
    const subNames: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < subscriptions.length; i++) {
      subNames.set(subscriptions[i].sourceId, subscriptions[i].name);
    }

    // De-duplicate by id first so counts, filters and rows all describe the same set.
    const unique: Array<StoredProfileMeta> = [];
    const seen: Set<string> = new Set<string>();
    for (let i = 0; i < nodes.length; i++) {
      const id: string = nodes[i].profileId;
      if (id.length === 0 || seen.has(id)) {
        continue;
      }
      seen.add(id);
      unique.push(nodes[i]);
    }

    const perSource: Map<string, number> = new Map<string, number>();
    let manualCount: number = 0;
    let favoriteCount: number = 0;
    for (let i = 0; i < unique.length; i++) {
      const sid: string = unique[i].sourceId;
      if (subNames.has(sid)) {
        const prev: number | undefined = perSource.get(sid);
        perSource.set(sid, (prev !== undefined ? prev : 0) + 1);
      } else {
        manualCount += 1;
      }
      if (unique[i].isFavorite === true) {
        favoriteCount += 1;
      }
    }

    const sources: Array<NodePickerSourceOption> = [{
      sourceId: NODE_PICKER_ALL_SOURCES,
      label: bundle.nodePickerAllSources,
      nodeCount: unique.length
    }];
    for (let i = 0; i < subscriptions.length; i++) {
      const count: number | undefined = perSource.get(subscriptions[i].sourceId);
      if (count !== undefined && count > 0) {
        sources.push({
          sourceId: subscriptions[i].sourceId,
          label: subscriptions[i].name,
          nodeCount: count
        });
      }
    }
    if (manualCount > 0) {
      sources.push({
        sourceId: NODE_PICKER_MANUAL_SOURCE,
        label: bundle.nodePickerManualSource,
        nodeCount: manualCount
      });
    }

    // A source that no longer exists (subscription deleted while the picker was open) means "all".
    const wantedSource: string = filter.sourceId === NODE_PICKER_MANUAL_SOURCE || subNames.has(filter.sourceId)
      ? filter.sourceId
      : NODE_PICKER_ALL_SOURCES;
    const terms: Array<string> = [];
    const rawTerms: Array<string> = filter.keyword.trim().toLowerCase().split(/\s+/);
    for (let i = 0; i < rawTerms.length; i++) {
      if (rawTerms[i].length > 0) {
        terms.push(rawTerms[i]);
      }
    }

    const matched: Array<StoredProfileMeta> = [];
    for (let i = 0; i < unique.length; i++) {
      const item: StoredProfileMeta = unique[i];
      if (filter.favoritesOnly && item.isFavorite !== true) {
        continue;
      }
      if (wantedSource === NODE_PICKER_MANUAL_SOURCE) {
        if (subNames.has(item.sourceId)) {
          continue;
        }
      } else if (wantedSource !== NODE_PICKER_ALL_SOURCES && item.sourceId !== wantedSource) {
        continue;
      }
      if (terms.length > 0) {
        const haystack: string = `${item.name} ${item.regionTag}`.toLowerCase();
        let allTermsFound: boolean = true;
        for (let t = 0; t < terms.length; t++) {
          if (haystack.indexOf(terms[t]) < 0) {
            allTermsFound = false;
            break;
          }
        }
        if (!allTermsFound) {
          continue;
        }
      }
      matched.push(item);
    }

    const visible: Array<StoredProfileMeta> = matched.length > NODE_PICKER_MAX_ROWS
      ? matched.slice(0, NODE_PICKER_MAX_ROWS)
      : matched.slice();
    if (matched.length > NODE_PICKER_MAX_ROWS && assignedProfileId.length > 0) {
      let assignedVisible: boolean = false;
      for (let i = 0; i < visible.length; i++) {
        if (visible[i].profileId === assignedProfileId) {
          assignedVisible = true;
          break;
        }
      }
      if (!assignedVisible) {
        for (let i = NODE_PICKER_MAX_ROWS; i < matched.length; i++) {
          if (matched[i].profileId === assignedProfileId) {
            // The node in use must never sit behind the row cap.
            visible[visible.length - 1] = matched[i];
            break;
          }
        }
      }
    }

    const rows: Array<NodePickerRow> = [];
    for (let i = 0; i < visible.length; i++) {
      const item: StoredProfileMeta = visible[i];
      const latency: NodePickerLatencyText = NodePickerModel.describeLatency(item, bundle);
      const metaParts: Array<string> = [];
      if (item.regionTag.trim().length > 0) {
        metaParts.push(item.regionTag.trim());
      }
      metaParts.push(item.protocol.toUpperCase());
      const subName: string | undefined = subNames.get(item.sourceId);
      metaParts.push(subName !== undefined && subName.trim().length > 0 ? subName.trim() : bundle.nodePickerManualSource);
      rows.push({
        profileId: item.profileId,
        name: item.name,
        metaLabel: metaParts.join(' · '),
        statusLabel: latency.statusLabel,
        statusTone: latency.statusTone,
        staleNote: latency.staleNote,
        isFavorite: item.isFavorite === true,
        isPrimary: primaryProfileId.length > 0 && item.profileId === primaryProfileId,
        isAssigned: assignedProfileId.length > 0 && item.profileId === assignedProfileId
      });
    }

    return {
      rows: rows,
      totalCount: unique.length,
      matchedCount: matched.length,
      hiddenCount: matched.length - rows.length,
      favoriteCount: favoriteCount,
      sources: sources,
      filterActive: terms.length > 0 || filter.favoritesOnly || wantedSource !== NODE_PICKER_ALL_SOURCES
    };
  }
}
