import { fileIo, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { BackupBoundedStreamIo } from '../core/EncryptedBackupService';
import type { BackupBoundedReadResult } from '../core/EncryptedBackupService';
import { RULE_PACK_FILE_SUFFIXES, RULE_PACK_MAX_BYTES, RulePackUpdate } from '../core/RulePackUpdate';
import type { RulePackBytesResult, RulePackCheckErrorCode } from '../core/RulePackUpdate';

export interface RulePackFileReadResult {
  cancelled: boolean;
  displayFileName: string;
  read: RulePackBytesResult;
}

/**
 * Lets the user pick ONE rule pack (.json) with the system document picker and reads it with a hard
 * size bound. No storage permission is requested; nothing is parsed, applied or requested here.
 */
export class RulePackFileService {
  public static async pickAndReadRulePackFile(context: common.UIAbilityContext): Promise<RulePackFileReadResult> {
    let uris: Array<string> = [];
    try {
      const selectOptions: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      selectOptions.maxSelectNumber = 1;
      selectOptions.fileSuffixFilters = RULE_PACK_FILE_SUFFIXES.slice();
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await docPicker.select(selectOptions);
    } catch (_pickerErr) {
      return RulePackFileService.failed('', 'ERR_PACK_PICKER');
    }
    if (!Array.isArray(uris) || uris.length === 0 || uris[0].trim().length === 0) {
      return { cancelled: true, displayFileName: '', read: { ok: false, errorCode: '', text: '', byteLength: 0 } };
    }
    const uri: string = uris[0];
    const displayName: string = RulePackFileService.safeName(uri);
    if (!displayName.toLowerCase().endsWith('.json')) {
      return RulePackFileService.failed(displayName, 'ERR_PACK_NOT_TEXT');
    }
    let file: fileIo.File | null = null;
    try {
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const fd: number = file.fd;
      let statSize: number = -1;
      try {
        statSize = fileIo.statSync(fd).size;
      } catch (_statErr) {
        statSize = -1;
      }
      if (statSize > RULE_PACK_MAX_BYTES) {
        return RulePackFileService.failed(displayName, 'ERR_PACK_TOO_LARGE');
      }
      const readRes: BackupBoundedReadResult = BackupBoundedStreamIo.readAllBytesBounded(
        (buf: ArrayBuffer): number => fileIo.readSync(fd, buf),
        RULE_PACK_MAX_BYTES
      );
      if (!readRes.ok || readRes.bytes === null) {
        return RulePackFileService.failed(
          displayName,
          readRes.errorCode === 'ERR_BACKUP_TOO_LARGE' ? 'ERR_PACK_TOO_LARGE' : 'ERR_PACK_READ'
        );
      }
      return { cancelled: false, displayFileName: displayName, read: RulePackUpdate.decodePackBytes(readRes.bytes) };
    } catch (_readErr) {
      return RulePackFileService.failed(displayName, 'ERR_PACK_READ');
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // The descriptor is released with the process at worst.
        }
      }
    }
  }

  private static failed(displayName: string, code: RulePackCheckErrorCode): RulePackFileReadResult {
    const read: RulePackBytesResult = { ok: false, errorCode: code, text: '', byteLength: 0 };
    return { cancelled: false, displayFileName: displayName, read: read };
  }

  private static safeName(uri: string): string {
    const slash: number = uri.lastIndexOf('/');
    const raw: string = slash >= 0 ? uri.substring(slash + 1) : uri;
    try {
      const decoded: string = decodeURIComponent(raw);
      return decoded.length > 0 ? decoded.substring(0, 64) : raw.substring(0, 64);
    } catch (_err) {
      return raw.substring(0, 64);
    }
  }
}
