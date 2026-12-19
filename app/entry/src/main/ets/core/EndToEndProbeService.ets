import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ConnectionDiagnostics } from './ConnectionDiagnostics';
import type { EndToEndEvidence } from './ConnectionDiagnostics';

export class EndToEndProbeService {
  /**
   * Executes a single non-cached HTTP HEAD verification against a user-authorized target URL.
   * Never uses direct fallback when tunnel fails.
   */
  public static async verifyAuthorizedEndpoint(
    targetUrl: string,
    physicalNetAvailable: boolean,
    timeoutMs: number = 5000
  ): Promise<EndToEndEvidence> {
    const cleanUrl: string = targetUrl.trim();
    const nowMs: number = Date.now();
    if (cleanUrl.length === 0) {
      return {
        status: 'UNTESTED',
        latencyMs: 0,
        checkedAtMs: 0,
        usedDirectFallback: false,
        detail: '未配置用户授权探测 URL，空闲态不主动发包（等待用户点击验证或发起真实请求）。'
      };
    }
    if (cleanUrl.indexOf('https://') !== 0 && cleanUrl.indexOf('http://') !== 0) {
      return ConnectionDiagnostics.classifyEndToEndOutcome(
        false,
        0,
        physicalNetAvailable,
        false,
        true,
        'Invalid probe URL scheme: expected http:// or https://',
        nowMs
      );
    }

    const startedMs: number = Date.now();
    const client: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await client.request(cleanUrl, {
        method: http.RequestMethod.HEAD,
        usingCache: false,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        header: {
          'Cache-Control': 'no-cache, no-store',
          'Pragma': 'no-cache'
        }
      });
      const latencyMs: number = Date.now() - startedMs;
      const statusCode: number = resp.responseCode;
      if (statusCode >= 200 && statusCode < 300) {
        return ConnectionDiagnostics.classifyEndToEndOutcome(
          true,
          latencyMs,
          physicalNetAvailable,
          false,
          false,
          `HTTP ${statusCode} (usingCache=false, directFallback=false)`,
          Date.now()
        );
      }
      if (statusCode >= 300 && statusCode < 400) {
        return ConnectionDiagnostics.classifyEndToEndOutcome(
          false,
          latencyMs,
          physicalNetAvailable,
          false,
          true,
          `目标站点发生跳转 (HTTP ${statusCode})，未判定直连或本地断流`,
          Date.now()
        );
      }
      return ConnectionDiagnostics.classifyEndToEndOutcome(
        false,
        latencyMs,
        physicalNetAvailable,
        false,
        true,
        `目标站点返回单站异常 (HTTP ${statusCode})，未判定直连或本地断流`,
        Date.now()
      );
    } catch (err) {
      const latencyMs: number = Date.now() - startedMs;
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      const dnsFailure: boolean = code === 2300006;
      return ConnectionDiagnostics.classifyEndToEndOutcome(
        false,
        latencyMs,
        physicalNetAvailable,
        dnsFailure,
        false,
        `E2E HTTP probe error code=${code}: ${error.message ?? 'request failed'}`,
        Date.now()
      );
    } finally {
      try {
        client.destroy();
      } catch (_destroyErr) {
        // ignore client destroy cleanup failure
      }
    }
  }
}
