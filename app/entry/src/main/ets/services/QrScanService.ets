import { scanBarcode, scanCore } from '@kit.ScanKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface QrScanResult {
  ok: boolean;
  canceled: boolean;
  rawText: string;
  errorMessage: string;
}

const SCAN_SERVICE_CANCELED_CODE: number = 1000500002;

/**
 * Native HarmonyOS QR code scanning service built on official public `@kit.ScanKit`.
 * - Launches the system default QR scan UI with both camera and photo-album support (`enableAlbum: true`).
 * - System ScanKit default UI handles camera/album authorization securely without requiring
 *   `ohos.permission.CAMERA` in module.json5.
 * - Never logs, persists, or uploads scanned QR text; callers must pass `rawText` through
 *   offline preview & explicit user confirmation (and NEVER auto-fetch HTTPS URLs).
 */
export class QrScanService {
  public static async scanQrCode(context: common.UIAbilityContext | null): Promise<QrScanResult> {
    if (context === null) {
      return {
        ok: false,
        canceled: false,
        rawText: '',
        errorMessage: '页面尚未就绪，请稍后再试扫码导入。'
      };
    }

    if (!canIUse('SystemCapability.Multimedia.Scan.ScanBarcode')) {
      return {
        ok: false,
        canceled: false,
        rawText: '',
        errorMessage: '当前设备不支持系统扫码能力，请直接粘贴订阅地址或节点链接导入。'
      };
    }

    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };

    try {
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(context, options);
      const scannedText: string = typeof result.originalValue === 'string'
        ? result.originalValue.trim()
        : '';
      if (scannedText.length === 0) {
        return {
          ok: false,
          canceled: false,
          rawText: '',
          errorMessage: '未在二维码中识别到有效文本，请确认二维码清晰且包含订阅或节点信息。'
        };
      }
      return {
        ok: true,
        canceled: false,
        rawText: scannedText,
        errorMessage: ''
      };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      if (code === SCAN_SERVICE_CANCELED_CODE || code === scanCore.ScanErrorCode.SCAN_SERVICE_CANCELED) {
        return {
          ok: false,
          canceled: true,
          rawText: '',
          errorMessage: ''
        };
      }
      return {
        ok: false,
        canceled: false,
        rawText: '',
        errorMessage: `扫码未能完成（错误码 ${code}），请检查相机可用性或改为粘贴导入。`
      };
    }
  }
}
