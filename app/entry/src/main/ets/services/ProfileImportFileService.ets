import { fileIo, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { BackupBoundedStreamIo } from '../core/EncryptedBackupService';
import type { BackupBoundedReadResult } from '../core/EncryptedBackupService';
import {
  PROFILE_IMPORT_FILE_MAX_BYTES,
  PROFILE_IMPORT_FILE_SUFFIXES,
  ProfileFileImport
} from '../core/ProfileFileImport';
import type { ProfileFileReadResult } from '../core/ProfileFileImport';

/**
 * Lets the user pick ONE profile file with the system document picker and reads it with a hard
 * size bound.
 *
 * - The picker hands back a URI the user chose; no storage permission is requested or needed.
 * - Only bytes are read here. Type, size, emptiness and text checks live in the pure
 *   `ProfileFileImport` so they are verified offline.
 * - Nothing is parsed, saved or requested over the network in this service.
 */
export class ProfileImportFileService {
  public static async pickAndReadProfileFile(context: common.UIAbilityContext): Promise<ProfileFileReadResult> {
    let uris: Array<string> = [];
    try {
      const selectOptions: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      selectOptions.maxSelectNumber = 1;
      selectOptions.fileSuffixFilters = PROFILE_IMPORT_FILE_SUFFIXES.slice();
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await docPicker.select(selectOptions);
    } catch (_pickerErr) {
      return ProfileFileImport.failure('', 0, 'ERR_FILE_IMPORT_PICKER');
    }

    if (!Array.isArray(uris) || uris.length === 0 || uris[0].trim().length === 0) {
      return ProfileFileImport.cancelledResult();
    }

    const selectedUri: string = uris[0];
    const displayName: string = ProfileImportFileService.extractSafeFileName(selectedUri);
    // Refuse a wrong file type before opening it at all.
    if (!ProfileFileImport.isAllowedFileName(displayName)) {
      return ProfileFileImport.failure(displayName, 0, 'ERR_FILE_IMPORT_TYPE');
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
      if (statSize > PROFILE_IMPORT_FILE_MAX_BYTES) {
        return ProfileFileImport.failure(displayName, statSize, 'ERR_FILE_IMPORT_TOO_LARGE');
      }
      const readRes: BackupBoundedReadResult = BackupBoundedStreamIo.readAllBytesBounded(
        (buf: ArrayBuffer): number => fileIo.readSync(fd, buf),
        PROFILE_IMPORT_FILE_MAX_BYTES
      );
      if (!readRes.ok || readRes.bytes === null) {
        return ProfileFileImport.failure(
          displayName,
          readRes.totalBytes,
          readRes.errorCode === 'ERR_BACKUP_TOO_LARGE' ? 'ERR_FILE_IMPORT_TOO_LARGE' : 'ERR_FILE_IMPORT_READ'
        );
      }
      return ProfileFileImport.decodeFileBytes(displayName, statSize, readRes.bytes);
    } catch (_readErr) {
      return ProfileFileImport.failure(displayName, 0, 'ERR_FILE_IMPORT_READ');
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file.fd);
        } catch (_closeErr) {
          // Nothing else to release; the descriptor is gone with the process at worst.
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
