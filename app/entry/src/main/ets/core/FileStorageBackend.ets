/**
 * Storage abstraction decoupled from HarmonyOS CoreFileKit so all product stores
 * can be unit-tested deterministically in Node.js while using atomic temp+rename
 * persistence on HarmonyOS 7.0 devices.
 */
export interface JsonStorageBackend {
  readText(key: string): string | null;
  writeTextAtomic(key: string, content: string): boolean;
  deleteKey(key: string): boolean;
}

export class InMemoryStorageBackend implements JsonStorageBackend {
  private readonly items: Map<string, string> = new Map<string, string>();
  public failWrites: boolean = false;
  public writeCount: number = 0;

  public readText(key: string): string | null {
    const val: string | undefined = this.items.get(key);
    return val !== undefined ? val : null;
  }

  public writeTextAtomic(key: string, content: string): boolean {
    if (this.failWrites) {
      return false;
    }
    this.items.set(key, content);
    this.writeCount += 1;
    return true;
  }

  public deleteKey(key: string): boolean {
    this.items.delete(key);
    return true;
  }

  public dumpKeys(): Array<string> {
    const keys: Array<string> = [];
    this.items.forEach((_v: string, k: string) => {
      keys.push(k);
    });
    return keys;
  }
}
