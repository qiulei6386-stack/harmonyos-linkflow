import { http } from '@kit.NetworkKit';
import { RULE_PACK_MAX_BYTES, RulePackUpdate } from '../core/RulePackUpdate';

export interface RulePackFetchResult {
  ok: boolean;
  text: string;
  byteLength: number;
  httpStatus: number;
  maskedHost: string;
  /** '' | ERR_PACK_FETCH_URL | ERR_PACK_FETCH_REDIRECT | ERR_PACK_FETCH_HTTP | ERR_PACK_FETCH_NETWORK | ERR_PACK_EMPTY | ERR_PACK_TOO_LARGE */
  errorCode: string;
}

/**
 * One request to the update address of a publisher the user trusts, only when the user taps
 * "check for update". https only, no account in the address, no redirects followed, size-capped,
 * no cache, no retries. Addresses found inside a pack are never requested.
 */
export class RulePackUpdateFetchService {
  private static readonly requests: Set<http.HttpRequest> = new Set<http.HttpRequest>();

  public static cancelForPrivacy(): void {
    RulePackUpdateFetchService.requests.forEach((request: http.HttpRequest) => {
      try {
        request.destroy();
      } catch (_err) {
        // A completed request may already have released its transport.
      }
    });
    RulePackUpdateFetchService.requests.clear();
  }

  public static async fetchRulePack(updateUrl: string, timeoutMs: number = 15000): Promise<RulePackFetchResult> {
    const maskedHost: string = RulePackUpdate.maskUrlHost(updateUrl);
    if (!RulePackUpdate.validateUpdateUrl(updateUrl)) {
      return RulePackUpdateFetchService.fail('ERR_PACK_FETCH_URL', 0, maskedHost);
    }
    const client: http.HttpRequest = http.createHttp();
    RulePackUpdateFetchService.requests.add(client);
    try {
      const resp: http.HttpResponse = await client.request(updateUrl.trim(), {
        method: http.RequestMethod.GET,
        maxRedirects: 0,
        expectDataType: http.HttpDataType.STRING,
        usingCache: false,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs,
        maxLimit: RULE_PACK_MAX_BYTES,
        header: {
          'Accept': 'application/json',
          'Cache-Control': 'no-cache, no-store'
        }
      });
      if (!RulePackUpdateFetchService.requests.has(client)) {
        throw new Error('cancelled');
      }
      const status: number = resp.responseCode;
      if (status >= 300 && status < 400) {
        return RulePackUpdateFetchService.fail('ERR_PACK_FETCH_REDIRECT', status, maskedHost);
      }
      if (status !== 200) {
        return RulePackUpdateFetchService.fail('ERR_PACK_FETCH_HTTP', status, maskedHost);
      }
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      if (body.trim().length === 0) {
        return RulePackUpdateFetchService.fail('ERR_PACK_EMPTY', status, maskedHost);
      }
      const byteLength: number = RulePackUpdate.utf8ByteLength(body);
      if (byteLength > RULE_PACK_MAX_BYTES) {
        return RulePackUpdateFetchService.fail('ERR_PACK_TOO_LARGE', status, maskedHost);
      }
      return { ok: true, text: body, byteLength: byteLength, httpStatus: status, maskedHost: maskedHost, errorCode: '' };
    } catch (_netErr) {
      return RulePackUpdateFetchService.fail('ERR_PACK_FETCH_NETWORK', 0, maskedHost);
    } finally {
      try {
        if (RulePackUpdateFetchService.requests.delete(client)) {
          client.destroy();
        }
      } catch (_destroyErr) {
        // nothing else to release
      }
    }
  }

  private static fail(code: string, status: number, maskedHost: string): RulePackFetchResult {
    return { ok: false, text: '', byteLength: 0, httpStatus: status, maskedHost: maskedHost, errorCode: code };
  }
}
