import { fileIo, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  BACKUP_MAX_FILE_BYTES,
  BackupBoundedStreamIo,
  EncryptedBackupService
} from '../core/EncryptedBackupService';
import type { BackupBoundedIoResult, BackupBoundedReadResult } from '../core/EncryptedBackupService';

export interface BackupFileSaveResult {
  ok: boolean;
  cancelled: boolean;
  bytesWritten: number;
  displayFileName: string;
  errorCode: string;
  errorMessage: string;
}

export interface BackupFileReadResult {
  ok: boolean;
  cancelled: boolean;
  contentText: string;
  bytesRead: number;
  displayFileName: string;
  errorCode: string;
  errorMessage: string;
}

/**
 * HarmonyOS system file picker + bounded fileIo adapter for LinkFlow encrypted backup files.
 *
 * Safety & resource guarantees:
 * - Uses @kit.CoreFileKit `picker.DocumentViewPicker(context).save/select` (returns URI array).
 * - Treats empty URI array cleanly as user cancellation (never an error or side effect).
 * - Enforces strict `BACKUP_MAX_FILE_BYTES` (2 MiB) limit before allocating full buffers.
 * - Handles partial/short reads and short writes in bounded loops via `BackupBoundedStreamIo`.
 * - Unconditionally closes every opened file descriptor in `finally`.
 * - Never writes plaintext secrets, node credentials, subscription URLs, or device identifiers.
 */
export class HarmonyBackupFileService {
  public static buildDefaultBackupFileName(nowMs: number = Date.now()): string {
    const d: Date = new Date(nowMs);
    const yyyy: string = String(d.getFullYear());
    const mm: string = d.getMonth() + 1 < 10 ? `0${d.getMonth() + 1}` : String(d.getMonth() + 1);
    const dd: string = d.getDate() < 10 ? `0${d.getDate()}` : String(d.getDate());
    return `LinkFlow-Backup-${yyyy}${mm}${dd}.json`;
  }

  public static async saveEncryptedBackupFile(
    context: common.UIAbilityContext,
    envelopeJson: string,
    suggestedFileName?: string
  ): Promise<BackupFileSaveResult> {
    const fileName: string = suggestedFileName !== undefined && suggestedFileName.trim().length > 0
      ? suggestedFileName.trim()
      : HarmonyBackupFileService.buildDefaultBackupFileName();
    const payloadBytes: Uint8Array = EncryptedBackupService.encodeUtf8(envelopeJson);
    if (payloadBytes.byteLength === 0) {
      return {
        ok: false,
        cancelled: false,
        bytesWritten: 0,
        displayFileName: fileName,
        errorCode: 'ERR_BACKUP_EMPTY',
        errorMessage: '备份内容为空，未保存文件。'
      };
    }
    if (payloadBytes.byteLength > BACKUP_MAX_FILE_BYTES) {
      return {
        ok: false,
        cancelled: false,
        bytesWritten: 0,
        displayFileName: fileName,
        errorCode: 'ERR_BACKUP_TOO_LARGE',
        errorMessage: `备份大小超出上限（最大 ${Math.floor(BACKUP_MAX_FILE_BYTES / 1024)} KB），已拒绝写入。`
      };
    }

    let uris: Array<string> = [];
    try {
      const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [fileName];
      saveOptions.fileSuffixChoices = ['.json'];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await docPicker.save(saveOptions);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      return {
        ok: false,
        cancelled: false,
        bytesWritten: 0,
        displayFileName: fileName,
        errorCode: `ERR_PICKER_SAVE_${error?.code ?? -1}`,
        errorMessage: '无法打开系统文件保存选择器，请稍后重试。'
      };
    }

    if (!Array.isArray(uris) || uris.length === 0 || uris[0].trim().length === 0) {
      return {
        ok: false,
        cancelled: true,
        bytesWritten: 0,
        displayFileName: fileName,
        errorCode: 'ERR_USER_CANCELLED',
        errorMessage: '已取消保存备份文件。'
      };
    }

    const targetUri: string = uris[0];
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(targetUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      const fd: number = file.fd;
      const writeRes: BackupBoundedIoResult = BackupBoundedStreamIo.writeAllBytesBounded(
        payloadBytes,
        (chunkBuf: ArrayBuffer): number => fileIo.writeSync(fd, chunkBuf),
        BACKUP_MAX_FILE_BYTES
      );
      if (!writeRes.ok) {
        return {
          ok: false,
          cancelled: false,
          bytesWritten: writeRes.totalBytes,
          displayFileName: fileName,
          errorCode: writeRes.errorCode,
          errorMessage: writeRes.errorMessage
        };
      }
      return {
        ok: true,
        cancelled: false,
        bytesWritten: writeRes.totalBytes,
        displayFileName: fileName,
        errorCode: '',
        errorMessage: ''
      };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      return {
        ok: false,
        cancelled: false,
        bytesWritten: 0,
        displayFileName: fileName,
        errorCode: `ERR_BACKUP_FILE_WRITE_${error?.code ?? -1}`,
        errorMessage: '写入所选备份文件失败，请确认目标目录可写后重试。'
      };
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // ignore close cleanup failure
        }
      }
    }
  }

  public static async pickAndReadEncryptedBackupFile(
    context: common.UIAbilityContext
  ): Promise<BackupFileReadResult> {
    let uris: Array<string> = [];
    try {
      const selectOptions: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      selectOptions.maxSelectNumber = 1;
      selectOptions.fileSuffixFilters = ['.json'];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await docPicker.select(selectOptions);
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      return {
        ok: false,
        cancelled: false,
        contentText: '',
        bytesRead: 0,
        displayFileName: '',
        errorCode: `ERR_PICKER_SELECT_${error?.code ?? -1}`,
        errorMessage: '无法打开系统文件选择器，请稍后重试。'
      };
    }

    if (!Array.isArray(uris) || uris.length === 0 || uris[0].trim().length === 0) {
      return {
        ok: false,
        cancelled: true,
        contentText: '',
        bytesRead: 0,
        displayFileName: '',
        errorCode: 'ERR_USER_CANCELLED',
        errorMessage: '已取消选择备份文件。'
      };
    }

    const selectedUri: string = uris[0];
    const displayName: string = HarmonyBackupFileService.extractSafeFileName(selectedUri);
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(selectedUri, fileIo.OpenMode.READ_ONLY);
      const fd: number = file.fd;
      let statSize: number = -1;
      try {
        const st: fileIo.Stat = fileIo.statSync(fd);
        statSize = typeof st.size === 'number' ? st.size : -1;
      } catch (_statErr) {
        statSize = -1;
      }
      if (statSize > BACKUP_MAX_FILE_BYTES) {
        return {
          ok: false,
          cancelled: false,
          contentText: '',
          bytesRead: 0,
          displayFileName: displayName,
          errorCode: 'ERR_BACKUP_TOO_LARGE',
          errorMessage: `所选文件过大（超出 ${Math.floor(BACKUP_MAX_FILE_BYTES / 1024)} KB 上限），已拒绝读取。`
        };
      }
      const readRes: BackupBoundedReadResult = BackupBoundedStreamIo.readAllBytesBounded(
        (buf: ArrayBuffer): number => fileIo.readSync(fd, buf),
        BACKUP_MAX_FILE_BYTES
      );
      if (!readRes.ok || readRes.bytes === null) {
        return {
          ok: false,
          cancelled: false,
          contentText: '',
          bytesRead: readRes.totalBytes,
          displayFileName: displayName,
          errorCode: readRes.errorCode,
          errorMessage: readRes.errorMessage
        };
      }
      if (readRes.bytes.byteLength === 0) {
        return {
          ok: false,
          cancelled: false,
          contentText: '',
          bytesRead: 0,
          displayFileName: displayName,
          errorCode: 'ERR_BACKUP_EMPTY',
          errorMessage: '所选备份文件为空。'
        };
      }
      let decodedBytes: Uint8Array = readRes.bytes;
      if (
        decodedBytes.byteLength >= 3 &&
        decodedBytes[0] === 0xef &&
        decodedBytes[1] === 0xbb &&
        decodedBytes[2] === 0xbf
      ) {
        decodedBytes = decodedBytes.slice(3);
      }
      const text: string | null = EncryptedBackupService.decodeUtf8(decodedBytes);
      if (text === null) {
        return {
          ok: false,
          cancelled: false,
          contentText: '',
          bytesRead: readRes.bytes.byteLength,
          displayFileName: displayName,
          errorCode: 'ERR_BACKUP_INVALID_UTF8',
          errorMessage: '所选文件不是有效的 UTF-8 备份文件。'
        };
      }
      return {
        ok: true,
        cancelled: false,
        contentText: text,
        bytesRead: readRes.bytes.byteLength,
        displayFileName: displayName,
        errorCode: '',
        errorMessage: ''
      };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      return {
        ok: false,
        cancelled: false,
        contentText: '',
        bytesRead: 0,
        displayFileName: displayName,
        errorCode: `ERR_BACKUP_FILE_READ_${error?.code ?? -1}`,
        errorMessage: '读取所选备份文件失败，请确认文件完整并具有读取权限。'
      };
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // ignore close cleanup failure
        }
      }
    }
  }

  private static extractSafeFileName(uri: string): string {
    const slashIdx: number = uri.lastIndexOf('/');
    const raw: string = slashIdx >= 0 ? uri.substring(slashIdx + 1) : uri;
    try {
      const decoded: string = decodeURIComponent(raw);
      return decoded.length > 0 ? decoded.substring(0, 64) : 'LinkFlow-Backup.json';
    } catch (_err) {
      return raw.length > 0 ? raw.substring(0, 64) : 'LinkFlow-Backup.json';
    }
  }
}
