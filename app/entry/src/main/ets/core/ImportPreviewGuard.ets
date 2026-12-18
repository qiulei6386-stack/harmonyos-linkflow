export interface ImportRequestToken {
  requestId: number;
  inputVersion: number;
}

/**
 * Pure ArkTS request-versioned guard for import & subscription preview flows.
 *
 * Prevents cross-source / A-slow B-fast race conditions:
 * - Every edit to the input box, mode switch, cancel, or modal close increments `inputVersion`
 *   and clears `activeRequestId`, immediately invalidating any in-flight async fetch (request A).
 * - Issuing a newer request (request B) advances `activeRequestId`, so late responses from A
 *   are silently dropped and can NEVER overwrite B's preview or error banner.
 */
export class ImportPreviewGuard {
  private inputVersion: number = 0;
  private requestSeq: number = 0;
  private activeRequestId: number = 0;

  public getInputVersion(): number {
    return this.inputVersion;
  }

  public getActiveRequestId(): number {
    return this.activeRequestId;
  }

  public hasInFlightRequest(): boolean {
    return this.activeRequestId > 0;
  }

  public onInputEdited(): number {
    this.inputVersion += 1;
    this.activeRequestId = 0;
    return this.inputVersion;
  }

  public onModeSwitched(): number {
    this.inputVersion += 1;
    this.activeRequestId = 0;
    return this.inputVersion;
  }

  public onCancelledOrClosed(): number {
    this.inputVersion += 1;
    this.activeRequestId = 0;
    return this.inputVersion;
  }

  public beginAsyncRequest(): ImportRequestToken {
    this.requestSeq += 1;
    this.activeRequestId = this.requestSeq;
    return {
      requestId: this.activeRequestId,
      inputVersion: this.inputVersion
    };
  }

  public isResponseCurrent(token: ImportRequestToken): boolean {
    return token.requestId > 0 &&
      token.requestId === this.activeRequestId &&
      token.inputVersion === this.inputVersion;
  }

  /**
   * Validates and consumes an async response token.
   * Returns true ONLY if this response belongs to the active, unedited request;
   * leaves any newer in-flight request B undisturbed when stale request A arrives late.
   */
  public tryAcceptResponse(token: ImportRequestToken): boolean {
    if (!this.isResponseCurrent(token)) {
      return false;
    }
    this.activeRequestId = 0;
    return true;
  }
}
