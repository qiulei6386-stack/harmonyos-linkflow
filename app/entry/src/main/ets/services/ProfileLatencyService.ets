import { connection, socket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';

export interface LatencyCheckOutcome {
  ok: boolean;
  /** Measured TCP handshake latency in ms, or -1 if unreachable/unknown. */
  latencyMs: number;
  checkedAtMs: number;
  detail: string;
}

/**
 * Strictly on-demand, single-shot TCP connect latency probe for user-authorized proxy endpoints.
 *
 * Power & privacy invariants:
 * - NEVER schedules periodic or background polling. Only executes when the user explicitly taps "测延迟".
 * - Resolves host via default system network and opens one short-timeout TCP handshake (<= 3500 ms),
 *   closing the socket immediately in `finally`.
 * - Returns latencyMs = -1 ("未知") whenever offline, DNS fails, or TCP handshake fails/times out.
 * - Never logs raw hostnames, IPs, or credentials.
 */
export class ProfileLatencyService {
  public static async probeTcpEndpoint(
    serverHost: string,
    serverPort: number,
    isPhysicalOnline: boolean,
    timeoutMs: number = 3500
  ): Promise<LatencyCheckOutcome> {
    const checkedAtMs: number = Date.now();
    const host: string = serverHost.trim();
    if (!isPhysicalOnline) {
      return {
        ok: false,
        latencyMs: -1,
        checkedAtMs: checkedAtMs,
        detail: '当前无可用物理网络，延迟未知'
      };
    }
    if (host.length === 0 || !Number.isInteger(serverPort) || serverPort <= 0 || serverPort > 65535) {
      return {
        ok: false,
        latencyMs: -1,
        checkedAtMs: checkedAtMs,
        detail: '节点地址或端口无效，延迟未知'
      };
    }

    let resolvedIp: string = host;
    let family: number = host.indexOf(':') >= 0 ? 2 : 1;
    const isIpLiteral: boolean = ProfileLatencyService.looksLikeIpLiteral(host);
    if (!isIpLiteral) {
      try {
        const addrs: Array<connection.NetAddress> = await connection.getAddressesByName(host);
        if (addrs.length === 0 || addrs[0].address.trim().length === 0) {
          return {
            ok: false,
            latencyMs: -1,
            checkedAtMs: Date.now(),
            detail: '域名解析无结果，延迟未知'
          };
        }
        resolvedIp = addrs[0].address.trim();
        family = addrs[0].family === 2 || resolvedIp.indexOf(':') >= 0 ? 2 : 1;
      } catch (dnsErr) {
        const error: BusinessError = dnsErr as BusinessError;
        return {
          ok: false,
          latencyMs: -1,
          checkedAtMs: Date.now(),
          detail: `域名解析失败 (code=${error.code ?? -1})，延迟未知`
        };
      }
    }

    const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
    const startedMs: number = Date.now();
    try {
      const targetAddr: socket.NetAddress = {
        address: resolvedIp,
        port: serverPort,
        family: family
      };
      const connectOpts: socket.TCPConnectOptions = {
        address: targetAddr,
        timeout: timeoutMs >= 1000 ? timeoutMs : 3500
      };
      await tcp.connect(connectOpts);
      const elapsed: number = Math.max(1, Date.now() - startedMs);
      return {
        ok: true,
        latencyMs: elapsed,
        checkedAtMs: Date.now(),
        detail: `TCP 握手 ${elapsed} ms`
      };
    } catch (connErr) {
      const error: BusinessError = connErr as BusinessError;
      return {
        ok: false,
        latencyMs: -1,
        checkedAtMs: Date.now(),
        detail: `节点暂不可达 (code=${error.code ?? -1})，延迟未知`
      };
    } finally {
      try {
        await tcp.close();
      } catch (_closeErr) {
        // ignore cleanup error
      }
    }
  }

  private static looksLikeIpLiteral(host: string): boolean {
    if (host.indexOf(':') >= 0) {
      return true;
    }
    const parts: Array<string> = host.split('.');
    if (parts.length !== 4) {
      return false;
    }
    for (let i = 0; i < parts.length; i++) {
      if (parts[i].length === 0 || parts[i].length > 3) {
        return false;
      }
      for (let j = 0; j < parts[i].length; j++) {
        const ch: number = parts[i].charCodeAt(j);
        if (ch < 48 || ch > 57) {
          return false;
        }
      }
      const num: number = Number(parts[i]);
      if (num < 0 || num > 255) {
        return false;
      }
    }
    return true;
  }
}
