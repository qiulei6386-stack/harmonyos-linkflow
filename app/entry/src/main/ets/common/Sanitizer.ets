import type { AppVisibilityItem, ProbeEvent, Stage1Report } from './ProbeModels';

export class Sanitizer {
  private static readonly REDACTED: string = '[REDACTED]';

  public static redactText(input: string): string {
    if (input.length === 0) {
      return '';
    }
    let out: string = input;

    // 1. PEM private keys or certificate blocks
    out = out.replace(
      /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/gi,
      '[REDACTED_PRIVATE_KEY]'
    );

    // 2. HTTP Authorization Bearer / Basic credentials
    out = out.replace(
      /\b(Bearer|Basic)\s+[A-Za-z0-9\-._~+/]+=*/gi,
      '$1 ' + Sanitizer.REDACTED
    );

    // 3. URLs containing embedded userinfo (e.g. https://user:pass@host/sub?token=abc)
    out = out.replace(
      /([a-zA-Z][a-zA-Z0-9+.-]*:\/\/)([^/@\s:]+):([^/@\s]+)@/g,
      '$1' + Sanitizer.REDACTED + ':' + Sanitizer.REDACTED + '@'
    );

    // 4. Sensitive URL query parameters (token, key, secret, password, auth, uuid, sub)
    out = out.replace(
      /([?&](?:token|access_token|auth|secret|password|passwd|pwd|key|api_key|apikey|uuid|privateKey|psk|session|sig|signature)=)([^&\s"']+)/gi,
      '$1' + Sanitizer.REDACTED
    );

    // 5. Key=value or JSON "key": "value" secret fields
    out = out.replace(
      /(["']?(?:password|passwd|pwd|secret|token|access_token|refresh_token|privateKey|private_key|apiKey|api_key|psk|credential|subscriptionUrl|subscription_url)["']?\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^\s,;}\]]+)/gi,
      '$1"' + Sanitizer.REDACTED + '"'
    );

    // 6. Proxy URI schemes carrying credentials (vless://, vmess://, trojan://, ss://, hysteria2://)
    out = out.replace(
      /\b(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic):\/\/[^\s"'<>]+/gi,
      '$1://' + Sanitizer.REDACTED
    );

    // 7. Long standalone base64/hex tokens (>= 32 chars) not already redacted
    out = out.replace(
      /\b[A-Fa-f0-9]{32,}\b/g,
      Sanitizer.REDACTED
    );

    return out;
  }

  public static maskIdentifier(identifier: string): string {
    const trimmed: string = identifier.trim();
    if (trimmed.length === 0) {
      return '';
    }
    if (trimmed.length <= 4) {
      return '****';
    }
    const prefixLen: number = Math.min(2, Math.floor(trimmed.length / 4));
    const suffixLen: number = Math.min(2, Math.floor(trimmed.length / 4));
    const prefix: string = trimmed.slice(0, prefixLen);
    const suffix: string = trimmed.slice(trimmed.length - suffixLen);
    return `${prefix}****${suffix}`;
  }

  public static sanitizeEvent(event: ProbeEvent): ProbeEvent {
    const sanitized: ProbeEvent = {
      id: event.id,
      timestampMs: event.timestampMs,
      category: event.category,
      source: event.source,
      level: event.level,
      code: event.code,
      message: Sanitizer.redactText(event.message)
    };
    // System reports may arrive on the next launch. Only retain finite epoch
    // milliseconds and the explicit 0 sentinel, never arbitrary payload fields.
    if (event.source === 'system') {
      const occurred: number | undefined = event.occurredAtMs;
      const received: number | undefined = event.receivedAtMs;
      if (typeof occurred === 'number' && Number.isSafeInteger(occurred) && occurred >= 0) {
        sanitized.occurredAtMs = occurred;
      }
      if (typeof received === 'number' && Number.isSafeInteger(received) && received >= 0) {
        sanitized.receivedAtMs = received;
      }
    }
    return sanitized;
  }

  public static sanitizeReport(report: Stage1Report): Stage1Report {
    const cleanEvents: Array<ProbeEvent> = [];
    for (let i = 0; i < report.events.length; i++) {
      cleanEvents.push(Sanitizer.sanitizeEvent(report.events[i]));
    }
    const cleanVisibility: Array<AppVisibilityItem> = [];
    for (let i = 0; i < report.appVisibilityChecks.length; i++) {
      const item: AppVisibilityItem = report.appVisibilityChecks[i];
      cleanVisibility.push({
        name: item.name,
        queryTarget: Sanitizer.redactText(item.queryTarget),
        method: item.method,
        supported: item.supported,
        outcome: item.outcome,
        errorCode: item.errorCode,
        statusText: Sanitizer.redactText(item.statusText)
      });
    }
    const cleanReport: Stage1Report = {
      reportVersion: report.reportVersion,
      generatedAtMs: report.generatedAtMs,
      disclaimer: report.disclaimer,
      selfBundleName: report.selfBundleName,
      vpnSnapshot: {
        phase: report.vpnSnapshot.phase,
        connectionStateMirror: report.vpnSnapshot.connectionStateMirror,
        dataPlaneAttached: report.vpnSnapshot.dataPlaneAttached,
        requestId: report.vpnSnapshot.requestId,
        generation: report.vpnSnapshot.generation,
        updatedAtMs: report.vpnSnapshot.updatedAtMs,
        tunFd: report.vpnSnapshot.tunFd,
        previousTunFd: report.vpnSnapshot.previousTunFd,
        protectProcessNetStatus: Sanitizer.redactText(report.vpnSnapshot.protectProcessNetStatus),
        authorizationGranted: report.vpnSnapshot.authorizationGranted,
        lastErrorCode: report.vpnSnapshot.lastErrorCode,
        lastErrorMessage: Sanitizer.redactText(report.vpnSnapshot.lastErrorMessage),
        coreErrorCode: report.vpnSnapshot.coreErrorCode,
        activeSplitMode: report.vpnSnapshot.activeSplitMode,
        appliedSplitCount: report.vpnSnapshot.appliedSplitCount,
        extensionAlive: report.vpnSnapshot.extensionAlive,
        note: Sanitizer.redactText(report.vpnSnapshot.note)
      },
      powerSnapshot: report.powerSnapshot,
      appVisibilityChecks: cleanVisibility,
      networkEvents: report.networkEvents,
      events: cleanEvents
    };
    return cleanReport;
  }
}
