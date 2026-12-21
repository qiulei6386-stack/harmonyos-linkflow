import type { AppSearchEngine, AppSearchResultItem } from './AppSearchEngine';
import type { StoredProfileMeta } from './ProfileStore';
import type { ServiceRuleItem, ServiceGroupsDocument } from './SmartRoutingRules';
import type { AppExceptionPolicy, AppExceptionRecord, AppServiceNodeBinding } from './SplitTunnelStore';

/** What the split page knows when it shows an app's exit node; all read-only. */
export interface SplitAppNodeAssignmentInputs {
  appExceptions: Array<AppExceptionRecord>;
  serviceGroups: ServiceGroupsDocument;
  availableNodes: Array<StoredProfileMeta>;
  serviceNodeBindings: Array<AppServiceNodeBinding>;
  /** Apps already on screen, searched in this order before the catalog. */
  candidatePools: Array<Array<AppSearchResultItem>>;
  /** The shared catalog, consulted last. */
  catalog: AppSearchEngine;
}

/**
 * Presentation model for an app's exit node on the split page ("指定节点"): service titles, node names,
 * per-service split exits and the single assigned node. Pure: it reads only what it is given, keeps no
 * state, and never touches storage, the connection or the UI tree.
 */
export class SplitAppNodeAssignmentModel {
  public static exceptionPolicy(inputs: SplitAppNodeAssignmentInputs, stableId: string): AppExceptionPolicy {
    for (let i = 0; i < inputs.appExceptions.length; i++) {
      if (inputs.appExceptions[i].stableId === stableId) {
        return inputs.appExceptions[i].policy;
      }
    }
    return 'auto';
  }

  public static serviceDisplayTitle(inputs: SplitAppNodeAssignmentInputs, serviceId: string): string {
    for (let g = 0; g < inputs.serviceGroups.groups.length; g++) {
      const items: Array<ServiceRuleItem> = inputs.serviceGroups.groups[g].services;
      for (let i = 0; i < items.length; i++) {
        if (items[i].id === serviceId && items[i].titleZh.trim().length > 0) {
          return items[i].titleZh.trim();
        }
      }
    }
    return serviceId;
  }

  public static nodeDisplayName(inputs: SplitAppNodeAssignmentInputs, profileId: string, fallbackHint: string = ''): string {
    const cleanId: string = profileId.trim();
    if (cleanId.length === 0) {
      return '跟随当前主节点';
    }
    for (let i = 0; i < inputs.availableNodes.length; i++) {
      if (inputs.availableNodes[i].profileId === cleanId && inputs.availableNodes[i].name.trim().length > 0) {
        return inputs.availableNodes[i].name.trim();
      }
    }
    if (fallbackHint.trim().length > 0) {
      return fallbackHint.trim();
    }
    return cleanId;
  }

  public static linkedServiceIds(inputs: SplitAppNodeAssignmentInputs, stableId: string): Array<string> {
    for (let p = 0; p < inputs.candidatePools.length; p++) {
      const list: Array<AppSearchResultItem> = inputs.candidatePools[p];
      for (let i = 0; i < list.length; i++) {
        if (list[i].candidate.stableId === stableId) {
          return list[i].candidate.linkedServiceIds;
        }
      }
    }
    const cand = inputs.catalog.getCandidateById(stableId);
    if (cand !== null) {
      return cand.linkedServiceIds;
    }
    return [];
  }

  public static distinctLinkedServiceProfileIds(inputs: SplitAppNodeAssignmentInputs, stableId: string): Array<string> {
    const linkedIds: Array<string> = SplitAppNodeAssignmentModel.linkedServiceIds(inputs, stableId);
    if (linkedIds.length === 0) {
      return [];
    }
    const bindings: Array<AppServiceNodeBinding> = inputs.serviceNodeBindings;
    const distinctPids: Array<string> = [];
    for (let j = 0; j < linkedIds.length; j++) {
      const sid: string = linkedIds[j];
      let matchedPid: string = '';
      for (let b = 0; b < bindings.length; b++) {
        if (bindings[b].serviceId === sid && bindings[b].profileId.trim().length > 0) {
          matchedPid = bindings[b].profileId.trim();
          break;
        }
      }
      if (distinctPids.indexOf(matchedPid) < 0) {
        distinctPids.push(matchedPid);
      }
    }
    return distinctPids;
  }

  public static isMultiServiceSplitExit(inputs: SplitAppNodeAssignmentInputs, stableId: string): boolean {
    return SplitAppNodeAssignmentModel.distinctLinkedServiceProfileIds(inputs, stableId).length > 1;
  }

  public static perServiceNodeBreakdownText(inputs: SplitAppNodeAssignmentInputs, stableId: string): string {
    const linkedIds: Array<string> = SplitAppNodeAssignmentModel.linkedServiceIds(inputs, stableId);
    if (linkedIds.length === 0) {
      return '';
    }
    const bindings: Array<AppServiceNodeBinding> = inputs.serviceNodeBindings;
    const parts: Array<string> = [];
    for (let j = 0; j < linkedIds.length; j++) {
      const sid: string = linkedIds[j];
      let matchedPid: string = '';
      let matchedHint: string = '';
      for (let b = 0; b < bindings.length; b++) {
        if (bindings[b].serviceId === sid && bindings[b].profileId.trim().length > 0) {
          matchedPid = bindings[b].profileId.trim();
          matchedHint = bindings[b].profileName;
          break;
        }
      }
      const nodeLabel: string = SplitAppNodeAssignmentModel.nodeDisplayName(inputs, matchedPid, matchedHint);
      parts.push(`${SplitAppNodeAssignmentModel.serviceDisplayTitle(inputs, sid)}：${nodeLabel}`);
    }
    return parts.join('；');
  }

  public static assignedNodeId(inputs: SplitAppNodeAssignmentInputs, stableId: string): string {
    const linkedIds: Array<string> = SplitAppNodeAssignmentModel.linkedServiceIds(inputs, stableId);
    if (linkedIds.length > 0) {
      const distinctPids: Array<string> = SplitAppNodeAssignmentModel.distinctLinkedServiceProfileIds(inputs, stableId);
      // Multi-service app split across different nodes (e.g. Google TV: google_play -> A, google_youtube -> B):
      // NEVER pretend the first binding is the single whole-app node!
      if (distinctPids.length === 1) {
        return distinctPids[0];
      }
      return '';
    }
    for (let i = 0; i < inputs.appExceptions.length; i++) {
      const ex: AppExceptionRecord = inputs.appExceptions[i];
      if (ex.stableId === stableId && ex.policy === 'force_vpn' && typeof ex.targetProfileId === 'string') {
        return ex.targetProfileId.trim();
      }
    }
    return '';
  }

  public static assignedNodeName(inputs: SplitAppNodeAssignmentInputs, stableId: string): string {
    if (SplitAppNodeAssignmentModel.isMultiServiceSplitExit(inputs, stableId)) {
      return `分服务出口（${SplitAppNodeAssignmentModel.perServiceNodeBreakdownText(inputs, stableId)}）`;
    }
    const pid: string = SplitAppNodeAssignmentModel.assignedNodeId(inputs, stableId);
    if (pid.length === 0) {
      return '';
    }
    for (let i = 0; i < inputs.availableNodes.length; i++) {
      if (inputs.availableNodes[i].profileId === pid) {
        return inputs.availableNodes[i].name;
      }
    }
    const bindings: Array<AppServiceNodeBinding> = inputs.serviceNodeBindings;
    for (let b = 0; b < bindings.length; b++) {
      if (bindings[b].profileId === pid && bindings[b].profileName.trim().length > 0) {
        return bindings[b].profileName.trim();
      }
    }
    for (let i = 0; i < inputs.appExceptions.length; i++) {
      const ex: AppExceptionRecord = inputs.appExceptions[i];
      if (ex.stableId === stableId && typeof ex.targetProfileNameHint === 'string' && ex.targetProfileNameHint.trim().length > 0) {
        return ex.targetProfileNameHint.trim();
      }
    }
    return pid;
  }
}
