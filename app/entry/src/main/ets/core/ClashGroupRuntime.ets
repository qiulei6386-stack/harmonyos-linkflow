import { CLASH_GROUP_MAX_LEAVES } from './AirportSubscriptionParser';
import type {
  ClashGroupEquivalence,
  ClashGroupIssueCode,
  ClashGroupKind,
  ClashGroupMapping,
  ClashGroupModelGroup,
  ClashGroupModelResult
} from './AirportSubscriptionParser';
import type { JsonStorageBackend } from './FileStorageBackend';
import { LocaleManager } from './LocaleManager';
import type { LocalizedStringsBundle } from './LocaleManager';
import { FAILOVER_MAX_CANDIDATES } from './NodeFailoverPolicy';

export const CLASH_GROUP_STORAGE_KEY: string = 'linkflow_clash_groups_v1.json';
export const CLASH_GROUP_MAX_SOURCES: number = 20;
const CLASH_GROUP_MAX_PER_SOURCE: number = 64;
const CLASH_GROUP_MAX_VIEW_ROWS: number = 120;
const CLASH_GROUP_MAX_OPTIONS: number = 12;

/** load-balance has no equivalent here: the user treats it as a manual choice or skips it. */
export type ClashGroupDecision = '' | 'as_select' | 'skip';

export type ClashGroupLiveState =
  | 'active_primary'
  | 'active_failover'
  | 'on_demand'
  | 'needs_decision'
  | 'skipped'
  | 'not_active'
  | 'unsupported';

export type ClashGroupStoreErrorCode =
  | ''
  | 'ERR_CLASH_GROUP_PERSIST'
  | 'ERR_CLASH_GROUP_NOT_FOUND'
  | 'ERR_CLASH_GROUP_NOT_MEMBER';

/** One group as stored: only names, codes and saved node IDs (no address from the file). */
export interface ClashSavedGroup {
  name: string;
  kind: ClashGroupKind;
  mapping: ClashGroupMapping;
  equivalence: ClashGroupEquivalence;
  issues: Array<ClashGroupIssueCode>;
  leafProfileIds: Array<string>;
  unresolvedLeafCount: number;
  includesDirect: boolean;
  includesReject: boolean;
  ruleTargetCount: number;
  /** The member the user picked inside this group ('' = none yet). */
  selectedProfileId: string;
  decision: ClashGroupDecision;
}

export interface ClashSavedSource {
  sourceId: string;
  updatedAtMs: number;
  groups: Array<ClashSavedGroup>;
  ruleCount: number;
  unreachableRuleCount: number;
  ruleIssueCount: number;
  providerCount: number;
}

export interface ClashGroupSaveResult {
  ok: boolean;
  errorCode: ClashGroupStoreErrorCode;
  source: ClashSavedSource | null;
}

export type ClashCompatTopic =
  | 'select'
  | 'url-test'
  | 'fallback'
  | 'load-balance'
  | 'relay'
  | 'nested'
  | 'providers'
  | 'filter'
  | 'rules';

export interface ClashCompatMatrixRow {
  topic: ClashCompatTopic;
  equivalence: ClashGroupEquivalence;
}

export interface ClashGroupNodeOption {
  profileId: string;
  name: string;
  selected: boolean;
}

export interface ClashGroupViewRow {
  key: string;
  sourceId: string;
  sourceLabel: string;
  /** Rule summary of the source, set on its first row only. */
  sourceNote: string;
  groupName: string;
  title: string;
  state: ClashGroupLiveState;
  stateText: string;
  issuesText: string;
  canPick: boolean;
  canSmartPick: boolean;
  canUseAsFailover: boolean;
  isUserDecides: boolean;
  decision: ClashGroupDecision;
  options: Array<ClashGroupNodeOption>;
}

interface ClashGroupFile {
  version: number;
  sources: Array<ClashSavedSource>;
}

const KINDS: Array<string> = ['select', 'url-test', 'fallback', 'load-balance', 'relay', 'unknown'];
const MAPPINGS: Array<string> = ['manual_select', 'on_demand_pick', 'failover_list', 'user_decides', 'unsupported'];
const EQUIVALENCES: Array<string> = ['equivalent', 'partial', 'not_equivalent'];

/**
 * Proxy groups per imported source. Written at once; a failed write keeps the old state. A
 * subscription update keeps the user's pick (when that node is still a member) and decisions.
 */
export class ClashGroupStore {
  private readonly storage: JsonStorageBackend;
  private sources: Array<ClashSavedSource> = [];

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
  }

  public load(): number {
    this.sources = [];
    const raw: string | null = this.storage.readText(CLASH_GROUP_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      return 0;
    }
    let parsed: ClashGroupFile | null = null;
    try {
      parsed = JSON.parse(raw) as ClashGroupFile;
    } catch (_err) {
      parsed = null;
    }
    if (parsed === null || typeof parsed !== 'object' || !Array.isArray(parsed.sources)) {
      return 0;
    }
    for (let i = 0; i < parsed.sources.length && this.sources.length < CLASH_GROUP_MAX_SOURCES; i++) {
      const s: ClashSavedSource | null = ClashGroupStore.cleanSource(parsed.sources[i]);
      if (s !== null && this.indexOf(s.sourceId) < 0) {
        this.sources.push(s);
      }
    }
    return this.sources.length;
  }

  public getSources(): Array<ClashSavedSource> {
    return this.sources.map((s: ClashSavedSource): ClashSavedSource => ClashGroupStore.copySource(s));
  }

  public getSource(sourceId: string): ClashSavedSource | null {
    const idx: number = this.indexOf(sourceId);
    return idx >= 0 ? ClashGroupStore.copySource(this.sources[idx]) : null;
  }

  public saveForSource(
    sourceId: string,
    model: ClashGroupModelResult,
    resolveLeaf: (rawName: string) => string,
    nowMs: number
  ): ClashGroupSaveResult {
    const id: string = sourceId.trim();
    if (id.length === 0) {
      return { ok: false, errorCode: 'ERR_CLASH_GROUP_NOT_FOUND', source: null };
    }
    const prevIdx: number = this.indexOf(id);
    const prev: ClashSavedSource | null = prevIdx >= 0 ? this.sources[prevIdx] : null;
    const groups: Array<ClashSavedGroup> = [];
    for (let i = 0; i < model.groups.length && groups.length < CLASH_GROUP_MAX_PER_SOURCE; i++) {
      const g: ClashGroupModelGroup = model.groups[i];
      const leafIds: Array<string> = [];
      let unresolved: number = 0;
      for (let j = 0; j < g.leafNodeNames.length && leafIds.length < CLASH_GROUP_MAX_LEAVES; j++) {
        const pid: string = resolveLeaf(g.leafNodeNames[j]);
        if (pid.length === 0) {
          unresolved += 1;
        } else if (leafIds.indexOf(pid) < 0) {
          leafIds.push(pid);
        }
      }
      let selected: string = '';
      let decision: ClashGroupDecision = '';
      if (prev !== null) {
        for (let k = 0; k < prev.groups.length; k++) {
          if (prev.groups[k].name === g.name) {
            selected = leafIds.indexOf(prev.groups[k].selectedProfileId) >= 0 ? prev.groups[k].selectedProfileId : '';
            decision = g.mapping === 'user_decides' ? prev.groups[k].decision : '';
            break;
          }
        }
      }
      groups.push({
        name: g.name,
        kind: g.kind,
        mapping: g.mapping,
        equivalence: g.equivalence,
        issues: g.issues.slice(),
        leafProfileIds: leafIds,
        unresolvedLeafCount: unresolved,
        includesDirect: g.includesDirect,
        includesReject: g.includesReject,
        ruleTargetCount: g.ruleTargetCount,
        selectedProfileId: selected,
        decision: decision
      });
    }
    const source: ClashSavedSource = {
      sourceId: id,
      updatedAtMs: nowMs,
      groups: groups,
      ruleCount: model.ruleCount,
      unreachableRuleCount: model.unreachableRuleCount,
      ruleIssueCount: model.ruleIssues.length,
      providerCount: model.providerNames.length
    };
    const next: Array<ClashSavedSource> = this.sources.filter((s: ClashSavedSource): boolean => s.sourceId !== id);
    next.push(source);
    while (next.length > CLASH_GROUP_MAX_SOURCES) {
      let oldest: number = 0;
      for (let i = 1; i < next.length; i++) {
        if (next[i].updatedAtMs < next[oldest].updatedAtMs) {
          oldest = i;
        }
      }
      next.splice(oldest, 1);
    }
    return this.commit(next, id);
  }

  public setSelected(sourceId: string, groupName: string, profileId: string): ClashGroupSaveResult {
    const next: Array<ClashSavedSource> = this.getSources();
    const g: ClashSavedGroup | null = ClashGroupStore.findGroup(next, sourceId, groupName);
    if (g === null) {
      return { ok: false, errorCode: 'ERR_CLASH_GROUP_NOT_FOUND', source: this.getSource(sourceId) };
    }
    if (g.leafProfileIds.indexOf(profileId) < 0) {
      return { ok: false, errorCode: 'ERR_CLASH_GROUP_NOT_MEMBER', source: this.getSource(sourceId) };
    }
    g.selectedProfileId = profileId;
    return this.commit(next, sourceId);
  }

  public setDecision(sourceId: string, groupName: string, decision: ClashGroupDecision): ClashGroupSaveResult {
    const next: Array<ClashSavedSource> = this.getSources();
    const g: ClashSavedGroup | null = ClashGroupStore.findGroup(next, sourceId, groupName);
    if (g === null || g.mapping !== 'user_decides') {
      return { ok: false, errorCode: 'ERR_CLASH_GROUP_NOT_FOUND', source: this.getSource(sourceId) };
    }
    g.decision = decision;
    if (decision !== 'as_select') {
      g.selectedProfileId = '';
    }
    return this.commit(next, sourceId);
  }

  public removeSource(sourceId: string): boolean {
    if (this.indexOf(sourceId) < 0) {
      return false;
    }
    const next: Array<ClashSavedSource> = this.sources.filter((s: ClashSavedSource): boolean => s.sourceId !== sourceId);
    return this.commit(next, '').ok;
  }

  /** Drops deleted nodes from every group (and a pick that pointed at one). Writes only on change. */
  public pruneMissing(existingIds: Array<string>): boolean {
    const keep: Set<string> = new Set<string>(existingIds);
    const next: Array<ClashSavedSource> = this.getSources();
    let changed: boolean = false;
    for (let i = 0; i < next.length; i++) {
      for (let j = 0; j < next[i].groups.length; j++) {
        const g: ClashSavedGroup = next[i].groups[j];
        const kept: Array<string> = g.leafProfileIds.filter((id: string): boolean => keep.has(id));
        if (kept.length !== g.leafProfileIds.length) {
          g.leafProfileIds = kept;
          changed = true;
        }
        if (g.selectedProfileId.length > 0 && !keep.has(g.selectedProfileId)) {
          g.selectedProfileId = '';
          changed = true;
        }
      }
    }
    return changed ? this.commit(next, '').ok : false;
  }

  private commit(next: Array<ClashSavedSource>, sourceId: string): ClashGroupSaveResult {
    const file: ClashGroupFile = { version: 1, sources: next };
    if (!this.storage.writeTextAtomic(CLASH_GROUP_STORAGE_KEY, JSON.stringify(file))) {
      return { ok: false, errorCode: 'ERR_CLASH_GROUP_PERSIST', source: this.getSource(sourceId) };
    }
    this.sources = next.map((s: ClashSavedSource): ClashSavedSource => ClashGroupStore.copySource(s));
    return { ok: true, errorCode: '', source: this.getSource(sourceId) };
  }

  private indexOf(sourceId: string): number {
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].sourceId === sourceId) {
        return i;
      }
    }
    return -1;
  }

  private static findGroup(list: Array<ClashSavedSource>, sourceId: string, groupName: string): ClashSavedGroup | null {
    for (let i = 0; i < list.length; i++) {
      if (list[i].sourceId !== sourceId) {
        continue;
      }
      for (let j = 0; j < list[i].groups.length; j++) {
        if (list[i].groups[j].name === groupName) {
          return list[i].groups[j];
        }
      }
    }
    return null;
  }

  private static copySource(s: ClashSavedSource): ClashSavedSource {
    return {
      sourceId: s.sourceId,
      updatedAtMs: s.updatedAtMs,
      groups: s.groups.map((g: ClashSavedGroup): ClashSavedGroup => {
        return {
          name: g.name,
          kind: g.kind,
          mapping: g.mapping,
          equivalence: g.equivalence,
          issues: g.issues.slice(),
          leafProfileIds: g.leafProfileIds.slice(),
          unresolvedLeafCount: g.unresolvedLeafCount,
          includesDirect: g.includesDirect,
          includesReject: g.includesReject,
          ruleTargetCount: g.ruleTargetCount,
          selectedProfileId: g.selectedProfileId,
          decision: g.decision
        };
      }),
      ruleCount: s.ruleCount,
      unreachableRuleCount: s.unreachableRuleCount,
      ruleIssueCount: s.ruleIssueCount,
      providerCount: s.providerCount
    };
  }

  private static cleanSource(raw: ClashSavedSource): ClashSavedSource | null {
    if (raw === null || typeof raw !== 'object' || typeof raw.sourceId !== 'string' || raw.sourceId.length === 0 ||
      !Array.isArray(raw.groups)) {
      return null;
    }
    const groups: Array<ClashSavedGroup> = [];
    for (let i = 0; i < raw.groups.length && groups.length < CLASH_GROUP_MAX_PER_SOURCE; i++) {
      const g: ClashSavedGroup = raw.groups[i];
      if (g === null || typeof g !== 'object' || typeof g.name !== 'string' || KINDS.indexOf(g.kind) < 0 ||
        MAPPINGS.indexOf(g.mapping) < 0 || EQUIVALENCES.indexOf(g.equivalence) < 0 || !Array.isArray(g.leafProfileIds)) {
        continue;
      }
      const leaves: Array<string> = g.leafProfileIds.filter((x: string): boolean => typeof x === 'string' && x.length > 0)
        .slice(0, CLASH_GROUP_MAX_LEAVES);
      const selected: string = typeof g.selectedProfileId === 'string' && leaves.indexOf(g.selectedProfileId) >= 0
        ? g.selectedProfileId
        : '';
      const decision: ClashGroupDecision = g.decision === 'as_select' || g.decision === 'skip' ? g.decision : '';
      groups.push({
        name: g.name.substring(0, 48),
        kind: g.kind,
        mapping: g.mapping,
        equivalence: g.equivalence,
        issues: Array.isArray(g.issues) ? g.issues.filter((x: ClashGroupIssueCode): boolean => typeof x === 'string') : [],
        leafProfileIds: leaves,
        unresolvedLeafCount: typeof g.unresolvedLeafCount === 'number' ? g.unresolvedLeafCount : 0,
        includesDirect: g.includesDirect === true,
        includesReject: g.includesReject === true,
        ruleTargetCount: typeof g.ruleTargetCount === 'number' ? g.ruleTargetCount : 0,
        selectedProfileId: selected,
        decision: g.mapping === 'user_decides' ? decision : ''
      });
    }
    return {
      sourceId: raw.sourceId,
      updatedAtMs: typeof raw.updatedAtMs === 'number' ? raw.updatedAtMs : 0,
      groups: groups,
      ruleCount: typeof raw.ruleCount === 'number' ? raw.ruleCount : 0,
      unreachableRuleCount: typeof raw.unreachableRuleCount === 'number' ? raw.unreachableRuleCount : 0,
      ruleIssueCount: typeof raw.ruleIssueCount === 'number' ? raw.ruleIssueCount : 0,
      providerCount: typeof raw.providerCount === 'number' ? raw.providerCount : 0
    };
  }
}

/**
 * Whether a group really runs, and how it is described. Importing nodes alone never counts:
 * - select (and load-balance treated as select): running when the current primary was picked in it;
 * - url-test: an on-demand pick inside the group (no background tests), running once picked there;
 * - fallback: running when failover is on and uses this group's nodes in this order.
 */
export class ClashGroupRuntime {
  public static effectiveMapping(group: ClashSavedGroup): ClashGroupMapping {
    if (group.mapping === 'user_decides') {
      return group.decision === 'as_select' ? 'manual_select' : 'user_decides';
    }
    return group.mapping;
  }

  public static liveState(
    group: ClashSavedGroup,
    primaryProfileId: string,
    failoverEnabled: boolean,
    failoverCandidateIds: Array<string>
  ): ClashGroupLiveState {
    if (group.mapping === 'unsupported') {
      return 'unsupported';
    }
    if (group.mapping === 'user_decides') {
      if (group.decision === 'skip') {
        return 'skipped';
      }
      if (group.decision !== 'as_select') {
        return 'needs_decision';
      }
    }
    const mapping: ClashGroupMapping = ClashGroupRuntime.effectiveMapping(group);
    const pickedHere: boolean = primaryProfileId.length > 0 && group.selectedProfileId === primaryProfileId &&
      group.leafProfileIds.indexOf(primaryProfileId) >= 0;
    if (mapping === 'manual_select') {
      return pickedHere ? 'active_primary' : 'not_active';
    }
    if (mapping === 'on_demand_pick') {
      return pickedHere ? 'active_primary' : 'on_demand';
    }
    if (mapping === 'failover_list') {
      const want: Array<string> = ClashGroupRuntime.failoverCandidatesFor(group);
      if (!failoverEnabled || want.length === 0 || want.length !== failoverCandidateIds.length) {
        return 'not_active';
      }
      for (let i = 0; i < want.length; i++) {
        if (want[i] !== failoverCandidateIds[i]) {
          return 'not_active';
        }
      }
      return 'active_failover';
    }
    return 'not_active';
  }

  public static failoverCandidatesFor(group: ClashSavedGroup): Array<string> {
    return group.leafProfileIds.slice(0, FAILOVER_MAX_CANDIDATES);
  }

  public static compatMatrix(): Array<ClashCompatMatrixRow> {
    return [
      { topic: 'select', equivalence: 'equivalent' },
      { topic: 'url-test', equivalence: 'partial' },
      { topic: 'fallback', equivalence: 'partial' },
      { topic: 'load-balance', equivalence: 'not_equivalent' },
      { topic: 'relay', equivalence: 'not_equivalent' },
      { topic: 'nested', equivalence: 'partial' },
      { topic: 'providers', equivalence: 'not_equivalent' },
      { topic: 'filter', equivalence: 'partial' },
      { topic: 'rules', equivalence: 'partial' }
    ];
  }

  public static describeMatrixRow(row: ClashCompatMatrixRow, bundle: LocalizedStringsBundle): string {
    let text: string;
    switch (row.topic) {
      case 'select':
        text = bundle.clashMatrixSelect;
        break;
      case 'url-test':
        text = bundle.clashMatrixUrlTest;
        break;
      case 'fallback':
        text = bundle.clashMatrixFallback;
        break;
      case 'load-balance':
        text = bundle.clashMatrixLoadBalance;
        break;
      case 'relay':
        text = bundle.clashMatrixRelay;
        break;
      case 'nested':
        text = bundle.clashMatrixNested;
        break;
      case 'providers':
        text = bundle.clashMatrixProviders;
        break;
      case 'filter':
        text = bundle.clashMatrixFilter;
        break;
      default:
        text = bundle.clashMatrixRules;
        break;
    }
    const eq: string = ClashGroupRuntime.describeEquivalence(row.equivalence, bundle);
    return bundle.locale === 'en' ? `${text} (${eq})` : `${text}（${eq}）`;
  }

  public static describeKind(kind: ClashGroupKind, bundle: LocalizedStringsBundle): string {
    if (kind === 'select') {
      return bundle.clashKindSelect;
    }
    if (kind === 'url-test') {
      return bundle.clashKindUrlTest;
    }
    if (kind === 'fallback') {
      return bundle.clashKindFallback;
    }
    if (kind === 'load-balance') {
      return bundle.clashKindLoadBalance;
    }
    if (kind === 'relay') {
      return bundle.clashKindRelay;
    }
    return bundle.clashKindUnknown;
  }

  public static describeEquivalence(eq: ClashGroupEquivalence, bundle: LocalizedStringsBundle): string {
    if (eq === 'equivalent') {
      return bundle.clashEqEquivalent;
    }
    if (eq === 'partial') {
      return bundle.clashEqPartial;
    }
    return bundle.clashEqNot;
  }

  public static describeIssue(code: ClashGroupIssueCode, bundle: LocalizedStringsBundle): string {
    switch (code) {
      case 'DUPLICATE_NAME':
        return bundle.clashIssueDuplicate;
      case 'NAME_COLLIDES_NODE':
        return bundle.clashIssueCollidesNode;
      case 'NAME_COLLIDES_BUILTIN':
        return bundle.clashIssueCollidesBuiltin;
      case 'CYCLE':
        return bundle.clashIssueCycle;
      case 'INVALID_REF':
        return bundle.clashIssueInvalidRef;
      case 'EMPTY':
        return bundle.clashIssueEmpty;
      case 'RELAY':
        return bundle.clashIssueRelay;
      case 'PROVIDER_NOT_LOADED':
        return bundle.clashIssueProvider;
      case 'BAD_FILTER':
        return bundle.clashIssueBadFilter;
      case 'NESTED_FLATTENED':
        return bundle.clashIssueNested;
      case 'HAS_DIRECT_OR_REJECT':
        return bundle.clashIssueDirectReject;
      case 'AUTO_PROBE_IGNORED':
        return bundle.clashIssueAutoProbe;
      case 'TOO_MANY_MEMBERS':
        return LocaleManager.fillCount(bundle.clashIssueTooMany, CLASH_GROUP_MAX_LEAVES);
      default:
        return bundle.clashIssueUnknownType;
    }
  }

  public static describeLiveState(state: ClashGroupLiveState, primaryName: string, bundle: LocalizedStringsBundle): string {
    switch (state) {
      case 'active_primary':
        return LocaleManager.fillTemplate(bundle.clashStateActivePrimary, ['name'], [primaryName.length > 0 ? primaryName : '—']);
      case 'active_failover':
        return bundle.clashStateActiveFailover;
      case 'on_demand':
        return bundle.clashStateOnDemand;
      case 'needs_decision':
        return bundle.clashStateNeedsDecision;
      case 'skipped':
        return bundle.clashStateSkipped;
      case 'unsupported':
        return bundle.clashStateUnsupported;
      default:
        return bundle.clashStateNotActive;
    }
  }

  /** Rows for the profiles page; names come from the saved nodes, never from the file. */
  public static buildViewRows(
    sources: Array<ClashSavedSource>,
    sourceLabelOf: (sourceId: string) => string,
    nodeNameOf: (profileId: string) => string,
    primaryProfileId: string,
    failoverEnabled: boolean,
    failoverCandidateIds: Array<string>,
    bundle: LocalizedStringsBundle
  ): Array<ClashGroupViewRow> {
    const rows: Array<ClashGroupViewRow> = [];
    const sep: string = bundle.locale === 'en' ? '; ' : '；';
    for (let s = 0; s < sources.length && rows.length < CLASH_GROUP_MAX_VIEW_ROWS; s++) {
      const src: ClashSavedSource = sources[s];
      const label: string = sourceLabelOf(src.sourceId);
      let note: string = '';
      if (src.unreachableRuleCount > 0 || src.ruleIssueCount > 0) {
        note = LocaleManager.fillTemplate(
          bundle.clashRulesNote,
          ['rules', 'unreachable', 'issues'],
          [String(src.ruleCount), String(src.unreachableRuleCount), String(src.ruleIssueCount)]
        );
      }
      for (let i = 0; i < src.groups.length && rows.length < CLASH_GROUP_MAX_VIEW_ROWS; i++) {
        const g: ClashSavedGroup = src.groups[i];
        const state: ClashGroupLiveState = ClashGroupRuntime.liveState(g, primaryProfileId, failoverEnabled, failoverCandidateIds);
        const mapping: ClashGroupMapping = ClashGroupRuntime.effectiveMapping(g);
        const issueTexts: Array<string> = g.issues.map((c: ClashGroupIssueCode): string => ClashGroupRuntime.describeIssue(c, bundle));
        if (g.unresolvedLeafCount > 0) {
          issueTexts.push(LocaleManager.fillCount(bundle.clashGroupUnresolved, g.unresolvedLeafCount));
        }
        const options: Array<ClashGroupNodeOption> = [];
        for (let k = 0; k < g.leafProfileIds.length && options.length < CLASH_GROUP_MAX_OPTIONS; k++) {
          const pid: string = g.leafProfileIds[k];
          const nm: string = nodeNameOf(pid);
          options.push({ profileId: pid, name: nm.length > 0 ? nm : pid, selected: pid === g.selectedProfileId });
        }
        rows.push({
          key: `${src.sourceId}|${g.name}`,
          sourceId: src.sourceId,
          sourceLabel: label,
          sourceNote: i === 0 ? note : '',
          groupName: g.name,
          title: LocaleManager.fillTemplate(
            bundle.clashGroupLine,
            ['name', 'kind', 'nodes', 'eq'],
            [g.name, ClashGroupRuntime.describeKind(g.kind, bundle), String(g.leafProfileIds.length),
              ClashGroupRuntime.describeEquivalence(g.equivalence, bundle)]
          ),
          state: state,
          stateText: ClashGroupRuntime.describeLiveState(state, nodeNameOf(primaryProfileId), bundle),
          issuesText: issueTexts.join(sep),
          canPick: mapping === 'manual_select' && options.length > 0,
          canSmartPick: mapping === 'on_demand_pick' && g.leafProfileIds.length > 0,
          canUseAsFailover: mapping === 'failover_list' && g.leafProfileIds.length > 0,
          isUserDecides: g.mapping === 'user_decides',
          decision: g.decision,
          options: options
        });
      }
    }
    return rows;
  }
}
