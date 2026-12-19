import { fileIo, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { BackupBoundedStreamIo } from '../core/EncryptedBackupService';
import type { BackupBoundedReadResult } from '../core/EncryptedBackupService';
import {
  RULE_PACK_IMPORT_MAX_BYTES,
  RULE_PACK_IMPORT_SUFFIXES,
  RulePackUpdateCoordinator
} from '../core/RulePackUpdateCoordinator';
import type { RulePackFileReadResult } from '../core/RulePackUpdateCoordinator';

/**
 * Lets the user pick ONE local rule-pack package (.json / .lfrules) via the system document picker
 * with zero storage permission requests, zero network calls, and a strict 4 MiB stream read cap.
 */
export class RulePackImportFileService {
  public static async pickAndReadLocalRulePackFile(context: common.UIAbilityContext): Promise<RulePackFileReadResult> {
    let uris: Array<string> = [];
    try {
      const selectOptions: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      selectOptions.maxSelectNumber = 1;
      selectOptions.fileSuffixFilters = RULE_PACK_IMPORT_SUFFIXES.slice();
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await docPicker.select(selectOptions);
    } catch (_pickerErr) {
      return RulePackUpdateCoordinator.failureReadResult(
        '',
        0,
        'ERR_RULE_FILE_PICKER',
        '无法打开系统文件选择器，请重试。'
      );
    }

    if (!Array.isArray(uris) || uris.length === 0 || uris[0].trim().length === 0) {
      return RulePackUpdateCoordinator.cancelledReadResult();
    }

    const selectedUri: string = uris[0];
    const displayName: string = RulePackImportFileService.extractSafeFileName(selectedUri);
    if (!RulePackUpdateCoordinator.isAllowedFileName(displayName)) {
      return RulePackUpdateCoordinator.failureReadResult(
        displayName,
        0,
        'ERR_RULE_FILE_TYPE',
        '仅支持导入 .json 或 .lfrules 格式的本地规则包文件。'
      );
    }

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
      if (statSize > RULE_PACK_IMPORT_MAX_BYTES) {
        return RulePackUpdateCoordinator.failureReadResult(
          displayName,
          statSize,
          'ERR_RULE_FILE_TOO_LARGE',
          '规则包文件超过 4 MB 上限，已拒绝读取。'
        );
      }
      const readRes: BackupBoundedReadResult = BackupBoundedStreamIo.readAllBytesBounded(
        (buf: ArrayBuffer): number => fileIo.readSync(fd, buf),
        RULE_PACK_IMPORT_MAX_BYTES
      );
      if (!readRes.ok || readRes.bytes === null) {
        return RulePackUpdateCoordinator.failureReadResult(
          displayName,
          readRes.totalBytes,
          readRes.errorCode === 'ERR_BACKUP_TOO_LARGE' ? 'ERR_RULE_FILE_TOO_LARGE' : 'ERR_RULE_FILE_READ',
          readRes.errorCode === 'ERR_BACKUP_TOO_LARGE'
            ? '规则包文件超过 4 MB 上限，已拒绝读取。'
            : '读取本地规则包文件失败，已保留当前规则。'
        );
      }
      return RulePackUpdateCoordinator.decodeFileBytes(displayName, statSize, readRes.bytes);
    } catch (_readErr) {
      return RulePackUpdateCoordinator.failureReadResult(
        displayName,
        0,
        'ERR_RULE_FILE_READ',
        '无法打开或读取所选规则包文件，已保留当前规则。'
      );
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // Descriptor closed on process exit at worst.
        }
      }
    }
  }

  private static extractSafeFileName(uri: string): string {
    const slashIdx: number = uri.lastIndexOf('/');
    const raw: string = slashIdx >= 0 ? uri.substring(slashIdx + 1) : uri;
    try {
      const decoded: string = decodeURIComponent(raw);
      return decoded.length > 0 ? decoded.substring(0, 64) : raw.substring(0, 64);
    } catch (_err) {
      return raw.substring(0, 64);
    }
  }
}
