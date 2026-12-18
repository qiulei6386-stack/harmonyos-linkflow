import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { MAX_IMPORT_BODY_CHARS, ProfileImportParser } from '../core/ProfileImportParser';

export interface SubscriptionFetchResult {
  ok: boolean;
  bodyText: string;
  httpStatus: number;
  maskedHost: string;
  errorMessage: string;
}

/**
 * Explicit user-triggered HTTPS subscription downloader.
 * - Never auto-runs in background or on startup.
 * - Rejects non-HTTPS URLs, embedded credentials, and redirects (only HTTP 200 accepted).
 * - Enforces response size cap (256 KiB) and 10s connect/read timeout.
 * - Never logs raw URLs, tokens, or response bodies.
 */
export class SubscriptionFetchService {
  public static async fetchHttpsSubscription(
    rawUrl: string,
    timeoutMs: number = 10000
  ): Promise<SubscriptionFetchResult> {
    const check = ProfileImportParser.validateSubscriptionUrl(rawUrl);
    if (!check.valid) {
      return {
        ok: false,
        bodyText: '',
        httpStatus: 0,
        maskedHost: check.maskedHost,
        errorMessage: check.errors.join(' ')
      };
    }

    const client: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await client.request(check.normalizedUrl, {
        method: http.RequestMethod.GET,
        maxRedirects: 0,
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        maxLimit: MAX_IMPORT_BODY_CHARS,
        header: {
          'Accept': 'text/plain, */*;q=0.5',
          'Cache-Control': 'no-cache, no-store',
          'User-Agent': 'LinkFlow-HarmonyOS/1.0'
        }
      });

      const status: number = resp.responseCode;
      if (status >= 300 && status < 400) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: `订阅服务器返回重定向 (HTTP ${status})，出于防凭据泄露策略拒绝自动跳转，请使用最终 HTTPS 地址或离线导入正文。`
        };
      }
      if (status !== 200) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: `拉取订阅失败 (HTTP ${status})，请检查订阅地址有效性及网络状态。`
        };
      }

      const rawBody: string = typeof resp.result === 'string' ? resp.result : '';
      if (rawBody.trim().length === 0) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: '订阅服务器返回空内容。'
        };
      }
      if (rawBody.length > MAX_IMPORT_BODY_CHARS) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: `订阅正文超过 ${Math.floor(MAX_IMPORT_BODY_CHARS / 1024)} KiB 上限，请改用离线拆分导入。`
        };
      }

      return {
        ok: true,
        bodyText: rawBody,
        httpStatus: status,
        maskedHost: check.maskedHost,
        errorMessage: ''
      };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      return {
        ok: false,
        bodyText: '',
        httpStatus: 0,
        maskedHost: check.maskedHost,
        errorMessage: `HTTPS 拉取失败 (code=${code})，请确认网络畅通或直接粘贴已下载的订阅正文。`
      };
    } finally {
      try {
        client.destroy();
      } catch (_destroyErr) {
        // ignore cleanup failure
      }
    }
  }
}
