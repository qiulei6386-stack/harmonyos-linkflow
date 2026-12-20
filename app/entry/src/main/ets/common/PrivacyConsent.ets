import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

/**
 * One UI writer. Readers in the app, card and VPN processes never rely on
 * cached preferences. Keep this record out of configuration backups. A new
 * policy revision or a new grant invalidates earlier pending VPN requests.
 */
export class PrivacyConsent {
  public static readonly VERSION: string = '2026-12-20.1';
  public static readonly FILE_NAME: string = 'privacy_consent';
  private static readonly DIR_NAME: string = 'stage1_probe';

  public static grant(context: common.Context): string {
    try {
      const path: string = `${context.filesDir}/${PrivacyConsent.DIR_NAME}/${PrivacyConsent.FILE_NAME}`;
      const record: string = fileIo.readTextSync(path);
      const prefix: string = PrivacyConsent.VERSION + '/';
      if (!record.startsWith(prefix)) {
        return '';
      }
      const nonce: string = record.slice(prefix.length);
      if (nonce.length !== 36 || !/^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$/.test(nonce)) {
        return '';
      }
      return record;
    } catch (_error) {
      return '';
    }
  }

  public static isAccepted(context: common.Context): boolean {
    return PrivacyConsent.grant(context).length > 0;
  }

  public static isCurrent(context: common.Context, grant: string | undefined): boolean {
    return typeof grant === 'string' && grant.length > 0 && PrivacyConsent.grant(context) === grant;
  }

  public static setAccepted(context: common.Context, accepted: boolean): boolean {
    let temp: string = '';
    let file: fileIo.File | null = null;
    try {
      const dir: string = `${context.filesDir}/${PrivacyConsent.DIR_NAME}`;
      const path: string = `${dir}/${PrivacyConsent.FILE_NAME}`;
      if (!accepted) {
        // Unlink works even when no space is left to write a new file. The
        // extension's existing directory watcher also receives this change.
        // Drop the matching handoff copy first, while a UI failure can still
        // be reported without leaving its authorization state out of sync.
        const request: string = dir + '/probe_request.json';
        if (fileIo.accessSync(request)) {
          fileIo.unlinkSync(request);
        }
        if (fileIo.accessSync(path)) {
          fileIo.unlinkSync(path);
        }
        return !fileIo.accessSync(path);
      }
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir, true);
      }
      const value: string = PrivacyConsent.VERSION + '/' + util.generateRandomUUID();
      temp = path + '.tmp';
      file = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      if (fileIo.writeSync(file.fd, value) !== value.length) {
        return false;
      }
      fileIo.fsyncSync(file.fd);
      fileIo.closeSync(file);
      file = null;
      fileIo.renameSync(temp, path);
      temp = '';
      if (PrivacyConsent.isCurrent(context, value)) {
        return true;
      }
      fileIo.unlinkSync(path);
      return false;
    } catch (_error) {
      return false;
    } finally {
      if (file !== null) {
        try {
          fileIo.closeSync(file);
        } catch (_closeError) {}
      }
      if (temp.length > 0) {
        try {
          fileIo.unlinkSync(temp);
        } catch (_unlinkError) {}
      }
    }
  }
}
