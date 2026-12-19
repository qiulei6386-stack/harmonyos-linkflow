import { EncryptedBackupService } from './EncryptedBackupService';
import type { LocalizedStringsBundle } from './LocaleManager';
import { MAX_IMPORT_BODY_CHARS, ProfileImportParser } from './ProfileImportParser';
import type { ProfileImportPreview } from './ProfileImportParser';

/** File name endings the system picker is asked for; anything else is refused before reading. */
export const PROFILE_IMPORT_FILE_SUFFIXES: Array<string> = ['.txt', '.yaml', '.yml', '.json'];
/** Hard byte limit for one imported file, matching the pasted-text body limit. */
export const PROFILE_IMPORT_FILE_MAX_BYTES: number = 2 * 1024 * 1024;

export type ProfileFileImportErrorCode =
  | ''
  | 'ERR_FILE_IMPORT_CANCELLED'
  | 'ERR_FILE_IMPORT_PICKER'
  | 'ERR_FILE_IMPORT_TYPE'
  | 'ERR_FILE_IMPORT_TOO_LARGE'
  | 'ERR_FILE_IMPORT_EMPTY'
  | 'ERR_FILE_IMPORT_NOT_TEXT'
  | 'ERR_FILE_IMPORT_READ';

export interface ProfileFileReadResult {
  ok: boolean;
  cancelled: boolean;
  displayFileName: string;
  byteLength: number;
  /** Decoded file text; always empty unless `ok` is true. */
  text: string;
  errorCode: ProfileFileImportErrorCode;
}

export type ProfileFileImportAction = 'preview' | 'needs_explicit_fetch';

export interface ProfileFileImportPlan {
  action: ProfileFileImportAction;
  /** Same preview a pasted text would produce; null only when a web address needs an explicit tap. */
  preview: ProfileImportPreview | null;
  /** HTTPS subscription address found in the file. It is NEVER requested by this module. */
  stagedHttpsUrl: string;
  maskedHost: string;
  suggestedSubName: string;
}

/**
 * Rules for importing node profiles from a file the user picked.
 *
 * Pure: no file access, no network, no storage. It only turns bytes into text and text into the
 * SAME preview the paste box produces, so limits, de-duplication, masking and the explicit
 * "confirm to save" step are shared. Nothing here can change saved profiles.
 */
export class ProfileFileImport {
  public static isAllowedFileName(fileName: string): boolean {
    const lower: string = fileName.trim().toLowerCase();
    for (let i = 0; i < PROFILE_IMPORT_FILE_SUFFIXES.length; i++) {
      const suffix: string = PROFILE_IMPORT_FILE_SUFFIXES[i];
      if (lower.length > suffix.length && lower.endsWith(suffix)) {
        return true;
      }
    }
    return false;
  }

  public static cancelledResult(): ProfileFileReadResult {
    return ProfileFileImport.failure('', 0, 'ERR_FILE_IMPORT_CANCELLED', true);
  }

  public static failure(
    displayFileName: string,
    byteLength: number,
    errorCode: ProfileFileImportErrorCode,
    cancelled: boolean = false
  ): ProfileFileReadResult {
    return {
      ok: false,
      cancelled: cancelled,
      displayFileName: displayFileName,
      byteLength: byteLength,
      text: '',
      errorCode: errorCode
    };
  }

  /**
   * Validates and decodes what was read from the picked file.
   * `declaredSize` is the size the file system reported (-1 when unknown); `bytes` is null when
   * reading failed.
   */
  public static decodeFileBytes(
    displayFileName: string,
    declaredSize: number,
    bytes: Uint8Array | null
  ): ProfileFileReadResult {
    if (!ProfileFileImport.isAllowedFileName(displayFileName)) {
      return ProfileFileImport.failure(displayFileName, 0, 'ERR_FILE_IMPORT_TYPE');
    }
    if (declaredSize > PROFILE_IMPORT_FILE_MAX_BYTES) {
      return ProfileFileImport.failure(displayFileName, declaredSize, 'ERR_FILE_IMPORT_TOO_LARGE');
    }
    if (bytes === null) {
      return ProfileFileImport.failure(displayFileName, 0, 'ERR_FILE_IMPORT_READ');
    }
    if (bytes.byteLength > PROFILE_IMPORT_FILE_MAX_BYTES) {
      return ProfileFileImport.failure(displayFileName, bytes.byteLength, 'ERR_FILE_IMPORT_TOO_LARGE');
    }
    let body: Uint8Array = bytes;
    if (body.byteLength >= 3 && body[0] === 0xef && body[1] === 0xbb && body[2] === 0xbf) {
      body = body.slice(3);
    }
    if (body.byteLength === 0) {
      return ProfileFileImport.failure(displayFileName, bytes.byteLength, 'ERR_FILE_IMPORT_EMPTY');
    }
    // A NUL byte never appears in a text profile; treat the file as binary or damaged.
    for (let i = 0; i < body.byteLength; i++) {
      if (body[i] === 0) {
        return ProfileFileImport.failure(displayFileName, bytes.byteLength, 'ERR_FILE_IMPORT_NOT_TEXT');
      }
    }
    const text: string | null = EncryptedBackupService.decodeUtf8(body);
    if (text === null) {
      return ProfileFileImport.failure(displayFileName, bytes.byteLength, 'ERR_FILE_IMPORT_NOT_TEXT');
    }
    if (text.trim().length === 0) {
      return ProfileFileImport.failure(displayFileName, bytes.byteLength, 'ERR_FILE_IMPORT_EMPTY');
    }
    if (text.length > MAX_IMPORT_BODY_CHARS) {
      return ProfileFileImport.failure(displayFileName, bytes.byteLength, 'ERR_FILE_IMPORT_TOO_LARGE');
    }
    return {
      ok: true,
      cancelled: false,
      displayFileName: displayFileName,
      byteLength: bytes.byteLength,
      text: text,
      errorCode: ''
    };
  }

  /**
   * Turns file text into an import plan. A subscription web address is only reported back so the
   * page can ask for an explicit tap; this function performs no request of any kind.
   */
  public static planFromText(text: string, existingDedupHashes: Set<string>): ProfileFileImportPlan {
    const preview: ProfileImportPreview = ProfileImportParser.parseUniversalInput(text, existingDedupHashes);
    if (
      preview.requiresExplicitFetch === true &&
      preview.normalizedHttpsUrl !== undefined &&
      preview.normalizedHttpsUrl.length > 0
    ) {
      return {
        action: 'needs_explicit_fetch',
        preview: null,
        stagedHttpsUrl: preview.normalizedHttpsUrl,
        maskedHost: preview.maskedSubscriptionHost !== undefined ? preview.maskedSubscriptionHost : '',
        suggestedSubName: preview.suggestedSubName !== undefined ? preview.suggestedSubName : ''
      };
    }
    return {
      action: 'preview',
      preview: preview,
      stagedHttpsUrl: '',
      maskedHost: '',
      suggestedSubName: preview.suggestedSubName !== undefined ? preview.suggestedSubName : ''
    };
  }

  /** Plain-language reason for a failed read; empty for success and for a user cancel. */
  public static describeError(errorCode: ProfileFileImportErrorCode, bundle: LocalizedStringsBundle): string {
    if (errorCode === 'ERR_FILE_IMPORT_TYPE') {
      return bundle.profilesImportFileErrType;
    }
    if (errorCode === 'ERR_FILE_IMPORT_TOO_LARGE') {
      return bundle.profilesImportFileErrTooLarge;
    }
    if (errorCode === 'ERR_FILE_IMPORT_EMPTY') {
      return bundle.profilesImportFileErrEmpty;
    }
    if (errorCode === 'ERR_FILE_IMPORT_NOT_TEXT') {
      return bundle.profilesImportFileErrNotText;
    }
    if (errorCode === 'ERR_FILE_IMPORT_READ') {
      return bundle.profilesImportFileErrRead;
    }
    if (errorCode === 'ERR_FILE_IMPORT_PICKER') {
      return bundle.profilesImportFileErrPicker;
    }
    return '';
  }
}
