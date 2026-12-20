import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AirportSubscriptionParser } from '../core/AirportSubscriptionParser';
import type { ParsedSubscriptionQuota } from '../core/AirportSubscriptionParser';
import { MAX_IMPORT_BODY_CHARS, ProfileImportParser } from '../core/ProfileImportParser';
import type { SubscriptionQuotaInfo } from '../core/ProfileStore';

export interface SubscriptionFetchResult {
  ok: boolean;
  bodyText: string;
  httpStatus: number;
  maskedHost: string;
  errorMessage: string;
  suggestedTitle: string;
  quotaInfo?: SubscriptionQuotaInfo;
}

/**
 * Explicit user-triggered HTTPS airport subscription downloader.
 * - Never auto-runs in background or on startup.
 * - Rejects non-HTTPS URLs, embedded credentials, and redirects (only HTTP 200 accepted).
 * - Enforces response size cap (2 MiB) and 15s connect/read timeout.
 * - Sends airport-compatible Accept & User-Agent headers and parses `Subscription-Userinfo`,
 *   `Profile-Title`, and `Content-Disposition` metadata without logging raw URLs or bodies.
 */
export class SubscriptionFetchService {
  private static readonly requests: Set<http.HttpRequest> = new Set<http.HttpRequest>();

  public static cancelForPrivacy(): void {
    SubscriptionFetchService.requests.forEach((request: http.HttpRequest) => {
      try {
        request.destroy();
      } catch (_err) {
        // A completed request may already have released its transport.
      }
    });
    SubscriptionFetchService.requests.clear();
  }

  public static async fetchHttpsSubscription(
    rawUrl: string,
    timeoutMs: number = 15000
  ): Promise<SubscriptionFetchResult> {
    const check = ProfileImportParser.validateSubscriptionUrl(rawUrl);
    if (!check.valid) {
      return {
        ok: false,
        bodyText: '',
        httpStatus: 0,
        maskedHost: check.maskedHost,
        errorMessage: check.errors.join(' '),
        suggestedTitle: ''
      };
    }

    const client: http.HttpRequest = http.createHttp();
    SubscriptionFetchService.requests.add(client);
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
          'Accept': 'text/plain, application/yaml, application/x-yaml, application/json, */*;q=0.5',
          'Cache-Control': 'no-cache, no-store',
          'User-Agent': 'LinkFlow-HarmonyOS/1.0 sing-box/1.14.9 clash.meta'
        }
      });

      if (!SubscriptionFetchService.requests.has(client)) {
        throw new Error('cancelled');
      }
      const status: number = resp.responseCode;
      if (status >= 300 && status < 400) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: `订阅服务器返回重定向 (HTTP ${status})，出于防凭据泄露策略拒绝自动跳转，请使用最终 HTTPS 地址或离线导入正文。`,
          suggestedTitle: ''
        };
      }
      if (status !== 200) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: `拉取订阅失败 (HTTP ${status})，请检查订阅地址有效性及网络状态。`,
          suggestedTitle: ''
        };
      }

      const rawBody: string = typeof resp.result === 'string' ? resp.result : '';
      if (rawBody.trim().length === 0) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: '订阅服务器返回空内容。',
          suggestedTitle: ''
        };
      }
      if (rawBody.length > MAX_IMPORT_BODY_CHARS) {
        return {
          ok: false,
          bodyText: '',
          httpStatus: status,
          maskedHost: check.maskedHost,
          errorMessage: `订阅正文超过 ${Math.floor(MAX_IMPORT_BODY_CHARS / 1024)} KiB 上限，请改用离线拆分导入。`,
          suggestedTitle: ''
        };
      }

      let suggestedTitle: string = '';
      let quotaInfo: SubscriptionQuotaInfo | undefined = undefined;
      try {
        const headerJson: string = resp.header !== undefined ? JSON.stringify(resp.header) : '';
        if (headerJson.length > 0) {
          const userinfoRaw: string = AirportSubscriptionParser.extractHeaderValueFromJson(
            headerJson,
            'subscription-userinfo'
          );
          const parsedQuota: ParsedSubscriptionQuota | null =
            AirportSubscriptionParser.parseSubscriptionUserinfo(userinfoRaw);
          if (parsedQuota !== null) {
            quotaInfo = {
              uploadBytes: parsedQuota.uploadBytes,
              downloadBytes: parsedQuota.downloadBytes,
              totalBytes: parsedQuota.totalBytes,
              expireAtSec: parsedQuota.expireAtSec
            };
          }
          const profileTitleRaw: string = AirportSubscriptionParser.extractHeaderValueFromJson(
            headerJson,
            'profile-title'
          );
          const contentDispRaw: string = AirportSubscriptionParser.extractHeaderValueFromJson(
            headerJson,
            'content-disposition'
          );
          suggestedTitle = AirportSubscriptionParser.parseSubscriptionTitleFromHeaders(
            profileTitleRaw,
            contentDispRaw,
            ProfileImportParser.decodeBase64ToUtf8
          );
        }
      } catch (_hdrErr) {
        // Metadata headers are optional; never fail a valid subscription fetch.
      }

      return {
        ok: true,
        bodyText: rawBody,
        httpStatus: status,
        maskedHost: check.maskedHost,
        errorMessage: '',
        suggestedTitle: suggestedTitle,
        quotaInfo: quotaInfo
      };
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      const code: number = error.code ?? -1;
      return {
        ok: false,
        bodyText: '',
        httpStatus: 0,
        maskedHost: check.maskedHost,
        errorMessage: `HTTPS 拉取失败 (code=${code})，请确认网络畅通或直接粘贴已下载的订阅正文。`,
        suggestedTitle: ''
      };
    } finally {
      try {
        if (SubscriptionFetchService.requests.delete(client)) {
          client.destroy();
        }
      } catch (_destroyErr) {
        // ignore cleanup failure
      }
    }
  }
}
