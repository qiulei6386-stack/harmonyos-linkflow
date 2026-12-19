import { Sanitizer } from '../common/Sanitizer';
import type {
  AuthorizedOutboundProfile,
  ClashCompiledGroupOutbound,
  ClashCompiledGroupPlan,
  ClashCompiledLeafOutbound
} from './ProfileConfigManager';
import type { StoredProfileMeta } from './ProfileStore';
import type { AppServiceNodeBinding } from './SplitTunnelStore';

export type ClashGroupTypeKind =
  | 'select'
  | 'url-test'
  | 'fallback'
  | 'load-balance'
  | 'relay'
  | 'unsupported';

export type ClashMemberKind =
  | 'profile'
  | 'group'
  | 'builtin_direct'
  | 'builtin_reject'
  | 'missing'
  | 'unsupported_target'
  | 'cycle_broken';

export interface ParsedRawClashGroup {
  name: string;
  rawType: string;
  normalizedType: ClashGroupTypeKind;
  rawMembers: Array<string>;
  url: string;
  intervalSec: number;
  toleranceMs: number;
  strategy: string;
  usesProviders: boolean;
  hasFilter: boolean;
}

export interface ClashGroupMemberRef {
  /** Stable key: 'profile:<profileId>', 'group:<groupId>', 'direct', or 'invalid:<index>:<name>' */
  memberKey: string;
  rawName: string;
  displayLabel: string;
  kind: ClashMemberKind;
  profileId: string;
  targetGroupId: string;
  executable: boolean;
  issueNote: string;
}

export interface ClashExecutableGroupRecord {
  groupId: string;
  name: string;
  groupType: 'select' | 'url-test';
  members: Array<ClashGroupMemberRef>;
  /** Stable memberKey currently selected (for 'select' groups; persisted across updates). */
  selectedMemberKey: string;
  /** Bounded HTTPS probe URL for url-test (empty if omitted/insecure). */
  urlTestUrl: string;
  /** Bounded interval in seconds (>= 300s for mobile battery safety). */
  urlTestIntervalSec: number;
  /** Bounded latency tolerance in ms [50, 500]. */
  urlTestToleranceMs: number;
  hasCycleTrimmed: boolean;
  missingMemberNames: Array<string>;
  warnings: Array<string>;
}

export interface ClashUnsupportedGroupRecord {
  name: string;
  rawType: string;
  reasonCode: string;
  reasonMessage: string;
  memberCount: number;
}

export interface ClashSelectionDriftNotice {
  groupId: string;
  groupName: string;
  previousMemberKey: string;
  nextMemberKey: string;
  reasonCode: 'MEMBER_REMOVED' | 'MEMBER_UNEXECUTABLE' | 'NO_PROXY_MEMBER_LEFT';
  message: string;
}

export interface ClashProxyGroupAnalysis {
  sourceId: string;
  sourceName: string;
  hasAnyProxyGroups: boolean;
  executableGroups: Array<ClashExecutableGroupRecord>;
  unsupportedGroups: Array<ClashUnsupportedGroupRecord>;
  duplicateNodeNameWarnings: Array<string>;
  cycleWarnings: Array<string>;
  missingMemberWarnings: Array<string>;
  driftNotices: Array<ClashSelectionDriftNotice>;
}

export interface ClashDedicatedConflictItem {
  serviceId: string;
  dedicatedProfileId: string;
  dedicatedProfileName: string;
  conflictKind: 'DEDICATED_TAKES_PRIORITY' | 'DEDICATED_NODE_DELETED';
  message: string;
}

export interface ClashRuntimeCompileResult {
  ok: boolean;
  errorCode: string;
  errorMessage: string;
  plan: ClashCompiledGroupPlan | null;
  effectiveDisplaySummary: string;
  dedicatedConflicts: Array<ClashDedicatedConflictItem>;
  warnings: Array<string>;
}

export interface ClashSelectionSnapshotEntry {
  groupId: string;
  selectedMemberKey: string;
}

export interface ClashProfileResolver {
  resolveProfile(profileId: string): AuthorizedOutboundProfile | null;
}

export interface ClashGroupRefreshDiff {
  hasGroupDelta: boolean;
  groupsCleared: boolean;
  activeGroupRemoved: boolean;
  activeGroupChanged: boolean;
  addedGroupCount: number;
  removedGroupCount: number;
  changedGroupCount: number;
  summaryZh: string;
}

export interface ClashPriorSourceSnapshot {
  sourceId: string;
  executableGroups: Array<ClashExecutableGroupRecord>;
  unsupportedGroups: Array<ClashUnsupportedGroupRecord>;
}

const RESERVED_BUILTIN_GROUP_NAMES: Array<string> = ['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS'];
const MIN_URLTEST_INTERVAL_SEC: number = 300;
const MAX_URLTEST_INTERVAL_SEC: number = 3600;
const DEFAULT_URLTEST_INTERVAL_SEC: number = 600;
const MIN_URLTEST_TOLERANCE_MS: number = 50;
const MAX_URLTEST_TOLERANCE_MS: number = 500;
const DEFAULT_URLTEST_TOLERANCE_MS: number = 150;

/**
 * Pure Clash / Mihomo `proxy-groups:` compatibility engine:
 * - Parses block & inline flow-map YAML proxy-groups with url/interval/tolerance/strategy/use/filter.
 * - Explicitly distinguishes:
 *     - `select`   -> executable sing-box `selector` outbound with persisted user choice by stable ID.
 *     - `url-test` -> executable sing-box `urltest` outbound with bounded HTTPS url / interval / tolerance.
 *     - `fallback` -> NOT natively equivalent in sing-box v1.14.9 (explicitly listed as unsupported;
 *                     never falsely claimed imported and never auto-routed to DIRECT).
 *     - `load-balance` / `relay` / `use:` proxy-providers / `filter:` dynamic groups -> explicitly unsupported.
 * - Handles missing members, duplicate group/node names, nested DAGs with cycle breaking,
 *   subscription refresh reconciliation (preserving valid user choices by stable profileId),
 *   and per-app dedicated node conflict reporting.
 */
export class ClashProxyGroupManager {
  public static buildStableGroupId(sourceId: string, groupName: string): string {
    const norm: string = `${sourceId.trim()}::${groupName.trim().toLowerCase()}`;
    return `cg_${ClashProxyGroupManager.fnv1aHex(norm)}`;
  }

  public static buildProfileMemberKey(profileId: string): string {
    return `profile:${profileId.trim()}`;
  }

  public static buildGroupMemberKey(groupId: string): string {
    return `group:${groupId.trim()}`;
  }

  public static buildLeafOutboundTag(profileId: string): string {
    return `cg-node-${ClashProxyGroupManager.fnv1aHex(profileId.trim())}`;
  }

  public static buildGroupOutboundTag(groupId: string): string {
    return `cg-grp-${ClashProxyGroupManager.fnv1aHex(groupId.trim())}`;
  }

  public static parseProxyGroupsFromClashYaml(yamlText: string): Array<ParsedRawClashGroup> {
    const lines: Array<string> = yamlText.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    let startIdx: number = -1;
    let baseIndent: number = 0;
    for (let i = 0; i < lines.length; i++) {
      const stripped: string = ClashProxyGroupManager.stripComment(lines[i]);
      if (/^proxy-groups\s*:\s*$/i.test(stripped)) {
        startIdx = i + 1;
        baseIndent = ClashProxyGroupManager.leadingSpaces(lines[i]);
        break;
      }
    }
    if (startIdx < 0) {
      return [];
    }

    const parsed: Array<ParsedRawClashGroup> = [];
    let curName: string = '';
    let curType: string = '';
    let curMembers: Array<string> = [];
    let curUrl: string = '';
    let curInterval: number = 0;
    let curTolerance: number = 0;
    let curStrategy: string = '';
    let curUsesProviders: boolean = false;
    let curHasFilter: boolean = false;
    let listField: '' | 'proxies' | 'use' = '';
    let listFieldIndent: number = -1;

    const flush = (): void => {
      if (curName.trim().length === 0) {
        return;
      }
      const normType: ClashGroupTypeKind = ClashProxyGroupManager.normalizeGroupType(curType);
      parsed.push({
        name: Sanitizer.redactText(curName.trim()).substring(0, 64),
        rawType: curType.trim().length > 0 ? curType.trim() : 'unknown',
        normalizedType: normType,
        rawMembers: curMembers.slice(),
        url: curUrl.trim(),
        intervalSec: curInterval,
        toleranceMs: curTolerance,
        strategy: curStrategy.trim(),
        usesProviders: curUsesProviders,
        hasFilter: curHasFilter
      });
      curName = '';
      curType = '';
      curMembers = [];
      curUrl = '';
      curInterval = 0;
      curTolerance = 0;
      curStrategy = '';
      curUsesProviders = false;
      curHasFilter = false;
      listField = '';
      listFieldIndent = -1;
    };

    const applyKeyValue = (k: string, rawVal: string, indent: number): void => {
      const key: string = k.trim().toLowerCase();
      const val: string = rawVal.trim();
      if (key === 'name') {
        listField = '';
        curName = ClashProxyGroupManager.unquote(val);
      } else if (key === 'type') {
        listField = '';
        curType = ClashProxyGroupManager.unquote(val);
      } else if (key === 'url') {
        listField = '';
        curUrl = ClashProxyGroupManager.unquote(val);
      } else if (key === 'interval') {
        listField = '';
        const n: number = parseInt(ClashProxyGroupManager.unquote(val), 10);
        curInterval = isNaN(n) ? 0 : n;
      } else if (key === 'tolerance') {
        listField = '';
        const n: number = parseInt(ClashProxyGroupManager.unquote(val), 10);
        curTolerance = isNaN(n) ? 0 : n;
      } else if (key === 'strategy') {
        listField = '';
        curStrategy = ClashProxyGroupManager.unquote(val);
      } else if (key === 'filter' || key === 'exclude-filter') {
        listField = '';
        if (ClashProxyGroupManager.unquote(val).length > 0) {
          curHasFilter = true;
        }
      } else if (key === 'use') {
        if (val.startsWith('[') && val.endsWith(']')) {
          const items: Array<string> = ClashProxyGroupManager.splitTopLevelCommas(val.substring(1, val.length - 1));
          if (items.some((s: string): boolean => s.trim().length > 0)) {
            curUsesProviders = true;
          }
          listField = '';
        } else {
          curUsesProviders = true;
          listField = 'use';
          listFieldIndent = indent;
        }
      } else if (key === 'proxies') {
        if (val.startsWith('[') && val.endsWith(']')) {
          const items: Array<string> = ClashProxyGroupManager.splitTopLevelCommas(val.substring(1, val.length - 1));
          for (let j = 0; j < items.length; j++) {
            const cleanItem: string = ClashProxyGroupManager.unquote(items[j].trim());
            if (cleanItem.length > 0) {
              curMembers.push(cleanItem);
            }
          }
          listField = '';
        } else {
          listField = 'proxies';
          listFieldIndent = indent;
        }
      } else {
        listField = '';
      }
    };

    for (let i = startIdx; i < lines.length; i++) {
      const rawLine: string = lines[i];
      const noComment: string = ClashProxyGroupManager.stripComment(rawLine);
      if (noComment.length === 0) {
        continue;
      }
      const indent: number = ClashProxyGroupManager.leadingSpaces(rawLine);
      if (indent <= baseIndent && !noComment.startsWith('-')) {
        break;
      }
      if (noComment.startsWith('- ')) {
        const afterDash: string = noComment.substring(2).trim();
        if (
          listField !== '' &&
          indent > listFieldIndent &&
          !afterDash.startsWith('name:') &&
          !afterDash.startsWith('{')
        ) {
          if (listField === 'proxies') {
            const cleanItem: string = ClashProxyGroupManager.unquote(afterDash);
            if (cleanItem.length > 0) {
              curMembers.push(cleanItem);
            }
          } else if (listField === 'use') {
            curUsesProviders = true;
          }
          continue;
        }
        flush();
        if (afterDash.startsWith('{')) {
          const inner: string = ClashProxyGroupManager.extractBalancedBraces(afterDash);
          const pairs: Array<string> = ClashProxyGroupManager.splitTopLevelCommas(inner);
          for (let p = 0; p < pairs.length; p++) {
            const colon: number = ClashProxyGroupManager.findTopLevelColon(pairs[p]);
            if (colon > 0) {
              applyKeyValue(pairs[p].substring(0, colon), pairs[p].substring(colon + 1), indent);
            }
          }
          flush();
          continue;
        }
        const colon: number = ClashProxyGroupManager.findTopLevelColon(afterDash);
        if (colon > 0) {
          applyKeyValue(afterDash.substring(0, colon), afterDash.substring(colon + 1), indent + 2);
        }
        continue;
      }
      const colon: number = ClashProxyGroupManager.findTopLevelColon(noComment);
      if (colon > 0) {
        applyKeyValue(noComment.substring(0, colon), noComment.substring(colon + 1), indent);
      }
    }
    flush();
    return parsed;
  }

  /**
   * Analyzes Clash YAML `proxy-groups:` against actual imported StoredProfileMeta records,
   * binds members to stable profileId/groupId, detects duplicate names, missing members,
   * cycles, unsupported types (`fallback`, `load-balance`, `relay`, `use:`, `filter:`),
   * and reconciles persisted user selections across subscription refreshes.
   */
  public static analyzeAndReconcileClashYaml(
    yamlText: string,
    sourceId: string,
    sourceName: string,
    sourceProfiles: Array<StoredProfileMeta>,
    priorSelections: Array<ClashSelectionSnapshotEntry> = []
  ): ClashProxyGroupAnalysis {
    const rawGroups: Array<ParsedRawClashGroup> = ClashProxyGroupManager.parseProxyGroupsFromClashYaml(yamlText);
    const executableGroups: Array<ClashExecutableGroupRecord> = [];
    const unsupportedGroups: Array<ClashUnsupportedGroupRecord> = [];
    const duplicateNodeNameWarnings: Array<string> = [];
    const cycleWarnings: Array<string> = [];
    const missingMemberWarnings: Array<string> = [];
    const driftNotices: Array<ClashSelectionDriftNotice> = [];

    if (rawGroups.length === 0) {
      return {
        sourceId: sourceId,
        sourceName: sourceName,
        hasAnyProxyGroups: false,
        executableGroups: [],
        unsupportedGroups: [],
        duplicateNodeNameWarnings: [],
        cycleWarnings: [],
        missingMemberWarnings: [],
        driftNotices: []
      };
    }

    // Index imported profiles by exact trimmed name (case-sensitive first, then case-insensitive)
    // and flag duplicate node names within the same subscription!
    const profilesByExactName: Map<string, Array<StoredProfileMeta>> = new Map<string, Array<StoredProfileMeta>>();
    const profilesByLowerName: Map<string, Array<StoredProfileMeta>> = new Map<string, Array<StoredProfileMeta>>();
    for (let i = 0; i < sourceProfiles.length; i++) {
      const m: StoredProfileMeta = sourceProfiles[i];
      const exactKey: string = m.name.trim();
      const lowerKey: string = exactKey.toLowerCase();
      const exList: Array<StoredProfileMeta> = profilesByExactName.get(exactKey) ?? [];
      exList.push(m);
      profilesByExactName.set(exactKey, exList);
      const loList: Array<StoredProfileMeta> = profilesByLowerName.get(lowerKey) ?? [];
      loList.push(m);
      profilesByLowerName.set(lowerKey, loList);
    }
    const reportedDupNodeNames: Set<string> = new Set<string>();
    profilesByExactName.forEach((list: Array<StoredProfileMeta>, name: string) => {
      if (list.length > 1 && !reportedDupNodeNames.has(name.toLowerCase())) {
        reportedDupNodeNames.add(name.toLowerCase());
        duplicateNodeNameWarnings.push(
          `订阅内存在 ${list.length} 个重名节点「${name}」，策略组成员已稳定绑定至首个节点 ID (${list[0].profileId})，请留意区分。`
        );
      }
    });

    // Pass 1: Classify group names, detect duplicates & builtin collisions & unsupported group types
    const seenGroupNamesLower: Set<string> = new Set<string>();
    const candidateExecMap: Map<string, ParsedRawClashGroup> = new Map<string, ParsedRawClashGroup>();
    const candidateGroupIdByLowerName: Map<string, string> = new Map<string, string>();
    const unsupportedGroupNamesLower: Set<string> = new Set<string>();
    const orderedCandidateLowerNames: Array<string> = [];

    for (let i = 0; i < rawGroups.length; i++) {
      const g: ParsedRawClashGroup = rawGroups[i];
      const lowerName: string = g.name.trim().toLowerCase();
      const upperName: string = g.name.trim().toUpperCase();

      if (RESERVED_BUILTIN_GROUP_NAMES.indexOf(upperName) >= 0) {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'ERR_BUILTIN_NAME_COLLISION',
          reasonMessage: `策略组「${g.name}」与内置关键字冲突，已拒绝导入（禁止覆盖内置动作）。`,
          memberCount: g.rawMembers.length
        });
        unsupportedGroupNamesLower.add(lowerName);
        continue;
      }

      if (seenGroupNamesLower.has(lowerName)) {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'ERR_DUPLICATE_GROUP_NAME',
          reasonMessage: `存在重名策略组「${g.name}」，重复定义已拒绝并列为不支持（保留首个定义）。`,
          memberCount: g.rawMembers.length
        });
        continue;
      }
      seenGroupNamesLower.add(lowerName);

      if (g.usesProviders) {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'UNSUPPORTED_PROXY_PROVIDER',
          reasonMessage: `策略组「${g.name}」依赖 proxy-providers (use)，LinkFlow 不自动拉取外部节点集，已列为不支持。`,
          memberCount: g.rawMembers.length
        });
        unsupportedGroupNamesLower.add(lowerName);
        continue;
      }

      if (g.hasFilter) {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'UNSUPPORTED_DYNAMIC_FILTER',
          reasonMessage: `策略组「${g.name}」依赖动态正则筛选 (filter/exclude-filter)，已列为不支持。`,
          memberCount: g.rawMembers.length
        });
        unsupportedGroupNamesLower.add(lowerName);
        continue;
      }

      if (g.normalizedType === 'fallback') {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'UNSUPPORTED_FALLBACK_NO_EQUIVALENT',
          reasonMessage: `fallback 顺序故障转移组在 sing-box 无原生等效出站（urltest 按最低延迟而非严格顺序切换），已列为不支持；如需故障切换请使用 LinkFlow「自动换备用节点」。`,
          memberCount: g.rawMembers.length
        });
        unsupportedGroupNamesLower.add(lowerName);
        continue;
      }

      if (g.normalizedType === 'load-balance') {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'UNSUPPORTED_LOAD_BALANCE',
          reasonMessage: `load-balance 负载均衡组（strategy=${g.strategy || 'default'}）在 sing-box 无等效出站，已明确列为不支持。`,
          memberCount: g.rawMembers.length
        });
        unsupportedGroupNamesLower.add(lowerName);
        continue;
      }

      if (g.normalizedType === 'relay' || g.normalizedType === 'unsupported') {
        unsupportedGroups.push({
          name: g.name,
          rawType: g.rawType,
          reasonCode: 'UNSUPPORTED_GROUP_TYPE',
          reasonMessage: `暂不支持 ${g.rawType} 类型策略组，无法等效执行，已拒绝导入。`,
          memberCount: g.rawMembers.length
        });
        unsupportedGroupNamesLower.add(lowerName);
        continue;
      }

      // Executable candidate: 'select' or 'url-test'
      const gid: string = ClashProxyGroupManager.buildStableGroupId(sourceId, g.name);
      candidateExecMap.set(lowerName, g);
      candidateGroupIdByLowerName.set(lowerName, gid);
      orderedCandidateLowerNames.push(lowerName);
    }

    // Pass 2: Resolve raw members for each executable candidate (stable profileId / groupId / missing / unsupported)
    const draftGroupsById: Map<string, ClashExecutableGroupRecord> = new Map<string, ClashExecutableGroupRecord>();
    const draftGroupIdsOrdered: Array<string> = [];

    for (let i = 0; i < orderedCandidateLowerNames.length; i++) {
      const lowerName: string = orderedCandidateLowerNames[i];
      const g: ParsedRawClashGroup = candidateExecMap.get(lowerName)!;
      const gid: string = candidateGroupIdByLowerName.get(lowerName)!;
      const resolvedMembers: Array<ClashGroupMemberRef> = [];
      const seenMemberKeys: Set<string> = new Set<string>();
      const missingHere: Array<string> = [];
      const warningsHere: Array<string> = [];

      for (let m = 0; m < g.rawMembers.length; m++) {
        const rawM: string = g.rawMembers[m].trim();
        if (rawM.length === 0) {
          continue;
        }
        const rawUpper: string = rawM.toUpperCase();
        const rawLower: string = rawM.toLowerCase();

        // 1. Self-reference cycle!
        if (rawLower === lowerName) {
          cycleWarnings.push(`策略组「${g.name}」存在自引用循环，已断开自引用边。`);
          warningsHere.push(`已断开对自身的循环引用「${rawM}」。`);
          resolvedMembers.push({
            memberKey: `cycle:${m}:${rawM}`,
            rawName: rawM,
            displayLabel: rawM,
            kind: 'cycle_broken',
            profileId: '',
            targetGroupId: gid,
            executable: false,
            issueNote: '循环引用已断开'
          });
          continue;
        }

        // 2. Built-in DIRECT (only explicit DIRECT in select, NEVER added automatically, NEVER allowed as sole proxy!)
        if (rawUpper === 'DIRECT' && !candidateGroupIdByLowerName.has(rawLower)) {
          if (g.normalizedType === 'url-test') {
            warningsHere.push('url-test 测速组不支持 DIRECT 作为测速成员，已跳过 DIRECT。');
            resolvedMembers.push({
              memberKey: `unsupported:${m}:DIRECT`,
              rawName: rawM,
              displayLabel: 'DIRECT',
              kind: 'unsupported_target',
              profileId: '',
              targetGroupId: '',
              executable: false,
              issueNote: 'url-test 不支持 DIRECT 成员'
            });
          } else if (!seenMemberKeys.has('direct')) {
            seenMemberKeys.add('direct');
            resolvedMembers.push({
              memberKey: 'direct',
              rawName: rawM,
              displayLabel: 'DIRECT（显式直连）',
              kind: 'builtin_direct',
              profileId: '',
              targetGroupId: '',
              executable: true,
              issueNote: ''
            });
          }
          continue;
        }

        // 3. Built-in REJECT / PASS
        if ((rawUpper === 'REJECT' || rawUpper === 'REJECT-DROP' || rawUpper === 'PASS') && !candidateGroupIdByLowerName.has(rawLower)) {
          resolvedMembers.push({
            memberKey: `reject:${m}:${rawUpper}`,
            rawName: rawM,
            displayLabel: rawM,
            kind: 'builtin_reject',
            profileId: '',
            targetGroupId: '',
            executable: false,
            issueNote: '暂不支持 REJECT/PASS 拦截动作，已跳过'
          });
          continue;
        }

        // 4. Nested executable group reference
        const nestedGid: string | undefined = candidateGroupIdByLowerName.get(rawLower);
        if (nestedGid !== undefined) {
          const mk: string = ClashProxyGroupManager.buildGroupMemberKey(nestedGid);
          if (!seenMemberKeys.has(mk)) {
            seenMemberKeys.add(mk);
            resolvedMembers.push({
              memberKey: mk,
              rawName: rawM,
              displayLabel: rawM,
              kind: 'group',
              profileId: '',
              targetGroupId: nestedGid,
              executable: true,
              issueNote: ''
            });
          }
          continue;
        }

        // 5. Reference to an unsupported group (e.g. fallback / load-balance / relay) -> explicit unsupported_target!
        if (unsupportedGroupNamesLower.has(rawLower)) {
          warningsHere.push(`成员「${rawM}」指向不支持的策略组，已跳过（不会自动直连）。`);
          resolvedMembers.push({
            memberKey: `unsupported_grp:${m}:${rawM}`,
            rawName: rawM,
            displayLabel: rawM,
            kind: 'unsupported_target',
            profileId: '',
            targetGroupId: '',
            executable: false,
            issueNote: '指向不支持的策略组'
          });
          continue;
        }

        // 6. Imported node profile binding by stable profileId
        const exactMatches: Array<StoredProfileMeta> | undefined = profilesByExactName.get(rawM);
        const matchedList: Array<StoredProfileMeta> | undefined = exactMatches !== undefined
          ? exactMatches
          : profilesByLowerName.get(rawLower);
        if (matchedList !== undefined && matchedList.length > 0) {
          const bound: StoredProfileMeta = matchedList[0];
          const mk: string = ClashProxyGroupManager.buildProfileMemberKey(bound.profileId);
          if (!seenMemberKeys.has(mk)) {
            seenMemberKeys.add(mk);
            resolvedMembers.push({
              memberKey: mk,
              rawName: rawM,
              displayLabel: bound.name,
              kind: 'profile',
              profileId: bound.profileId,
              targetGroupId: '',
              executable: true,
              issueNote: matchedList.length > 1 ? `存在 ${matchedList.length} 个重名节点，已绑定首个稳定 ID` : ''
            });
          }
          continue;
        }

        // 7. Missing / unknown member -> NEVER silently fall back to DIRECT!
        missingHere.push(rawM);
        missingMemberWarnings.push(`策略组「${g.name}」引用的成员「${rawM}」缺失或未成功导入，已跳过。`);
        resolvedMembers.push({
          memberKey: `missing:${m}:${rawM}`,
          rawName: rawM,
          displayLabel: rawM,
          kind: 'missing',
          profileId: '',
          targetGroupId: '',
          executable: false,
          issueNote: '缺失节点或策略组'
        });
      }

      // Clamp url-test parameters safely (HTTPS only, interval >= 300s, tolerance [50, 500])
      let safeUrl: string = '';
      if (g.normalizedType === 'url-test' && g.url.length > 0) {
        if (g.url.toLowerCase().startsWith('https://')) {
          safeUrl = g.url;
        } else {
          warningsHere.push('url-test 测速地址为非 HTTPS，已改用 sing-box 默认 HTTPS 测速地址以防明文泄露。');
        }
      }
      const boundedInterval: number = g.intervalSec > 0
        ? Math.min(MAX_URLTEST_INTERVAL_SEC, Math.max(MIN_URLTEST_INTERVAL_SEC, g.intervalSec))
        : DEFAULT_URLTEST_INTERVAL_SEC;
      const boundedTolerance: number = g.toleranceMs > 0
        ? Math.min(MAX_URLTEST_TOLERANCE_MS, Math.max(MIN_URLTEST_TOLERANCE_MS, g.toleranceMs))
        : DEFAULT_URLTEST_TOLERANCE_MS;

      draftGroupsById.set(gid, {
        groupId: gid,
        name: g.name,
        groupType: g.normalizedType as 'select' | 'url-test',
        members: resolvedMembers,
        selectedMemberKey: '',
        urlTestUrl: safeUrl,
        urlTestIntervalSec: boundedInterval,
        urlTestToleranceMs: boundedTolerance,
        hasCycleTrimmed: resolvedMembers.some((x: ClashGroupMemberRef): boolean => x.kind === 'cycle_broken'),
        missingMemberNames: missingHere,
        warnings: warningsHere
      });
      draftGroupIdsOrdered.push(gid);
    }

    // Pass 3: Detect & break multi-hop cycles (e.g. A -> B -> A) via 3-color DFS
    const dfsColor: Map<string, number> = new Map<string, number>();
    const breakCyclesFrom = (gid: string, stackNames: Array<string>): void => {
      dfsColor.set(gid, 1);
      const grp: ClashExecutableGroupRecord | undefined = draftGroupsById.get(gid);
      if (grp !== undefined) {
        for (let m = 0; m < grp.members.length; m++) {
          const mem: ClashGroupMemberRef = grp.members[m];
          if (!mem.executable || mem.kind !== 'group') {
            continue;
          }
          const targetId: string = mem.targetGroupId;
          const tColor: number = dfsColor.get(targetId) ?? 0;
          if (tColor === 1) {
            // Back-edge -> cycle! Break this edge cleanly!
            const targetGrp: ClashExecutableGroupRecord | undefined = draftGroupsById.get(targetId);
            const pathDesc: string = `${stackNames.join(' → ')} → ${targetGrp !== undefined ? targetGrp.name : mem.rawName}`;
            cycleWarnings.push(`检测到嵌套策略组循环（${pathDesc}），已断开循环边以防止死循环。`);
            grp.hasCycleTrimmed = true;
            if (targetGrp !== undefined) {
              targetGrp.hasCycleTrimmed = true;
            }
            grp.warnings.push(`已断开循环嵌套边：${pathDesc}`);
            mem.kind = 'cycle_broken';
            mem.executable = false;
            mem.issueNote = '嵌套循环已断开';
          } else if (tColor === 0 && draftGroupsById.has(targetId)) {
            const targetGrp: ClashExecutableGroupRecord = draftGroupsById.get(targetId)!;
            breakCyclesFrom(targetId, stackNames.concat([targetGrp.name]));
          }
        }
      }
      dfsColor.set(gid, 2);
    };
    for (let i = 0; i < draftGroupIdsOrdered.length; i++) {
      const gid: string = draftGroupIdsOrdered[i];
      if ((dfsColor.get(gid) ?? 0) === 0) {
        const grp: ClashExecutableGroupRecord = draftGroupsById.get(gid)!;
        breakCyclesFrom(gid, [grp.name]);
      }
    }

    // Pass 4: Fixed-point pruning — any group with ZERO reachable proxy leaf nodes CANNOT execute
    // (never silently execute a group containing only missing/cycle/DIRECT members!).
    const canReachProxyLeaf = (gid: string, visited: Set<string>): boolean => {
      if (visited.has(gid)) {
        return false;
      }
      visited.add(gid);
      const grp: ClashExecutableGroupRecord | undefined = draftGroupsById.get(gid);
      if (grp === undefined) {
        return false;
      }
      for (let m = 0; m < grp.members.length; m++) {
        const mem: ClashGroupMemberRef = grp.members[m];
        if (!mem.executable) {
          continue;
        }
        if (mem.kind === 'profile') {
          return true;
        }
        if (mem.kind === 'group' && canReachProxyLeaf(mem.targetGroupId, visited)) {
          return true;
        }
      }
      return false;
    };

    const prunedGroupIds: Set<string> = new Set<string>();
    for (let i = 0; i < draftGroupIdsOrdered.length; i++) {
      const gid: string = draftGroupIdsOrdered[i];
      if (!canReachProxyLeaf(gid, new Set<string>())) {
        prunedGroupIds.add(gid);
      }
    }

    // Remove references to pruned groups and move pruned groups to unsupportedGroups honestly
    const priorSelMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < priorSelections.length; i++) {
      priorSelMap.set(priorSelections[i].groupId, priorSelections[i].selectedMemberKey);
    }

    for (let i = 0; i < draftGroupIdsOrdered.length; i++) {
      const gid: string = draftGroupIdsOrdered[i];
      const grp: ClashExecutableGroupRecord = draftGroupsById.get(gid)!;
      if (prunedGroupIds.has(gid)) {
        unsupportedGroups.push({
          name: grp.name,
          rawType: grp.groupType,
          reasonCode: grp.hasCycleTrimmed ? 'ERR_CYCLIC_OR_EMPTY_GROUP' : 'ERR_NO_EXECUTABLE_PROXY_MEMBERS',
          reasonMessage: grp.hasCycleTrimmed
            ? `策略组「${grp.name}」断开循环后无可用代理节点成员，已禁止导入（不会自动回退直连）。`
            : `策略组「${grp.name}」没有可执行的代理节点成员，已拒绝导入（不会自动回退直连）。`,
          memberCount: grp.members.length
        });
        continue;
      }

      // Mark any member pointing to a pruned nested group as unexecutable
      for (let m = 0; m < grp.members.length; m++) {
        const mem: ClashGroupMemberRef = grp.members[m];
        if (mem.kind === 'group' && prunedGroupIds.has(mem.targetGroupId)) {
          mem.kind = 'unsupported_target';
          mem.executable = false;
          mem.issueNote = '嵌套子组无可用代理节点';
        }
      }

      // Reconcile persisted selection by stable memberKey (profile:<id> or group:<id>)
      const priorKey: string = priorSelMap.get(gid) ?? '';
      const validExecMembers: Array<ClashGroupMemberRef> = grp.members.filter(
        (m: ClashGroupMemberRef): boolean => m.executable
      );
      // Preferred fallback strictly picks first executable PROXY (profile or group), NEVER auto-picking DIRECT!
      let firstProxyMemberKey: string = '';
      for (let m = 0; m < validExecMembers.length; m++) {
        if (validExecMembers[m].kind === 'profile' || validExecMembers[m].kind === 'group') {
          firstProxyMemberKey = validExecMembers[m].memberKey;
          break;
        }
      }

      if (grp.groupType === 'select') {
        if (priorKey.length > 0) {
          const priorStillValid: boolean = validExecMembers.some(
            (m: ClashGroupMemberRef): boolean => m.memberKey === priorKey
          );
          if (priorStillValid) {
            grp.selectedMemberKey = priorKey;
          } else {
            grp.selectedMemberKey = firstProxyMemberKey;
            driftNotices.push({
              groupId: gid,
              groupName: grp.name,
              previousMemberKey: priorKey,
              nextMemberKey: firstProxyMemberKey,
              reasonCode: firstProxyMemberKey.length > 0 ? 'MEMBER_REMOVED' : 'NO_PROXY_MEMBER_LEFT',
              message: firstProxyMemberKey.length > 0
                ? `订阅更新后策略组「${grp.name}」原已选成员已不存在，已切换至首个可用代理成员（不会自动直连）。`
                : `订阅更新后策略组「${grp.name}」无可用代理成员，请手动核对。`
            });
          }
        } else {
          grp.selectedMemberKey = firstProxyMemberKey;
        }
      } else {
        grp.selectedMemberKey = firstProxyMemberKey;
      }

      executableGroups.push(grp);
    }

    return {
      sourceId: sourceId,
      sourceName: sourceName,
      hasAnyProxyGroups: true,
      executableGroups: executableGroups,
      unsupportedGroups: unsupportedGroups,
      duplicateNodeNameWarnings: duplicateNodeNameWarnings,
      cycleWarnings: cycleWarnings,
      missingMemberWarnings: missingMemberWarnings,
      driftNotices: driftNotices
    };
  }

  /**
   * Detects conflicts between an active Clash proxy-group routing root and per-app/service
   * dedicated node bindings (SplitTunnelStore). Dedicated node bindings ALWAYS retain explicit
   * priority in ProfileConfigManager and are surfaced clearly instead of silently overwritten.
   */
  public static detectDedicatedNodeConflicts(
    rootGroup: ClashExecutableGroupRecord,
    dedicatedBindings: Array<AppServiceNodeBinding>,
    existingProfileIds: Set<string>
  ): Array<ClashDedicatedConflictItem> {
    const conflicts: Array<ClashDedicatedConflictItem> = [];
    const seenServices: Set<string> = new Set<string>();
    for (let i = 0; i < dedicatedBindings.length; i++) {
      const b: AppServiceNodeBinding = dedicatedBindings[i];
      if (b.serviceId.length === 0 || b.profileId.length === 0 || seenServices.has(b.serviceId)) {
        continue;
      }
      seenServices.add(b.serviceId);
      const label: string = b.profileName.length > 0 ? b.profileName : b.profileId;
      if (!existingProfileIds.has(b.profileId)) {
        conflicts.push({
          serviceId: b.serviceId,
          dedicatedProfileId: b.profileId,
          dedicatedProfileName: label,
          conflictKind: 'DEDICATED_NODE_DELETED',
          message: `服务「${b.serviceId}」指定的专用节点「${label}」已删除，启用策略组「${rootGroup.name}」也不会静默覆盖或直连，请先修正专用节点。`
        });
      } else {
        conflicts.push({
          serviceId: b.serviceId,
          dedicatedProfileId: b.profileId,
          dedicatedProfileName: label,
          conflictKind: 'DEDICATED_TAKES_PRIORITY',
          message: `服务「${b.serviceId}」已绑定专用节点「${label}」，仍优先走该专用节点，不受主策略组「${rootGroup.name}」切换影响。`
        });
      }
    }
    return conflicts;
  }

  /**
   * Compiles an active executable Clash proxy group (and all transitively referenced nested
   * executable groups + leaf profiles) into a real sing-box `ClashCompiledGroupPlan` whose
   * root outbound carries tag `'proxy'`.
   * Fail-closed: if credentials/profiles cannot be resolved or zero proxy leaves remain,
   * returns ok=false instead of silently falling back to DIRECT!
   */
  public static groupRequiresUrlTest(
    rootGroupId: string,
    allExecutableGroups: Array<ClashExecutableGroupRecord>
  ): boolean {
    const groupById: Map<string, ClashExecutableGroupRecord> = new Map<string, ClashExecutableGroupRecord>();
    for (let i = 0; i < allExecutableGroups.length; i++) {
      groupById.set(allExecutableGroups[i].groupId, allExecutableGroups[i]);
    }
    const visited: Set<string> = new Set<string>();
    const dfs = (gid: string): boolean => {
      if (visited.has(gid)) {
        return false;
      }
      visited.add(gid);
      const grp: ClashExecutableGroupRecord | undefined = groupById.get(gid);
      if (grp === undefined) {
        return false;
      }
      if (grp.groupType === 'url-test') {
        return true;
      }
      for (let m = 0; m < grp.members.length; m++) {
        const mem: ClashGroupMemberRef = grp.members[m];
        if (mem.executable && mem.kind === 'group' && dfs(mem.targetGroupId)) {
          return true;
        }
      }
      return false;
    };
    return dfs(rootGroupId);
  }

  public static computeGroupRefreshDiff(
    priorDoc: ClashPriorSourceSnapshot | null,
    nextAnalysis: ClashProxyGroupAnalysis,
    activeSourceId: string,
    activeGroupId: string
  ): ClashGroupRefreshDiff {
    const buildExecSig = (g: ClashExecutableGroupRecord): string => {
      const mSigs: Array<string> = g.members.map(
        (m: ClashGroupMemberRef): string => `${m.memberKey}:${m.kind}:${m.executable ? '1' : '0'}`
      );
      return `${g.groupId}|${g.name}|${g.groupType}|${g.urlTestUrl}|${g.urlTestIntervalSec}|${g.urlTestToleranceMs}|${mSigs.join(',')}`;
    };
    const buildUnsupSig = (u: ClashUnsupportedGroupRecord): string =>
      `${u.name}|${u.rawType}|${u.reasonCode}|${u.memberCount}`;

    const priorExec: Array<ClashExecutableGroupRecord> = priorDoc !== null ? priorDoc.executableGroups : [];
    const priorUnsup: Array<ClashUnsupportedGroupRecord> = priorDoc !== null ? priorDoc.unsupportedGroups : [];
    const nextExec: Array<ClashExecutableGroupRecord> = nextAnalysis.hasAnyProxyGroups ? nextAnalysis.executableGroups : [];
    const nextUnsup: Array<ClashUnsupportedGroupRecord> = nextAnalysis.hasAnyProxyGroups ? nextAnalysis.unsupportedGroups : [];

    const groupsCleared: boolean = priorDoc !== null &&
      (priorExec.length > 0 || priorUnsup.length > 0) &&
      !nextAnalysis.hasAnyProxyGroups;

    const priorExecMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < priorExec.length; i++) {
      priorExecMap.set(priorExec[i].groupId, buildExecSig(priorExec[i]));
    }
    const nextExecMap: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < nextExec.length; i++) {
      nextExecMap.set(nextExec[i].groupId, buildExecSig(nextExec[i]));
    }

    let added: number = 0;
    let removed: number = 0;
    let changed: number = 0;
    nextExecMap.forEach((sig: string, gid: string) => {
      const prevSig: string | undefined = priorExecMap.get(gid);
      if (prevSig === undefined) {
        added += 1;
      } else if (prevSig !== sig) {
        changed += 1;
      }
    });
    priorExecMap.forEach((_sig: string, gid: string) => {
      if (!nextExecMap.has(gid)) {
        removed += 1;
      }
    });

    const priorUnsupJoined: string = priorUnsup.map(buildUnsupSig).join(';');
    const nextUnsupJoined: string = nextUnsup.map(buildUnsupSig).join(';');
    const unsupChanged: boolean = priorUnsupJoined !== nextUnsupJoined;

    const isActiveSource: boolean = activeSourceId === nextAnalysis.sourceId && activeGroupId.length > 0;
    const activeGroupRemoved: boolean = isActiveSource && priorExecMap.has(activeGroupId) && !nextExecMap.has(activeGroupId);
    const activeGroupChanged: boolean = isActiveSource &&
      priorExecMap.has(activeGroupId) &&
      nextExecMap.has(activeGroupId) &&
      priorExecMap.get(activeGroupId) !== nextExecMap.get(activeGroupId);

    const hasGroupDelta: boolean = groupsCleared || added > 0 || removed > 0 || changed > 0 || unsupChanged;
    let summaryZh: string = '';
    if (groupsCleared) {
      summaryZh = activeGroupRemoved
        ? '警告：本次更新已移除全部 Clash 策略组（包含当前已启用的主路由策略组），确认后将清空策略组并需重新确认出口。'
        : '本次更新已移除该订阅原有的 Clash 策略组。';
    } else if (hasGroupDelta) {
      const parts: Array<string> = [];
      if (added > 0) {
        parts.push(`新增组 ${added}`);
      }
      if (changed > 0) {
        parts.push(`变更组 ${changed}`);
      }
      if (removed > 0) {
        parts.push(`移除组 ${removed}`);
      }
      if (unsupChanged && parts.length === 0) {
        parts.push('不支持策略组清单已变更');
      }
      const activeWarn: string = activeGroupRemoved
        ? ' 警告：当前已启用的主路由策略组将被移除！'
        : (activeGroupChanged ? ' 提示：当前已启用的主路由策略组成员已变化。' : '');
      summaryZh = `Clash 策略组变动（${parts.join(' / ')}）。${activeWarn}`;
    }

    return {
      hasGroupDelta: hasGroupDelta,
      groupsCleared: groupsCleared,
      activeGroupRemoved: activeGroupRemoved,
      activeGroupChanged: activeGroupChanged,
      addedGroupCount: added,
      removedGroupCount: removed,
      changedGroupCount: changed,
      summaryZh: summaryZh
    };
  }

  public static compileGroupForSingBox(
    rootGroupId: string,
    allExecutableGroups: Array<ClashExecutableGroupRecord>,
    resolver: ClashProfileResolver,
    dedicatedBindings: Array<AppServiceNodeBinding> = [],
    existingProfileIds: Set<string> = new Set<string>(),
    allowUrlTestProbe: boolean = false
  ): ClashRuntimeCompileResult {
    const groupById: Map<string, ClashExecutableGroupRecord> = new Map<string, ClashExecutableGroupRecord>();
    for (let i = 0; i < allExecutableGroups.length; i++) {
      groupById.set(allExecutableGroups[i].groupId, allExecutableGroups[i]);
    }
    const root: ClashExecutableGroupRecord | undefined = groupById.get(rootGroupId);
    if (root === undefined) {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_GROUP_NOT_FOUND',
        errorMessage: '未找到指定的可执行 Clash 策略组，已中止连接（不会自动直连）。',
        plan: null,
        effectiveDisplaySummary: '',
        dedicatedConflicts: [],
        warnings: []
      };
    }

    if (!allowUrlTestProbe && ClashProxyGroupManager.groupRequiresUrlTest(rootGroupId, allExecutableGroups)) {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_URLTEST_OPT_IN_REQUIRED',
        errorMessage: `策略组「${root.name}」包含 url-test 主动测速组；为避免未经意愿的后台测速联网，请先开启“允许 Clash url-test 主动测速”后再启用，或改选纯手动 select 策略组。`,
        plan: null,
        effectiveDisplaySummary: '',
        dedicatedConflicts: [],
        warnings: []
      };
    }

    const dedicatedConflicts: Array<ClashDedicatedConflictItem> = ClashProxyGroupManager.detectDedicatedNodeConflicts(
      root,
      dedicatedBindings,
      existingProfileIds
    );
    const leafByTag: Map<string, ClashCompiledLeafOutbound> = new Map<string, ClashCompiledLeafOutbound>();
    const groupOutbounds: Array<ClashCompiledGroupOutbound> = [];
    const compiledGroupIds: Set<string> = new Set<string>();
    const warnings: Array<string> = [];

    const compileRecursive = (gid: string, isRoot: boolean, visiting: Set<string>): string | null => {
      if (visiting.has(gid)) {
        warnings.push(`编译阶段跳过嵌套循环组 ${gid}`);
        return null;
      }
      const grp: ClashExecutableGroupRecord | undefined = groupById.get(gid);
      if (grp === undefined) {
        return null;
      }
      const obTag: string = isRoot ? 'proxy' : ClashProxyGroupManager.buildGroupOutboundTag(gid);
      if (compiledGroupIds.has(gid)) {
        return obTag;
      }

      const nextVisiting: Set<string> = new Set<string>(visiting);
      nextVisiting.add(gid);

      const memberTags: Array<string> = [];
      let defaultMemberTag: string = '';
      let hasProxyMember: boolean = false;

      for (let m = 0; m < grp.members.length; m++) {
        const mem: ClashGroupMemberRef = grp.members[m];
        if (!mem.executable) {
          continue;
        }
        if (mem.kind === 'profile') {
          const resolvedProf: AuthorizedOutboundProfile | null = resolver.resolveProfile(mem.profileId);
          if (resolvedProf === null) {
            warnings.push(`策略组「${grp.name}」成员「${mem.displayLabel}」凭据不可用或已删除，已跳过。`);
            continue;
          }
          const leafTag: string = ClashProxyGroupManager.buildLeafOutboundTag(mem.profileId);
          if (!leafByTag.has(leafTag)) {
            leafByTag.set(leafTag, {
              profileId: mem.profileId,
              outboundTag: leafTag,
              profile: resolvedProf
            });
          }
          if (memberTags.indexOf(leafTag) < 0) {
            memberTags.push(leafTag);
          }
          hasProxyMember = true;
          if (mem.memberKey === grp.selectedMemberKey) {
            defaultMemberTag = leafTag;
          }
        } else if (mem.kind === 'group') {
          const childTag: string | null = compileRecursive(mem.targetGroupId, false, nextVisiting);
          if (childTag !== null) {
            if (memberTags.indexOf(childTag) < 0) {
              memberTags.push(childTag);
            }
            hasProxyMember = true;
            if (mem.memberKey === grp.selectedMemberKey) {
              defaultMemberTag = childTag;
            }
          }
        } else if (mem.kind === 'builtin_direct' && grp.groupType === 'select') {
          if (memberTags.indexOf('direct') < 0) {
            memberTags.push('direct');
          }
          if (mem.memberKey === grp.selectedMemberKey) {
            defaultMemberTag = 'direct';
          }
        }
      }

      if (!hasProxyMember || memberTags.length === 0) {
        return null;
      }
      if (grp.groupType === 'select') {
        if (defaultMemberTag.length === 0) {
          // Never auto-select 'direct' if previously selected proxy member vanished!
          for (let k = 0; k < memberTags.length; k++) {
            if (memberTags[k] !== 'direct') {
              defaultMemberTag = memberTags[k];
              break;
            }
          }
        }
        groupOutbounds.push({
          tag: obTag,
          type: 'selector',
          outbounds: memberTags,
          defaultTag: defaultMemberTag
        });
      } else {
        const urltestOb: ClashCompiledGroupOutbound = {
          tag: obTag,
          type: 'urltest',
          outbounds: memberTags,
          interval: `${grp.urlTestIntervalSec}s`,
          tolerance: grp.urlTestToleranceMs
        };
        if (grp.urlTestUrl.length > 0) {
          urltestOb.url = grp.urlTestUrl;
        }
        groupOutbounds.push(urltestOb);
      }

      compiledGroupIds.add(gid);
      return obTag;
    };

    const rootTag: string | null = compileRecursive(root.groupId, true, new Set<string>());
    const leaves: Array<ClashCompiledLeafOutbound> = [];
    leafByTag.forEach((v: ClashCompiledLeafOutbound) => {
      leaves.push(v);
    });

    if (rootTag === null || leaves.length === 0 || groupOutbounds.length === 0) {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_GROUP_NO_USABLE_MEMBERS',
        errorMessage: `Clash 策略组「${root.name}」当前没有可用代理节点（可能节点已被删除或凭据损坏），已拒绝启动（不会自动直连）。`,
        plan: null,
        effectiveDisplaySummary: '',
        dedicatedConflicts: dedicatedConflicts,
        warnings: warnings
      };
    }

    // Place root outbound ('proxy') first in groupOutbounds for deterministic readability
    const orderedGroups: Array<ClashCompiledGroupOutbound> = [];
    for (let i = 0; i < groupOutbounds.length; i++) {
      if (groupOutbounds[i].tag === 'proxy') {
        orderedGroups.push(groupOutbounds[i]);
      }
    }
    for (let i = 0; i < groupOutbounds.length; i++) {
      if (groupOutbounds[i].tag !== 'proxy') {
        orderedGroups.push(groupOutbounds[i]);
      }
    }

    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      plan: {
        rootGroupId: root.groupId,
        rootGroupName: root.name,
        rootGroupType: root.groupType,
        leafOutbounds: leaves,
        groupOutbounds: orderedGroups
      },
      effectiveDisplaySummary: `Clash ${root.groupType}「${root.name}」(${leaves.length} 节点)`,
      dedicatedConflicts: dedicatedConflicts,
      warnings: warnings
    };
  }

  private static normalizeGroupType(rawType: string): ClashGroupTypeKind {
    const t: string = rawType.trim().toLowerCase();
    if (t === 'select') {
      return 'select';
    }
    if (t === 'url-test' || t === 'urltest') {
      return 'url-test';
    }
    if (t === 'fallback') {
      return 'fallback';
    }
    if (t === 'load-balance' || t === 'loadbalance') {
      return 'load-balance';
    }
    if (t === 'relay') {
      return 'relay';
    }
    return 'unsupported';
  }

  private static fnv1aHex(input: string): string {
    let hash: number = 0x811c9dc5;
    for (let i = 0; i < input.length; i++) {
      hash ^= input.charCodeAt(i);
      hash = Math.imul(hash, 0x01000193) >>> 0;
    }
    return hash.toString(16).padStart(8, '0');
  }

  private static leadingSpaces(line: string): number {
    let n: number = 0;
    while (n < line.length && (line.charAt(n) === ' ' || line.charAt(n) === '\t')) {
      n += line.charAt(n) === '\t' ? 2 : 1;
    }
    return n;
  }

  private static stripComment(line: string): string {
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = 0; i < line.length; i++) {
      const ch: string = line.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle) {
        inDouble = !inDouble;
      } else if (ch === '#' && !inSingle && !inDouble) {
        if (i === 0 || line.charAt(i - 1) === ' ' || line.charAt(i - 1) === '\t') {
          return line.substring(0, i).trim();
        }
      }
    }
    return line.trim();
  }

  private static unquote(val: string): string {
    const t: string = val.trim();
    if (t.length >= 2) {
      const first: string = t.charAt(0);
      const last: string = t.charAt(t.length - 1);
      if ((first === '"' && last === '"') || (first === "'" && last === "'")) {
        return t.substring(1, t.length - 1).trim();
      }
    }
    return t;
  }

  private static extractBalancedBraces(text: string): string {
    const start: number = text.indexOf('{');
    if (start < 0) {
      return '';
    }
    let depth: number = 0;
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = start; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle) {
        inDouble = !inDouble;
      } else if (!inSingle && !inDouble) {
        if (ch === '{') {
          depth += 1;
        } else if (ch === '}') {
          depth -= 1;
          if (depth === 0) {
            return text.substring(start + 1, i);
          }
        }
      }
    }
    return text.substring(start + 1);
  }

  private static splitTopLevelCommas(text: string): Array<string> {
    const out: Array<string> = [];
    let cur: string = '';
    let bracketDepth: number = 0;
    let braceDepth: number = 0;
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
        cur += ch;
      } else if (ch === '"' && !inSingle) {
        inDouble = !inDouble;
        cur += ch;
      } else if (!inSingle && !inDouble) {
        if (ch === '[') {
          bracketDepth += 1;
          cur += ch;
        } else if (ch === ']') {
          bracketDepth -= 1;
          cur += ch;
        } else if (ch === '{') {
          braceDepth += 1;
          cur += ch;
        } else if (ch === '}') {
          braceDepth -= 1;
          cur += ch;
        } else if (ch === ',' && bracketDepth === 0 && braceDepth === 0) {
          out.push(cur.trim());
          cur = '';
        } else {
          cur += ch;
        }
      } else {
        cur += ch;
      }
    }
    if (cur.trim().length > 0) {
      out.push(cur.trim());
    }
    return out;
  }

  private static findTopLevelColon(text: string): number {
    let inSingle: boolean = false;
    let inDouble: boolean = false;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (ch === "'" && !inDouble) {
        inSingle = !inSingle;
      } else if (ch === '"' && !inSingle) {
        inDouble = !inDouble;
      } else if (ch === ':' && !inSingle && !inDouble) {
        return i;
      }
    }
    return -1;
  }
}
