// A session may only remove the exact file named in its own request.
// Never reuse a path across generations, even for identical configuration.
export class RuntimeConfigHandoff {
  private static tokenSeq: number = 0;

  /** Monotonic-per-process token identifying ONE write of the handoff file. */
  public static buildToken(nowMs: number, writerTag: string): string {
    RuntimeConfigHandoff.tokenSeq += 1;
    const tag: string = writerTag.replace(/[^a-z0-9]/gi, '').substring(0, 8);
    return `${nowMs}_${tag}_${RuntimeConfigHandoff.tokenSeq}`;
  }

  public static fileName(token: string): string {
    return token.length > 0 ? `singbox_runtime_config_${token}.json` : 'singbox_runtime_config.json';
  }

  public static isConfigPath(baseDir: string, path: string): boolean {
    const prefix: string = baseDir + '/';
    return path.startsWith(prefix) && /^singbox_runtime_config(_[a-zA-Z0-9_]+)?[.]json$/.test(path.substring(prefix.length));
  }
}
