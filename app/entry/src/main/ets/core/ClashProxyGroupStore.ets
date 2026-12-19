import type { JsonStorageBackend } from './FileStorageBackend';
import { ClashProxyGroupManager } from './ClashProxyGroupManager';
import type {
  ClashExecutableGroupRecord,
  ClashGroupMemberRef,
  ClashProxyGroupAnalysis,
  ClashSelectionSnapshotEntry,
  ClashUnsupportedGroupRecord
} from './ClashProxyGroupManager';

const CLASH_GROUPS_STORAGE_KEY: string = 'linkflow_clash_proxy_groups_v1.json';

export interface ClashSourceGroupsDocument {
  sourceId: string;
  sourceName: string;
  updatedAtMs: number;
  executableGroups: Array<ClashExecutableGroupRecord>;
  unsupportedGroups: Array<ClashUnsupportedGroupRecord>;
  duplicateNodeNameWarnings: Array<string>;
  cycleWarnings: Array<string>;
  missingMemberWarnings: Array<string>;
}

export interface ClashGroupsStoreDocument {
  schemaVersion: number;
  activeSourceId: string;
  activeGroupId: string;
  /** Explicit user opt-in before any Clash url-test outbound may perform runtime URL probing (default FALSE). */
  allowUrlTestProbe?: boolean;
  sources: Array<ClashSourceGroupsDocument>;
}

export interface ClashGroupStoreSaveResult {
  ok: boolean;
  errorCode: string;
  errorMessage: string;
  snapshot: ClashGroupsStoreDocument;
}

/**
 * Atomic, rollback-safe persistence store for Clash proxy groups and user group selections.
 * Persists selections strictly by stable groupId & memberKey (profile:<id> / group:<id>).
 * On disk write failure, rolls back in-memory state cleanly so UI never diverges from disk.
 */
export class ClashProxyGroupStore {
  private readonly storage: JsonStorageBackend;
  private doc: ClashGroupsStoreDocument = {
    schemaVersion: 1,
    activeSourceId: '',
    activeGroupId: '',
    allowUrlTestProbe: false,
    sources: []
  };

  public constructor(storage: JsonStorageBackend) {
    this.storage = storage;
    this.load();
  }

  public load(): ClashGroupsStoreDocument {
    const raw: string | null = this.storage.readText(CLASH_GROUPS_STORAGE_KEY);
    if (raw === null || raw.trim().length === 0) {
      this.doc = ClashProxyGroupStore.createEmptyDoc();
      return this.getSnapshot();
    }
    try {
      const parsed: ClashGroupsStoreDocument = JSON.parse(raw) as ClashGroupsStoreDocument;
      if (parsed !== null && parsed.schemaVersion === 1 && Array.isArray(parsed.sources)) {
        this.doc = {
          schemaVersion: 1,
          activeSourceId: typeof parsed.activeSourceId === 'string' ? parsed.activeSourceId : '',
          activeGroupId: typeof parsed.activeGroupId === 'string' ? parsed.activeGroupId : '',
          allowUrlTestProbe: parsed.allowUrlTestProbe === true,
          sources: parsed.sources
        };
      } else {
        this.doc = ClashProxyGroupStore.createEmptyDoc();
      }
    } catch (_err) {
      this.doc = ClashProxyGroupStore.createEmptyDoc();
    }
    return this.getSnapshot();
  }

  public getSnapshot(): ClashGroupsStoreDocument {
    return JSON.parse(JSON.stringify(this.doc)) as ClashGroupsStoreDocument;
  }

  public getPriorSelectionsForSource(sourceId: string): Array<ClashSelectionSnapshotEntry> {
    const out: Array<ClashSelectionSnapshotEntry> = [];
    for (let i = 0; i < this.doc.sources.length; i++) {
      if (this.doc.sources[i].sourceId !== sourceId) {
        continue;
      }
      const grps: Array<ClashExecutableGroupRecord> = this.doc.sources[i].executableGroups;
      for (let j = 0; j < grps.length; j++) {
        if (grps[j].selectedMemberKey.length > 0) {
          out.push({
            groupId: grps[j].groupId,
            selectedMemberKey: grps[j].selectedMemberKey
          });
        }
      }
    }
    return out;
  }

  public getSourceDocument(sourceId: string): ClashSourceGroupsDocument | null {
    for (let i = 0; i < this.doc.sources.length; i++) {
      if (this.doc.sources[i].sourceId === sourceId) {
        return JSON.parse(JSON.stringify(this.doc.sources[i])) as ClashSourceGroupsDocument;
      }
    }
    return null;
  }

  public saveSourceAnalysisDetailed(analysis: ClashProxyGroupAnalysis): ClashGroupStoreSaveResult {
    const backup: ClashGroupsStoreDocument = this.getSnapshot();
    const nextEntry: ClashSourceGroupsDocument = {
      sourceId: analysis.sourceId,
      sourceName: analysis.sourceName,
      updatedAtMs: Date.now(),
      executableGroups: analysis.executableGroups,
      unsupportedGroups: analysis.unsupportedGroups,
      duplicateNodeNameWarnings: analysis.duplicateNodeNameWarnings,
      cycleWarnings: analysis.cycleWarnings,
      missingMemberWarnings: analysis.missingMemberWarnings
    };
    const nextSources: Array<ClashSourceGroupsDocument> = [];
    let replaced: boolean = false;
    for (let i = 0; i < this.doc.sources.length; i++) {
      if (this.doc.sources[i].sourceId === analysis.sourceId) {
        if (analysis.hasAnyProxyGroups) {
          nextSources.push(nextEntry);
        }
        replaced = true;
      } else {
        nextSources.push(this.doc.sources[i]);
      }
    }
    if (!replaced && analysis.hasAnyProxyGroups) {
      nextSources.push(nextEntry);
    }
    this.doc.sources = nextSources;

    // If the currently active routing group disappeared in this refresh, clear active routing group cleanly
    if (this.doc.activeSourceId === analysis.sourceId && this.doc.activeGroupId.length > 0) {
      const stillPresent: boolean = analysis.executableGroups.some(
        (g: ClashExecutableGroupRecord): boolean => g.groupId === this.doc.activeGroupId
      );
      if (!stillPresent) {
        this.doc.activeSourceId = '';
        this.doc.activeGroupId = '';
      }
    }

    if (!this.persist()) {
      this.doc = backup;
      return {
        ok: false,
        errorCode: 'ERR_CLASH_STORE_WRITE_FAILED',
        errorMessage: '保存 Clash 策略组状态失败，已回滚原记录。',
        snapshot: this.getSnapshot()
      };
    }
    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      snapshot: this.getSnapshot()
    };
  }

  public setGroupSelectionDetailed(
    sourceId: string,
    groupId: string,
    memberKey: string
  ): ClashGroupStoreSaveResult {
    const backup: ClashGroupsStoreDocument = this.getSnapshot();
    let targetGroup: ClashExecutableGroupRecord | null = null;
    for (let i = 0; i < this.doc.sources.length; i++) {
      if (this.doc.sources[i].sourceId !== sourceId) {
        continue;
      }
      for (let j = 0; j < this.doc.sources[i].executableGroups.length; j++) {
        if (this.doc.sources[i].executableGroups[j].groupId === groupId) {
          targetGroup = this.doc.sources[i].executableGroups[j];
          break;
        }
      }
    }
    if (targetGroup === null) {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_GROUP_NOT_FOUND',
        errorMessage: '未找到对应的 Clash 策略组。',
        snapshot: this.getSnapshot()
      };
    }
    if (targetGroup.groupType !== 'select') {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_GROUP_NOT_SELECTABLE',
        errorMessage: `${targetGroup.groupType} 策略组不支持手动固定单个成员。`,
        snapshot: this.getSnapshot()
      };
    }
    const validMember: boolean = targetGroup.members.some(
      (m: ClashGroupMemberRef): boolean => m.memberKey === memberKey && m.executable
    );
    if (!validMember) {
      return {
        ok: false,
        errorCode: 'ERR_CLASH_MEMBER_INVALID',
        errorMessage: '所选成员不可执行、已缺失或属于不支持类型，已拒绝切换。',
        snapshot: this.getSnapshot()
      };
    }

    targetGroup.selectedMemberKey = memberKey;
    if (!this.persist()) {
      this.doc = backup;
      return {
        ok: false,
        errorCode: 'ERR_CLASH_STORE_WRITE_FAILED',
        errorMessage: '保存策略组成员选择失败，已回滚为原选择。',
        snapshot: this.getSnapshot()
      };
    }
    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      snapshot: this.getSnapshot()
    };
  }

  public setAllowUrlTestProbeDetailed(enabled: boolean): ClashGroupStoreSaveResult {
    const backup: ClashGroupsStoreDocument = this.getSnapshot();
    this.doc.allowUrlTestProbe = enabled;
    // If user disables url-test opt-in while an active group requires url-test, deactivate it honestly!
    if (!enabled && this.doc.activeGroupId.length > 0 && this.doc.activeSourceId.length > 0) {
      const srcDoc: ClashSourceGroupsDocument | null = this.getSourceDocument(this.doc.activeSourceId);
      if (
        srcDoc !== null &&
        ClashProxyGroupManager.groupRequiresUrlTest(this.doc.activeGroupId, srcDoc.executableGroups)
      ) {
        this.doc.activeSourceId = '';
        this.doc.activeGroupId = '';
      }
    }
    if (!this.persist()) {
      this.doc = backup;
      return {
        ok: false,
        errorCode: 'ERR_CLASH_STORE_WRITE_FAILED',
        errorMessage: '保存 Clash url-test 授权设置失败，已回滚原状态。',
        snapshot: this.getSnapshot()
      };
    }
    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      snapshot: this.getSnapshot()
    };
  }

  public setActiveRoutingGroupDetailed(sourceId: string, groupId: string): ClashGroupStoreSaveResult {
    const backup: ClashGroupsStoreDocument = this.getSnapshot();
    if (groupId.trim().length === 0) {
      this.doc.activeSourceId = '';
      this.doc.activeGroupId = '';
    } else {
      let matchedSource: ClashSourceGroupsDocument | null = null;
      for (let i = 0; i < this.doc.sources.length; i++) {
        if (this.doc.sources[i].sourceId !== sourceId) {
          continue;
        }
        if (this.doc.sources[i].executableGroups.some((g: ClashExecutableGroupRecord): boolean => g.groupId === groupId)) {
          matchedSource = this.doc.sources[i];
          break;
        }
      }
      if (matchedSource === null) {
        return {
          ok: false,
          errorCode: 'ERR_CLASH_GROUP_NOT_FOUND',
          errorMessage: '所选策略组不可执行或不存在，无法启用为路由策略。',
          snapshot: this.getSnapshot()
        };
      }
      if (
        this.doc.allowUrlTestProbe !== true &&
        ClashProxyGroupManager.groupRequiresUrlTest(groupId, matchedSource.executableGroups)
      ) {
        return {
          ok: false,
          errorCode: 'ERR_CLASH_URLTEST_OPT_IN_REQUIRED',
          errorMessage: '该策略组包含 url-test 主动测速组，请先开启“允许 Clash url-test 主动测速”开关后再启用（默认不自动联网测速）。',
          snapshot: this.getSnapshot()
        };
      }
      this.doc.activeSourceId = sourceId;
      this.doc.activeGroupId = groupId;
    }

    if (!this.persist()) {
      this.doc = backup;
      return {
        ok: false,
        errorCode: 'ERR_CLASH_STORE_WRITE_FAILED',
        errorMessage: '保存激活 Clash 策略组失败，已回滚原状态。',
        snapshot: this.getSnapshot()
      };
    }
    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      snapshot: this.getSnapshot()
    };
  }

  public removeSourceGroupsDetailed(sourceId: string): ClashGroupStoreSaveResult {
    const backup: ClashGroupsStoreDocument = this.getSnapshot();
    this.doc.sources = this.doc.sources.filter((s: ClashSourceGroupsDocument): boolean => s.sourceId !== sourceId);
    if (this.doc.activeSourceId === sourceId) {
      this.doc.activeSourceId = '';
      this.doc.activeGroupId = '';
    }
    if (!this.persist()) {
      this.doc = backup;
      return {
        ok: false,
        errorCode: 'ERR_CLASH_STORE_WRITE_FAILED',
        errorMessage: '删除订阅关联策略组失败，已回滚。',
        snapshot: this.getSnapshot()
      };
    }
    return {
      ok: true,
      errorCode: '',
      errorMessage: '',
      snapshot: this.getSnapshot()
    };
  }

  /**
   * When a node profile is deleted, marks referencing members as missing/unexecutable
   * and NEVER auto-switches selection to DIRECT!
   */
  public reconcileDeletedProfileDetailed(profileId: string): ClashGroupStoreSaveResult {
    const backup: ClashGroupsStoreDocument = this.getSnapshot();
    const targetKey: string = `profile:${profileId.trim()}`;
    let changed: boolean = false;
    for (let i = 0; i < this.doc.sources.length; i++) {
      const grps: Array<ClashExecutableGroupRecord> = this.doc.sources[i].executableGroups;
      for (let j = 0; j < grps.length; j++) {
        const g: ClashExecutableGroupRecord = grps[j];
        for (let m = 0; m < g.members.length; m++) {
          if (g.members[m].memberKey === targetKey) {
            g.members[m].kind = 'missing';
            g.members[m].executable = false;
            g.members[m].issueNote = '节点已删除';
            changed = true;
          }
        }
        if (g.selectedMemberKey === targetKey) {
          let nextProxyKey: string = '';
          for (let m = 0; m < g.members.length; m++) {
            if (g.members[m].executable && (g.members[m].kind === 'profile' || g.members[m].kind === 'group')) {
              nextProxyKey = g.members[m].memberKey;
              break;
            }
          }
          g.selectedMemberKey = nextProxyKey;
          changed = true;
        }
      }
    }
    if (!changed) {
      return { ok: true, errorCode: '', errorMessage: '', snapshot: this.getSnapshot() };
    }
    if (!this.persist()) {
      this.doc = backup;
      return {
        ok: false,
        errorCode: 'ERR_CLASH_STORE_WRITE_FAILED',
        errorMessage: '同步删除节点至 Clash 策略组失败。',
        snapshot: this.getSnapshot()
      };
    }
    return { ok: true, errorCode: '', errorMessage: '', snapshot: this.getSnapshot() };
  }

  private persist(): boolean {
    return this.storage.writeTextAtomic(CLASH_GROUPS_STORAGE_KEY, JSON.stringify(this.doc, null, 2));
  }

  private static createEmptyDoc(): ClashGroupsStoreDocument {
    return {
      schemaVersion: 1,
      activeSourceId: '',
      activeGroupId: '',
      allowUrlTestProbe: false,
      sources: []
    };
  }
}
