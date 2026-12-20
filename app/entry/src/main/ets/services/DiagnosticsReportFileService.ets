import { fileIo, picker } from '@kit.CoreFileKit';
import type { common } from '@kit.AbilityKit';
import { DiagnosticsReportExport } from '../core/DiagnosticsReportExport';
import type { DiagnosticsFileSaveResult } from '../core/DiagnosticsReportExport';
import { EncryptedBackupService } from '../core/EncryptedBackupService';

/**
 * Saves the COMPLETE anonymous diagnostics report to a file the user picks in the system save dialog.
 *
 * - The dialog hands back a URI the user chose; no storage permission is requested or needed.
 * - Bounded short-write handling and the size check after flushing live in the pure
 *   `DiagnosticsReportExport.writeReportBytes`, so they are verified offline.
 * - The opened file is always closed. Nothing is sent over the network.
 */
export class DiagnosticsReportFileService {
  public static async saveReportFile(
    context: common.UIAbilityContext,
    fullJson: string,
    suggestedFileName: string,
    canSave: () => boolean
  ): Promise<DiagnosticsFileSaveResult> {
    const bytes: Uint8Array = EncryptedBackupService.encodeUtf8(fullJson);
    const pre: DiagnosticsFileSaveResult | null = DiagnosticsReportExport.checkPayloadBeforeSave(
      suggestedFileName,
      bytes.byteLength
    );
    if (pre !== null) {
      return pre;
    }

    let uris: Array<string> = [];
    try {
      const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [suggestedFileName];
      saveOptions.fileSuffixChoices = ['.json'];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      uris = await docPicker.save(saveOptions);
    } catch (_pickerErr) {
      return DiagnosticsReportExport.failedSave(suggestedFileName, bytes.byteLength, 'ERR_DIAG_PICKER');
    }
    if (!canSave() || !Array.isArray(uris) || uris.length === 0 || uris[0].trim().length === 0) {
      return DiagnosticsReportExport.cancelledSave(suggestedFileName, bytes.byteLength);
    }

    const targetUri: string = uris[0];
    const shownName: string = DiagnosticsReportExport.safeDisplayName(targetUri, suggestedFileName);
    let opened: fileIo.File | null = null;
    try {
      opened = fileIo.openSync(targetUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    } catch (_openErr) {
      opened = null;
    }
    if (opened === null) {
      return DiagnosticsReportExport.failedSave(shownName, bytes.byteLength, 'ERR_DIAG_OPEN');
    }
    const file: fileIo.File = opened;
    try {
      const fd: number = file.fd;
      return DiagnosticsReportExport.writeReportBytes(
        shownName,
        bytes,
        (chunk: ArrayBuffer): number => fileIo.writeSync(fd, chunk),
        (): number => {
          fileIo.fsyncSync(fd);
          const st: fileIo.Stat = fileIo.statSync(fd);
          return typeof st.size === 'number' ? st.size : -1;
        }
      );
    } catch (_writeErr) {
      return DiagnosticsReportExport.failedSave(shownName, bytes.byteLength, 'ERR_DIAG_WRITE');
    } finally {
      try {
        fileIo.closeSync(file.fd);
      } catch (_closeErr) {
        // Nothing else to release; the descriptor goes away with the process at worst.
      }
    }
  }
}
