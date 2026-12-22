import type { RoutingFallbackPolicy } from '../common/SplitScopeFingerprint';
import {
  BUILTIN_LAN_DOMAIN_SUFFIXES,
  FALLBACK_CORE_CN_CIDRS,
  FALLBACK_CORE_CN_SUFFIXES,
  SmartRoutingRules
} from './SmartRoutingRules';
import type {
  CompiledServiceRuleBucket,
  CompiledServiceRulePlan,
  ResolvedOutboundTags,
  ServiceGroupsDocument,
  ServiceOutboundAssignment,
  SmartRoutingSelection
} from './SmartRoutingRules';

/**
 * sing-box `ip_is_private`, spelled out for mini-box: the same set as SmartRoutingRules.isPrivateIp and
 * as the private rule of the mini-box backend. mini-box unmaps IPv4-mapped IPv6 before matching.
 */
export const MINI_PRIVATE_CIDRS: Array<string> = [
  '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '127.0.0.0/8', '169.254.0.0/16', '224.0.0.0/4',
  '0.0.0.0/32', 'fc00::/7', 'fe80::/10', 'ff00::/8', '::1/128', '::/128'
];

export type MiniRouteAction = 'direct' | 'proxy';

/** A local rule-set file the host expands in place of a rule (MiniRoutingPlan.cn_domains_file / cn_ip_file). */
export type MiniRuleSet = 'cn_domains' | 'cn_ip';

/**
 * One ordered rule, in the JSON shape of mini-box `policy.Rule` (action, domains, suffixes, cidrs). The
 * first rule that matches a request's name or address decides it. A rule with `rule_set` has no patterns
 * of its own.
 */
export interface MiniRouteRule {
  action: MiniRouteAction;
  /** Another node's exit for a proxy rule (MiniRoutingCompileResult.exits); absent for the primary node. */
  outbound?: string;
  domains?: Array<string>;
  suffixes?: Array<string>;
  cidrs?: Array<string>;
  rule_set?: MiniRuleSet;
}

export interface MiniRoutingPlan {
  policy: RoutingFallbackPolicy;
  /** What a request no rule matches gets. */
  fallback: MiniRouteAction;
  rules: Array<MiniRouteRule>;
  /** '' when the built-in domestic list is inlined instead. */
  cn_domains_file: string;
  cn_ip_file: string;
  /** Refuse a nameless QUIC flow only its address would send direct (mini-box BlockUnnamedDirectQUIC). */
  block_unnamed_direct_quic: boolean;
}

/**
 * Why mini-box cannot run a selection: a Clash group owns the proxy, other nodes would be needed, a service
 * is pinned to another node, or a name or address range cannot be expressed by mini-box's rules.
 */
export type MiniRoutingRefusal = 'clash_groups' | 'extra_nodes' | 'designated_node' | 'invalid_domain' | 'invalid_cidr';

export interface MiniRoutingInput {
  selection: SmartRoutingSelection;
  serviceGroups: ServiceGroupsDocument;
  primaryProfileId: string;
  bypassPrivateCidrs: boolean;
  cnDomainsPath: string;
  cnIpPath: string;
  hasExtraNodes: boolean;
  usesClashGroups: boolean;
  /**
   * The other nodes this session has that mini-box can run (ProfileConfigManager.planMiniBoxRun checks them).
   * A service assigned to one of them leaves through it; to any other node, the plan is refused. Absent: no
   * other node may be used (hasExtraNodes then refuses, as before several exits were supported).
   */
  exitProfileIds?: Array<string>;
  /** Derived from the TUN allow-list by ProfileConfigManager, not stored with user rules. */
  simpleSmartScope?: boolean;
}

/** One other node a plan's rules name, under mini-box's own exit tag (x1, x2, ... in order of first use). */
export interface MiniRoutingExit {
  tag: string;
  profileId: string;
}

export interface MiniRoutingCompileResult {
  /** null whenever refusals is not empty: nothing is approximated. */
  plan: MiniRoutingPlan | null;
  refusals: Array<MiniRoutingRefusal>;
  /** Patterns mini-box cannot express, for the prompt. They are never dropped silently. */
  rejectedPatterns: Array<string>;
  /** The other nodes the plan's rules use, in order of first use; empty when every service is on the primary. */
  exits?: Array<MiniRoutingExit>;
}

/**
 * Compiles a smart-routing selection into mini-box rules. Pure: no I/O, no clock, inputs are not modified.
 * Not wired into any entry yet; buildMiniBoxConfig still refuses smart routing.
 */
export class MiniBoxRoutingCompiler {
  /**
   * The rules come in exactly the order buildSingBoxConfig gives sing-box: user direct exceptions (exact,
   * then suffix), user proxy exceptions (exact, then suffix), private addresses, LAN names, services through
   * the primary node (names, then addresses), domestic names, domestic addresses; then the policy's
   * fallback. DNS needs no rules of its own: mini-box resolves a name through the resolver of the route its
   * name rules choose, which is the split sing-box's DNS rules make. For overseas_proxy the host also turns on
   * the engine's domestic re-query (Config.RequeryDomesticAnswers): an unlisted name whose remote answer is a
   * domestic address is asked again through the direct resolver, as sing-box's evaluate / respond rules do.
   */
  public static compile(input: MiniRoutingInput): MiniRoutingCompileResult {
    const refusals: Array<MiniRoutingRefusal> = [];
    const rejected: Array<string> = [];
    const refuse = (code: MiniRoutingRefusal): void => {
      if (refusals.indexOf(code) < 0) {
        refusals.push(code);
      }
    };
    if (input.usesClashGroups) {
      refuse('clash_groups');
    }
    const exitIds: Array<string> | undefined = input.exitProfileIds;
    if (input.hasExtraNodes && exitIds === undefined) {
      refuse('extra_nodes');
    }
    const sel: SmartRoutingSelection = input.selection;
    const primary: string = input.primaryProfileId.trim();
    const assignments: Array<ServiceOutboundAssignment> = sel.serviceOutboundAssignments !== undefined
      ? sel.serviceOutboundAssignments.slice()
      : [];
    for (let i = 0; i < assignments.length; i++) {
      const pid: string = typeof assignments[i].profileId === 'string' ? assignments[i].profileId.trim() : '';
      // A service on another node needs that node among this session's runnable exits: never moved to the
      // primary node, never direct.
      if (pid.length > 0 && pid !== primary && (exitIds === undefined || exitIds.indexOf(pid) < 0)) {
        refuse('designated_node');
      }
    }
    // mini-box's own exit tags: the App's sing-box tags may hold characters mini-box's tags do not allow.
    const tagOf: Map<string, string> = new Map<string, string>();
    const profileOf: Map<string, string> = new Map<string, string>();
    const exitTag = (profileId: string): string => {
      const known: string | undefined = tagOf.get(profileId);
      if (known !== undefined) {
        return known;
      }
      const tag: string = `x${tagOf.size + 1}`;
      tagOf.set(profileId, tag);
      profileOf.set(tag, profileId);
      return tag;
    };

    const names = (raw: Array<string>, suffix: boolean): Array<string> => {
      const out: Array<string> = [];
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < raw.length; i++) {
        const name: string = MiniBoxRoutingCompiler.miniName(raw[i], suffix);
        if (name.length === 0) {
          rejected.push(raw[i]);
          refuse('invalid_domain');
        } else if (!seen.has(name)) {
          seen.add(name);
          out.push(name);
        }
      }
      return out;
    };
    const ranges = (raw: Array<string>): Array<string> => {
      const out: Array<string> = [];
      const seen: Set<string> = new Set<string>();
      for (let i = 0; i < raw.length; i++) {
        const prefix: string = MiniBoxRoutingCompiler.miniPrefix(raw[i]);
        if (prefix.length === 0) {
          rejected.push(raw[i]);
          refuse('invalid_cidr');
        } else if (!seen.has(prefix)) {
          seen.add(prefix);
          out.push(prefix);
        }
      }
      return out;
    };
    const rules: Array<MiniRouteRule> = [];
    const add = (action: MiniRouteAction, domains: Array<string>, suffixes: Array<string>, cidrs: Array<string>,
      outbound: string = ''): void => {
      if (domains.length === 0 && suffixes.length === 0 && cidrs.length === 0) {
        return;
      }
      const rule: MiniRouteRule = { action: action };
      if (outbound.length > 0) {
        rule.outbound = outbound;
      }
      if (domains.length > 0) {
        rule.domains = domains;
      }
      if (suffixes.length > 0) {
        rule.suffixes = suffixes;
      }
      if (cidrs.length > 0) {
        rule.cidrs = cidrs;
      }
      rules.push(rule);
    };

    // 1-2. User exceptions, exact before suffix, the most specific first.
    const directExact: Array<string> = sel.userDirectExactDomains !== undefined ? sel.userDirectExactDomains : [];
    const proxyExact: Array<string> = sel.userProxyExactDomains !== undefined ? sel.userProxyExactDomains : [];
    add('direct', names(SmartRoutingRules.sortDomainsBySpecificity(directExact), false), [], []);
    add('direct', [], names(SmartRoutingRules.sortDomainsBySpecificity(sel.userDirectDomains), true), []);
    add('proxy', names(SmartRoutingRules.sortDomainsBySpecificity(proxyExact), false), [], []);
    add('proxy', [], names(SmartRoutingRules.sortDomainsBySpecificity(sel.userProxyDomains), true), []);

    // 3. Private addresses and LAN names.
    if (input.bypassPrivateCidrs) {
      add('direct', [], [], MINI_PRIVATE_CIDRS.slice());
    }
    add('direct', [], names(BUILTIN_LAN_DOMAIN_SUFFIXES.slice(), true), []);

    // 4. Services: through the primary node, or through the other node a service is assigned to, as
    //    buildSingBoxConfig gives sing-box the same plan. A service pinned to a node this session cannot run
    //    is refused above; the plan skips it, as sing-box's would without that node.
    const plan: CompiledServiceRulePlan = SmartRoutingRules.compileServiceRulePlan(
      input.serviceGroups,
      sel.enabledServiceIds,
      assignments,
      primary,
      (profileId: string): ResolvedOutboundTags | null => {
        const pid: string = profileId.trim();
        if (pid.length === 0 || pid === primary || exitIds === undefined || exitIds.indexOf(pid) < 0) {
          return null;
        }
        const tag: string = exitTag(pid);
        return { outboundTag: tag, dnsServerTag: tag };
      }
    );
    if (plan.hasNonPrimaryOutbound && tagOf.size === 0) {
      refuse('designated_node');
    }
    if (tagOf.size === 0) {
      // Every service on the primary node: one name rule and one address rule, as before.
      const serviceDomains: Array<string> = [];
      const serviceSuffixes: Array<string> = [];
      for (let i = 0; i < plan.domainRules.length; i++) {
        if (plan.domainRules[i].kind === 'domain') {
          serviceDomains.push(plan.domainRules[i].pattern);
        } else {
          serviceSuffixes.push(plan.domainRules[i].pattern);
        }
      }
      const serviceCidrs: Array<string> = [];
      for (let i = 0; i < plan.ipRules.length; i++) {
        serviceCidrs.push(plan.ipRules[i].pattern);
      }
      add('proxy', names(serviceDomains, false), names(serviceSuffixes, true), []);
      add('proxy', [], [], ranges(serviceCidrs));
    } else {
      // Several exits: one rule per bucket in sing-box's order, so a name two services share is decided the
      // same way in both cores.
      const exitOfTag = (outboundTag: string): string => profileOf.has(outboundTag) ? outboundTag : '';
      for (let i = 0; i < plan.domainBuckets.length; i++) {
        const bucket: CompiledServiceRuleBucket = plan.domainBuckets[i];
        const exact: boolean = bucket.kind === 'domain';
        add('proxy', exact ? names(bucket.patterns, false) : [], exact ? [] : names(bucket.patterns, true), [],
          exitOfTag(bucket.outboundTag));
      }
      for (let i = 0; i < plan.ipBuckets.length; i++) {
        const bucket: CompiledServiceRuleBucket = plan.ipBuckets[i];
        add('proxy', [], [], ranges(bucket.patterns), exitOfTag(bucket.outboundTag));
      }
    }

    // 5. Domestic names and addresses, unless everything goes through the node.
    let cnDomainsFile: string = '';
    let cnIpFile: string = '';
    if (sel.routingPolicy !== 'global_proxy') {
      cnDomainsFile = input.cnDomainsPath.trim();
      cnIpFile = input.cnIpPath.trim();
      if (cnDomainsFile.length > 0) {
        rules.push({ action: 'direct', rule_set: 'cn_domains' });
      } else {
        add('direct', [], names(FALLBACK_CORE_CN_SUFFIXES.slice(), true), []);
      }
      // A matched proxy name bypasses mini-box's domestic DNS re-query.
      if (input.simpleSmartScope === true && sel.routingPolicy === 'overseas_proxy') {
        add('proxy', [], names(SmartRoutingRules.simpleSmartDomainSuffixes(), true), []);
      }
      if (cnIpFile.length > 0) {
        rules.push({ action: 'direct', rule_set: 'cn_ip' });
      } else {
        add('direct', [], [], ranges(FALLBACK_CORE_CN_CIDRS.slice()));
      }
    }

    if (refusals.length > 0) {
      return { plan: null, refusals: refusals, rejectedPatterns: rejected };
    }
    // The exits the rules really use, in order: a node whose services brought no pattern is not carried.
    const exits: Array<MiniRoutingExit> = [];
    for (let i = 0; i < rules.length; i++) {
      const tag: string = rules[i].outbound ?? '';
      const pid: string | undefined = profileOf.get(tag);
      if (tag.length > 0 && pid !== undefined && !exits.some((e: MiniRoutingExit): boolean => e.tag === tag)) {
        exits.push({ tag: tag, profileId: pid });
      }
    }
    // 6. The fallback: only "designated services only" sends unmatched requests direct.
    const designatedOnly: boolean = sel.routingPolicy === 'designated_only';
    const result: MiniRoutingCompileResult = {
      plan: {
        policy: sel.routingPolicy,
        fallback: designatedOnly ? 'direct' : 'proxy',
        rules: rules,
        cn_domains_file: cnDomainsFile,
        cn_ip_file: cnIpFile,
        block_unnamed_direct_quic: designatedOnly
      },
      refusals: [],
      rejectedPatterns: []
    };
    if (exits.length > 0) {
      result.exits = exits;
    }
    return result;
  }

  /**
   * The name as mini-box's policy accepts it, or '' (mirrors `domain` in core/mini-box/policy): one leading
   * dot dropped for a suffix and one trailing dot for both; ASCII letters, digits and hyphens; labels of 1
   * to 63 bytes without a leading or trailing hyphen; at most 253 bytes; not all digits.
   */
  public static miniName(raw: string, suffix: boolean): string {
    let s: string = raw.trim();
    if (suffix && s.startsWith('.')) {
      s = s.substring(1);
    }
    if (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.length === 0 || s.length > 253) {
      return '';
    }
    const labels: Array<string> = s.split('.');
    let numeric: boolean = true;
    for (let i = 0; i < labels.length; i++) {
      const label: string = labels[i];
      if (label.length === 0 || label.length > 63 || label.startsWith('-') || label.endsWith('-') ||
        !/^[0-9A-Za-z-]+$/.test(label)) {
        return '';
      }
      if (!/^[0-9]+$/.test(label)) {
        numeric = false;
      }
    }
    return numeric ? '' : s.toLowerCase();
  }

  /**
   * The masked prefix mini-box's policy accepts for raw (a prefix or a bare address, which becomes /32 or
   * /128), or ''. Masking keeps the set of matched addresses, as sing-box does when it reads a prefix.
   */
  public static miniPrefix(raw: string): string {
    const s: string = raw.trim().toLowerCase();
    const slash: number = s.indexOf('/');
    const addr: string = slash < 0 ? s : s.substring(0, slash);
    if (addr.length === 0 || addr.indexOf('%') >= 0) {
      return '';
    }
    const v4: number | null = SmartRoutingRules.parseIpv4ToUint32(addr);
    if (v4 !== null) {
      const bits: number = MiniBoxRoutingCompiler.prefixBits(s, slash, 32);
      if (bits < 0) {
        return '';
      }
      const mask: number = bits === 0 ? 0 : (0xffffffff << (32 - bits)) >>> 0;
      const net: number = (v4 & mask) >>> 0;
      return `${net >>> 24}.${(net >>> 16) & 255}.${(net >>> 8) & 255}.${net & 255}/${bits}`;
    }
    if (addr.indexOf(':') < 0) {
      return '';
    }
    const words: Array<number> | null = SmartRoutingRules.expandIpv6ToWords(addr);
    if (words === null) {
      return '';
    }
    const bits: number = MiniBoxRoutingCompiler.prefixBits(s, slash, 128);
    if (bits < 0) {
      return '';
    }
    const masked: Array<number> = [];
    for (let i = 0; i < 8; i++) {
      const keep: number = Math.min(Math.max(bits - 16 * i, 0), 16);
      const mask: number = keep === 0 ? 0 : (0xffff << (16 - keep)) & 0xffff;
      masked.push(words[i] & mask);
    }
    return `${MiniBoxRoutingCompiler.formatIpv6(masked)}/${bits}`;
  }

  private static prefixBits(s: string, slash: number, max: number): number {
    if (slash < 0) {
      return max;
    }
    const raw: string = s.substring(slash + 1);
    if (!/^(0|[1-9][0-9]{0,2})$/.test(raw)) {
      return -1;
    }
    const bits: number = Number(raw);
    return bits <= max ? bits : -1;
  }

  /** RFC 5952 text: lower-case hex, the longest run of two or more zero groups (the first on a tie) as "::". */
  private static formatIpv6(words: Array<number>): string {
    let bestStart: number = -1;
    let bestLen: number = 0;
    let i: number = 0;
    while (i < 8) {
      if (words[i] !== 0) {
        i++;
        continue;
      }
      let j: number = i;
      while (j < 8 && words[j] === 0) {
        j++;
      }
      if (j - i >= 2 && j - i > bestLen) {
        bestStart = i;
        bestLen = j - i;
      }
      i = j;
    }
    const hex: Array<string> = [];
    for (let k = 0; k < 8; k++) {
      hex.push(words[k].toString(16));
    }
    if (bestStart < 0) {
      return hex.join(':');
    }
    return `${hex.slice(0, bestStart).join(':')}::${hex.slice(bestStart + bestLen).join(':')}`;
  }
}
