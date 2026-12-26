import { fileIo } from '@kit.CoreFileKit';
import type { JsonStorageBackend } from '../core/FileStorageBackend';

/**
 * Atomic sandbox JSON persistence under `<filesDir>/linkflow_client/`.
 * Uses write-to-tmp + renameSync so partial writes never corrupt user metadata on crash/reclaim.
 */
export class SandboxFileStorageBackend implements JsonStorageBackend {
  private readonly dirPath: string;
  private tmpSeq: number = 0;

  public constructor(filesDir: string) {
    this.dirPath = `${filesDir}/linkflow_client`;
    this.ensureDir();
  }

  public getBaseDir(): string {
    return this.dirPath;
  }

  // A failed read must never be mistaken for a fresh install. Check before
  // opening any store that can seed a rule pack, profile or split settings.
  public isEmptyClientDirectory(): boolean {
    try {
      return fileIo.listFileSync(this.dirPath).length === 0;
    } catch (_err) {
      return false;
    }
  }

  public readText(key: string): string | null {
    const safeName: string = this.sanitizeKey(key);
    if (safeName.length === 0) {
      return null;
    }
    const targetPath: string = `${this.dirPath}/${safeName}`;
    try {
      if (!fileIo.accessSync(targetPath)) {
        return null;
      }
      return fileIo.readTextSync(targetPath);
    } catch (_err) {
      return null;
    }
  }

  public writeTextAtomic(key: string, content: string): boolean {
    const safeName: string = this.sanitizeKey(key);
    if (safeName.length === 0) {
      return false;
    }
    this.ensureDir();
    this.tmpSeq += 1;
    const targetPath: string = `${this.dirPath}/${safeName}`;
    const tmpPath: string = `${targetPath}.${Date.now()}.${this.tmpSeq}.tmp`;
    let fd: number = -1;
    try {
      const opened: fileIo.File = fileIo.openSync(
        tmpPath,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC
      );
      fd = opened.fd;
      fileIo.writeSync(fd, content);
      fileIo.closeSync(opened);
      fd = -1;
      fileIo.renameSync(tmpPath, targetPath);
      return true;
    } catch (_err) {
      if (fd >= 0) {
        try {
          fileIo.closeSync(fd);
        } catch (_closeErr) {
          // ignore close cleanup failure
        }
      }
      try {
        if (fileIo.accessSync(tmpPath)) {
          fileIo.unlinkSync(tmpPath);
        }
      } catch (_unlinkErr) {
        // ignore tmp cleanup failure
      }
      return false;
    }
  }

  public deleteKey(key: string): boolean {
    const safeName: string = this.sanitizeKey(key);
    if (safeName.length === 0) {
      return false;
    }
    const targetPath: string = `${this.dirPath}/${safeName}`;
    try {
      if (fileIo.accessSync(targetPath)) {
        fileIo.unlinkSync(targetPath);
      }
      return true;
    } catch (_err) {
      return false;
    }
  }

  private ensureDir(): void {
    try {
      if (!fileIo.accessSync(this.dirPath)) {
        fileIo.mkdirSync(this.dirPath);
      }
    } catch (_err) {
      // Directory already exists or sandbox handles lazily
    }
  }

  private sanitizeKey(rawKey: string): string {
    const trimmed: string = rawKey.trim();
    if (!/^[a-zA-Z0-9._-]{1,64}$/.test(trimmed) || trimmed.indexOf('..') >= 0) {
      return '';
    }
    return trimmed;
  }
}
