// The whole app in Node, for tests: the page (all of it but what it draws), its stores, the controller, the shared files and
// the VPN extension are the real ones. The page and the VPN have modules, timers and events of their own, as two processes
// have them, and each can be frozen or ended alone. Made up: the clock, the system's kits, and the Go core, which knows only
// its nodes, what it is told and what it reports. Nothing here reads a phone or a network.
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { setImmediate as drain } from 'node:timers/promises';

export const SELF = 'org.example.linkflow';
export const MINUTE = 60_000;
export const HOUR = 60 * MINUTE;
const noop = () => {};
const PROCESSES = ['ui', 'vpn'];
const GLOBALS = ['Date', 'setTimeout', 'clearTimeout', 'setInterval', 'clearInterval', 'AppStorage', 'canIUse'];

let phone = null; // the one of the test at hand: the modules are loaded once and ask it for everything
let loaded = null;

/** Loads the modules of both processes from a source tree, once. */
export async function loadApp(root) {
  const ets = path.join(root, 'app', 'entry', 'src', 'main', 'ets');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-whole-app-'));
  globalThis.linkflowPhone = {};
  const code = {};
  for (const owner of PROCESSES) {
    globalThis.linkflowPhone[owner] = facade(owner);
    code[owner] = await loadProcess(ets, path.join(dir, owner), owner);
  }
  loaded = { code, rawfile: path.join(root, 'app', 'entry', 'src', 'main', 'resources', 'rawfile') };
  return {
    code,
    unload() {
      fs.rmSync(dir, { recursive: true, force: true });
      delete globalThis.linkflowPhone;
    }
  };
}

async function loadProcess(ets, dir, owner) {
  const kits = new Map();
  const done = new Set();
  const write = (rel, js) => {
    const file = path.join(dir, `${rel}.mjs`);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, js);
  };
  const add = (rel, text) => {
    let js = text.replace(/^import\s+type\s+[\s\S]*?from\s+['"][^'"]+['"];?/gm, '');
    js = js.replace(/^import\s+([\s\S]*?)\s+from\s+['"]([^'"]+)['"];?/gm, (_all, names, spec) => {
      const wanted = (names.startsWith('{') ? names.slice(1, -1).split(',') : ['default']).map((n) => n.trim()).filter(Boolean);
      if (spec.startsWith('.')) {
        const next = path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec));
        if (/^ui\/(?!ThemeTokens)/.test(next)) {
          return wanted.map((n) => `const ${n} = () => '';`).join(' '); // what the page only draws
        }
        if (!done.has(next)) {
          done.add(next);
          add(next, fs.readFileSync(path.join(ets, `${next}.ets`), 'utf8'));
        }
        return `import ${names} from '${spec}.mjs';`;
      }
      const kit = spec.replace(/\W/g, '_');
      kits.set(kit, new Set([...(kits.get(kit) ?? []), ...wanted]));
      return `import ${names} from '${path.posix.relative(path.posix.dirname(rel), '.') || '.'}/${kit}.mjs';`;
    });
    write(rel, `const { ${GLOBALS.join(', ')} } = globalThis.linkflowPhone.${owner};\n` + stripTypeScriptTypes(js, { mode: 'transform' }));
  };
  if (owner === 'ui') {
    add('pages/Index', pageOf(fs.readFileSync(path.join(ets, 'pages', 'Index.ets'), 'utf8')));
  } else {
    add('vpn/LinkFlowVpnExtensionAbility', fs.readFileSync(path.join(ets, 'vpn', 'LinkFlowVpnExtensionAbility.ets'), 'utf8'));
  }
  const all = [...fs.globSync('**/*.mjs', { cwd: dir })].map((f) => f.split(path.sep).join('/'));
  for (const [kit, names] of kits) {
    write(kit, [...names].map((n) => (n === 'default'
      ? `export default globalThis.linkflowPhone.${owner}.native;` : `export const ${n} = globalThis.linkflowPhone.${owner}.${n};`)).join('\n'));
  }
  // Every class and value by its name; the page as Page and the extension as VpnProcess.
  const found = {};
  for (const file of all) {
    for (const [name, value] of Object.entries(await import(pathToFileURL(path.join(dir, file)).href))) {
      found[name === 'default' ? { 'pages/Index.mjs': 'Page', 'vpn/LinkFlowVpnExtensionAbility.mjs': 'VpnProcess' }[file] ?? file : name] ??= value;
    }
  }
  return found;
}

/** The page as a class: everything of LinkFlowClient except build() and the builders. */
function pageOf(source) {
  const start = source.indexOf('struct LinkFlowClient {');
  const end = source.indexOf('\n}\n', start);
  assert.ok(start > 0 && end > start, 'LinkFlowClient');
  const body = source.slice(start, end + 3)
    .replace('struct LinkFlowClient {', 'export default class Page {')
    .replace(/^  @Builder\n[\s\S]*?^  }\n/gm, '')
    .replace(/^  build\(\) \{[\s\S]*?^  }\n/m, '')
    .replace(/^  (?:@\w+(?:\([^)]*\))?\s+)+/gm, '  ');
  return source.slice(0, start).replace(/@Component\n$/, '') + body;
}

// What the modules of a process hold on to. It hands everything to the phone of the test at hand.
function facade(owner) {
  const kits = {
    Date: class extends Date {
      constructor(...given) { super(...(given.length > 0 ? given : [phone.now + phone.clockOff])); }
      static now() { return phone.now + phone.clockOff; }
    },
    setTimeout: (run, delay) => phone.schedule(owner, run, delay),
    clearTimeout: (id) => { phone.jobs.delete(id); },
    setInterval: (run, delay) => phone.schedule(owner, run, delay, true),
    clearInterval: (id) => { phone.jobs.delete(id); },
    canIUse: () => false,
    UIAbility: class {}, VpnExtensionAbility: class {}
  };
  return new Proxy(kits, {
    get: (made, kit) => (made[kit] ??= new Proxy({}, {
      get(_none, key) {
        const known = phone.kits[owner][kit];
        if (known === undefined || !(key in known)) {
          phone.unknown.add(`${owner}: ${String(kit)}.${String(key)}`);
          return undefined;
        }
        return known[key];
      }
    }))
  });
}

/** The Go core, as far as its nodes go. How it decides is tested in Go. */
export class Core {
  said = [];     // what it was told of its nodes, in order
  starts = [];   // the documents it was started with
  running = false;
  ended = false;  // by itself. The core keeps the number of that session, unlike after a stop
  exited = null;  // whom it tells then
  sessions = 0;
  memory = null; // stays when a core with the same document takes the place of another
  first = '';
  allowed = null;
  refuses = () => false; // documents checkConfig does not accept

  static nodesOf(document) {
    const d = JSON.parse(document);
    if (d.linkflow_core === 'mini-box') {
      return d.backups !== undefined ? [d.tag, ...d.backups.map((b) => b.tag)] : [];
    }
    return d.outbounds.find((o) => o.type === 'failover')?.outbounds ?? [];
  }

  /** Which of the two cores runs a document. */
  static kindOf(document) { return JSON.parse(document).linkflow_core ?? 'sing-box'; }

  start(document) {
    const nodes = Core.nodesOf(document);
    this.starts.push(document);
    this.running = true;
    this.ended = false;
    this.sessions += 1;
    if (nodes.length === 0) {
      this.memory = null;
    } else if (this.memory === null || this.memory.document !== document) {
      this.memory = { document, nodes, node: Math.max(nodes.indexOf(this.first), 0), changes: 0, trials: 0, allowed: this.allowed };
    }
  }

  /** The core of the running VPN ends by itself. */
  /** `cause` as the core names it: 'eof' if the system has taken its tunnel away. */
  end(cause = undefined) {
    assert.ok(this.running);
    this.running = false;
    this.ended = true;
    this.cause = cause;
    const { exited, sessions } = this;
    phone.post('vpn', () => exited?.(sessions));
  }

  tell(text) {
    this.said.push(text);
    const list = text.slice('NODES|'.length);
    if (list === '*') {
      Object.assign(this, { memory: null, first: '', allowed: null });
    } else if (list.startsWith('=')) {
      this.first = list.slice(1);
    } else {
      this.allowed = list.split(',').filter(Boolean);
      if (this.memory !== null) {
        this.memory.allowed = this.allowed;
      }
    }
  }

  mayUse(node) {
    const m = this.memory;
    return m !== null && m.nodes[m.node] !== node && m.nodes.includes(node) && (m.allowed === null || m.allowed.includes(node));
  }

  /** Requests have failed, and a backup has shown that it works: the core goes on with it. */
  goOnWith(node, reason = 'connection') {
    assert.ok(this.running && this.mayUse(node), `the core may not go on with ${node}`);
    const m = this.memory;
    Object.assign(m, { from: m.nodes[m.node], node: m.nodes.indexOf(node), reason, atMs: phone.now, changes: m.changes + 1, trials: m.trials + 1 });
  }

  report() {
    const m = this.memory;
    return !this.running || m === null ? undefined : {
      node: m.nodes[m.node], from: m.from, reason: m.reason, atMs: m.atMs, changes: m.changes, trials: m.trials, alarms: 0, nobody: 0,
      backups: m.nodes.filter((n) => this.mayUse(n)).length, nodes: m.nodes
    };
  }
}

const NET = { WIFI: 100, VPN: 200 };
const TASK_TYPES = { 1: 'transfer', 9: 'computing' }; // the numbers of the system's own types

export class Phone {
  constructor({ start = Date.parse('2026-12-23T15:00:00+08:00') } = {}) {
    assert.equal(phone, null, 'one phone at a time');
    phone = this;
    this.now = start;
    this.clockOff = 0;    // how far somebody has set the clock since. Timers do not care
    this.jobs = new Map();
    this.nextId = 0;
    this.frozen = new Set();
    this.waiting = { ui: [], vpn: [] };
    this.posted = 0;
    this.unknown = new Set();
    this.core = new Core();
    this.bytes = 4000;    // that have passed in each direction
    this.screenOn = true;
    this.dir = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-phone-'));
    for (const d of ['files', 'cache']) {
      fs.mkdirSync(path.join(this.dir, d));
    }
    this.secrets = new Map();
    this.storage = new Map([['linkflowSystemLanguageTag', 'zh-Hans-CN']]);
    this.watchers = new Set();
    this.subscribers = new Set();
    this.networks = new Set(); // who listens to them
    this.wifi = true;
    this.vpn = null;      // the extension while it runs
    this.tunnel = null;   // the system's VPN
    this.vpnStarts = [];
    this.vpnStarted = false; // by a start, not only by a connection
    this.startId = 0;
    this.links = new Map();  // connections to the ability of the VPN that the system knows
    this.linksAsked = [];    // when the page's process asked for one, and with what
    this.authorize = noop;   // what the user says in the system's dialog about the VPN, once somebody listens
    this.refusesLink = () => 0; // a code for a connection the system refuses
    this.uiRank = 300;       // of the page's process in the background. Others have measured 300 to 380
    this.requests = [];   // what the app asked of the network
    this.answer = () => { throw Object.assign(new Error('no network here'), { code: 2300006 }); };
    this.notices = [];
    this.page = null;
    this.front = false;         // the app, as the system sees it
    this.grants = new Set();    // types of long-running task the system grants: 'computing', 'transfer'
    this.task = null;           // the one that runs
    this.tasksAsked = [];       // when the page asked for one, of which type, and whether it was in front
    this.tasksEnded = [];       // by the app itself
    this.taskListeners = new Set();
    this.progress = [];         // what the page wrote on the notice of a transfer
    this.dialed = [];           // TCP connections of LinkFlow's own, and which process made each
    this.talk = null;           // what the other end of one says to what it is sent, a list if it comes in parts; null: nothing
    this.work = { ui: 0, vpn: 0 }; // turns of each process, and what it did with files
    this.lives = {};            // how often each process has ended
    this.kits = Object.fromEntries(PROCESSES.map((p) => [p, this.makeKits(p)]));
    loaded.code.ui.PrivacyConsent.setAccepted(this.context, true);
  }

  discard() {
    PROCESSES.forEach((p) => this.kill(p));
    fs.rmSync(this.dir, { recursive: true, force: true });
    phone = null;
  }

  get context() {
    return {
      filesDir: path.join(this.dir, 'files'), cacheDir: path.join(this.dir, 'cache'),
      abilityInfo: { bundleName: SELF }, extensionAbilityInfo: { bundleName: SELF },
      resourceManager: { getRawFileContentSync: (name) => new Uint8Array(fs.readFileSync(path.join(loaded.rawfile, name))) }
    };
  }

  /** What the page's own ability can do besides. */
  get uiContext() {
    return {
      ...this.context,
      connectServiceExtensionAbility: (want, options) => this.connectVpn(want, options),
      disconnectServiceExtensionAbility: async (id) => { this.disconnectVpn(id); }
    };
  }

  // ---- Time and the two processes. ----

  schedule(owner, run, delay = 0, repeat = false) {
    const id = ++this.nextId;
    this.jobs.set(id, { owner, run, due: this.now + Math.max(delay, 1), every: repeat ? Math.max(delay, 1) : 0 });
    return id;
  }

  /** Has a process do something in a turn of its own, or later if it is frozen. */
  post(owner, run) {
    if (this.frozen.has(owner)) {
      this.waiting[owner].push(run);
      return;
    }
    this.posted += 1;
    const life = this.lives[owner];
    setImmediate(() => {
      this.posted -= 1;
      if (life === this.lives[owner]) {
        this.work[owner] += 1;
        run();
      }
    });
  }

  async settle() {
    for (let quiet = 0, n = 0; quiet < 12; n++) {
      assert.ok(n < 20_000 && !(this.asked?.times > 200), 'work without end');
      await drain();
      quiet = this.posted > 0 ? 0 : quiet + 1;
    }
  }

  async advance(ms) {
    await this.settle(); // what has been posted happens now, not when the time is over
    const until = this.now + ms;
    for (let n = 0; ; n++) {
      assert.ok(n < 20_000, 'timers without end');
      let next = null;
      for (const [id, job] of this.jobs) {
        if (!this.frozen.has(job.owner) && (next === null || job.due < next.job.due)) {
          next = { id, job };
        }
      }
      if (next === null || next.job.due > until) {
        break;
      }
      this.now = Math.max(this.now, next.job.due);
      if (next.job.every > 0) {
        next.job.due = this.now + next.job.every;
      } else {
        this.jobs.delete(next.id);
      }
      if (next.job.owner in this.work) {
        this.work[next.job.owner] += 1;
      }
      next.job.run();
      await this.settle();
    }
    this.now = until;
    await this.settle();
  }

  freeze(owner) {
    this.frozen.add(owner);
  }

  /** What a process has asked to be woken for. */
  jobsOf(owner) {
    return [...this.jobs.values()].filter((job) => job.owner === owner);
  }

  async thaw(owner) {
    this.frozen.delete(owner);
    this.waiting[owner].splice(0).forEach((run) => this.post(owner, run));
    await this.settle();
  }

  /** The system ends a process: nothing of it runs again. */
  kill(owner) {
    this.lives[owner] = (this.lives[owner] ?? 0) + 1;
    this.frozen.delete(owner);
    this.waiting[owner] = [];
    for (const [id, job] of this.jobs) {
      if (job.owner === owner) {
        this.jobs.delete(id);
      }
    }
    for (const set of [this.watchers, this.subscribers, this.networks, this.taskListeners]) {
      set.forEach((s) => { if (s.owner === owner) set.delete(s); });
    }
    if (owner === 'ui') {
      this.page = null;
      this.front = false;
      this.task = null; // it goes with the process that holds it
      [...this.links.keys()].forEach((id) => this.disconnectVpn(id));
    } else {
      this.cutLinks();
      this.vpnStarted = false;
      loaded.code.vpn.VpnProcess.liveInstance = null; // the next process knows nothing of this one
      this.vpn = null;
      this.tunnel = null;
      this.core.running = false;
      this.core.memory = null;
      Object.assign(this.core, { first: '', allowed: null });
    }
  }

  // ---- What the user does. ----

  async open() {
    this.front = true;
    if (this.frozen.has('ui')) {
      await this.thaw('ui');
    }
    if (this.page === null) {
      const page = new loaded.code.ui.Page();
      page.getUIContext = () => ({ getHostContext: () => this.uiContext });
      this.page = page;
      page.lifecycle.visible = true;
      page.aboutToAppear();
    } else {
      this.page.lifecycle.show();
    }
    if (this.task?.suspended) {
      this.task.suspended = false;
      this.tellTask('continuousTaskActive', { id: this.task.id });
    }
    await this.settle();
    return this.page;
  }

  async hide() {
    this.page.lifecycle.hide();
    await this.settle();
    this.front = false; // what the page asks for while it is being hidden still counts
  }

  async screen(on) {
    this.screenOn = on;
    this.announce(on ? 'usual.event.SCREEN_ON' : 'usual.event.SCREEN_OFF', {});
    await this.settle();
  }

  /** The phone is locked with the app open; after a while the system freezes the page. */
  async lock() {
    await this.screen(false);
    await this.hide();
    await this.advance(MINUTE);
    this.rest();
  }

  /** It freezes a page in the background that holds no long-running task. */
  rest() {
    if (!this.front && this.page !== null && (this.task === null || this.task.suspended)) {
      this.freeze('ui');
    }
  }

  async unlock() {
    await this.screen(true);
    await this.thaw('ui');
    await this.open();
  }

  /** The only network goes away, or is back. */
  async network(on) {
    this.wifi = on;
    this.networks.forEach((n) => this.post(n.owner, () => { if (this.networks.has(n)) n.on[on ? 'netAvailable' : 'netLost']?.({ netId: NET.WIFI }); }));
    await this.settle();
  }

  announce(event, data) {
    for (const s of this.subscribers) {
      if (s.info.events.includes(event) && s.callback !== undefined) {
        this.post(s.owner, () => { if (this.subscribers.has(s)) s.callback(undefined, { event, ...data }); });
      }
    }
  }

  // ---- The system, as a process sees it. ----

  makeKits(owner) {
    const later = (run) => this.post(owner, run);
    const seen = (file) => {
      for (const w of this.watchers) {
        if (w.running && w.dir === path.dirname(file)) {
          this.post(w.owner, () => { if (w.running) w.listener({ fileName: path.basename(file), event: 0x80 }); });
        }
      }
    };
    const fdOf = (f) => (typeof f === 'number' ? f : f.fd);
    const counted = (calls) => Object.fromEntries(Object.entries(calls).map(([name, call]) => [name,
      typeof call === 'function' ? (...given) => { this.work[owner] += 1; return call(...given); } : call]));
    const MODE = { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 64, TRUNC: 512, APPEND: 1024 };
    const fileIo = counted({
      OpenMode: MODE,
      accessSync: (p) => fs.existsSync(p),
      mkdirSync: (p, all) => fs.mkdirSync(p, { recursive: all === true }),
      listFileSync: (p) => fs.readdirSync(p),
      openSync(p, mode = 0) {
        const fd = fs.openSync(p, (mode & 3) | (mode & MODE.CREATE ? fs.constants.O_CREAT : 0) |
          (mode & MODE.TRUNC ? fs.constants.O_TRUNC : 0) | (mode & MODE.APPEND ? fs.constants.O_APPEND : 0));
        return { fd, path: p, tryLock: noop, lock: noop, unlock: noop };
      },
      writeSync: (fd, data) => fs.writeSync(fdOf(fd), data),
      readSync: (fd, buffer, o = {}) => fs.readSync(fdOf(fd), new Uint8Array(buffer), 0, o.length ?? buffer.byteLength, o.offset ?? null),
      fsyncSync: noop,
      closeSync: (f) => fs.closeSync(fdOf(f)),
      statSync: (p) => (typeof p === 'number' ? fs.fstatSync(p) : fs.statSync(p)),
      readTextSync: (p) => fs.readFileSync(p, 'utf8'),
      renameSync(a, b) { fs.renameSync(a, b); seen(b); },
      unlinkSync(p) { fs.unlinkSync(p); seen(p); },
      createWatcher: (dir, _events, listener) => {
        const w = { owner, dir, listener, running: false };
        this.watchers.add(w);
        return { start: () => { w.running = true; }, stop: () => { w.running = false; this.watchers.delete(w); } };
      }
    });
    const bearersOf = (id) => (id === NET.VPN ? [4] : [1]);
    const capabilities = (h) => ({ bearerTypes: bearersOf(h.netId), networkCap: [12, 15, 16], linkUpBandwidthKbps: 0, linkDownBandwidthKbps: 0 });
    const connection = {
      NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_BLUETOOTH: 2, BEARER_ETHERNET: 3, BEARER_VPN: 4 },
      NetCap: { NET_CAPABILITY_INTERNET: 12, NET_CAPABILITY_NOT_VPN: 15, NET_CAPABILITY_VALIDATED: 16 },
      getDefaultNetSync: () => ({ netId: this.wifi ? NET.WIFI : 0 }),
      getAllNetsSync: () => [...(this.wifi ? [{ netId: NET.WIFI }] : []), ...(this.tunnel !== null ? [{ netId: NET.VPN }] : [])],
      getAllNets: async () => {
        this.asked = this.asked?.at === this.now ? { at: this.now, times: this.asked.times + 1 } : { at: this.now, times: 1 };
        if (this.asked.times > 200) {
          await new Promise(noop); // whoever asks so often at the same moment would never let go: settle() tells
        }
        return connection.getAllNetsSync();
      },
      getNetCapabilitiesSync: capabilities,
      getNetCapabilities: async (h) => capabilities(h),
      getConnectionPropertiesSync: (h) => ({ interfaceName: h.netId === NET.VPN ? 'vpn-tun' : 'wlan0', domains: '', mtu: 1500, linkAddresses: [], routes: [], dnses: [] }),
      createNetConnection: () => {
        const n = { owner, on: {} };
        return {
          register: (done) => { this.networks.add(n); later(() => { done(undefined); if (this.wifi) n.on.netAvailable?.({ netId: NET.WIFI }); }); },
          unregister: (done) => { this.networks.delete(n); later(() => done?.(undefined)); },
          on: (type, run) => { n.on[type] = run; }
        };
      }
    };
    const vpnExtension = {
      createVpnObserver: () => ({
        onAuthorizationResult: (told) => { this.authorize = (granted) => this.post(owner, () => told(granted)); },
        offAuthorizationResult: () => { this.authorize = noop; }
      }),
      startVpnExtensionAbility: async (want) => { this.vpnStarts.push(this.now); this.want = want; this.startVpn(want); await this.starting?.(); },
      stopVpnExtensionAbility: async () => { this.stopVpn(); },
      createVpnConnection: () => ({
        protectProcessNet: async () => {},
        create: async (config) => {
          this.tunnels = (this.tunnels ?? 0) + 1;
          this.tunnel = { config, fd: 40 + this.tunnels };
          return this.tunnel.fd;
        },
        destroy: async () => { this.tunnel = null; }
      })
    };
    const commonEventManager = {
      Support: {
        COMMON_EVENT_SCREEN_ON: 'usual.event.SCREEN_ON', COMMON_EVENT_SCREEN_OFF: 'usual.event.SCREEN_OFF',
        COMMON_EVENT_POWER_SAVE_MODE_CHANGED: 'usual.event.POWER_SAVE_MODE_CHANGED',
        COMMON_EVENT_THERMAL_LEVEL_CHANGED: 'usual.event.THERMAL_LEVEL_CHANGED'
      },
      createSubscriber: async (info, done) => { // the page waits for the promise, the VPN is called back
        const made = { owner, info };
        if (done !== undefined) {
          later(() => done(undefined, made));
        }
        return made;
      },
      subscribe: (s, callback) => { s.callback = callback; this.subscribers.add(s); },
      unsubscribe: (s, done) => { this.subscribers.delete(s); done?.({ code: 0 }); },
      publish: (event, data, done) => { this.announce(event, data); later(() => done?.({ code: 0 })); }
    };
    const native = {
      probeCoreLibrary: () => JSON.stringify({ ok: true, loaded: true, version: '1.14.9 [mini-box/1]', status: { coreLinked: true } }),
      probePhysicalNet: () => JSON.stringify(this.wifi ? { ok: true, netId: NET.WIFI, bearer: 'WIFI', validated: true } : { ok: false, netId: 0, bearer: 'NONE', validated: false }),
      checkConfig: (json) => JSON.stringify(this.core.refuses(json) ? { valid: false, errors: ['refused'] } : { valid: true }),
      startCore: (fd, json) => { this.core.start(json); return JSON.stringify({ ok: true, loaded: true, running: true, sessionId: this.core.sessions, tunFd: fd }); },
      stopCore: () => { Object.assign(this.core, { running: false, ended: false }); return JSON.stringify({ ok: true, loaded: true, running: false }); },
      notifyNetworkChange: (text) => { if (text.startsWith('NODES|')) this.core.tell(text); return JSON.stringify({ ok: true }); },
      requestMemoryRelief: () => true,
      getCoreStatus: () => JSON.stringify({ sessionId: this.core.sessions }),
      updatePowerMode: (mode) => { this.powerMode = mode.split(':')[0]; return JSON.stringify({ ok: true }); },
      getCoreMetrics: () => JSON.stringify(this.metrics()),
      setCoreExitListener: (listener) => { this.core.exited = listener; return true; }
    };
    return {
      native, fileIo, connection, vpnExtension, commonEventManager,
      hilog: { info: noop, warn: noop, error: noop, debug: noop },
      AppStorage: { get: (k) => this.storage.get(k), set: (k, v) => this.storage.set(k, v), setOrCreate: (k, v) => { this.storage.set(k, v); } },
      power: { isActive: () => this.screenOn, getPowerMode: () => 600, DevicePowerMode: { MODE_NORMAL: 600, MODE_POWER_SAVE: 601, MODE_PERFORMANCE: 602, MODE_EXTREME_POWER_SAVE: 603 } },
      thermal: {
        getLevel: () => 0, registerThermalLevelCallback: noop, unregisterThermalLevelCallback: noop,
        ThermalLevel: { COOL: 0, NORMAL: 1, WARM: 2, HOT: 3, OVERHEATED: 4, WARNING: 5, EMERGENCY: 6, ESCAPE: 7 }
      },
      batteryInfo: { batterySOC: 80, batteryTemperature: 300, chargingStatus: 0 },
      deviceInfo: { osFullName: 'test', sdkApiVersion: 26 },
      bundleManager: {
        BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 }, canOpenLink: () => false,
        getBundleInfoForSelfSync: () => ({ name: SELF, versionName: '1.0.0', versionCode: 1 }), getBundleInfoForSelf: async () => ({ name: SELF, versionName: '1.0.0', versionCode: 1 })
      },
      notificationManager: {
        ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 0, NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW: 5 },
        SlotType: { SERVICE_INFORMATION: 2, LIVE_VIEW: 4 }, isNotificationEnabled: async () => true,
        publish: async (n) => { (n.notificationSlotType === 4 ? this.writeProgress(n) : this.notices.push(n)); }, cancel: async () => {}
      },
      ...(owner === 'ui' ? { backgroundTaskManager: this.makeTasks() } : {}),
      socket: { constructTCPSocketInstance: () => this.makeSocket(owner) },
      wantAgent: { getWantAgent: async () => ({}), OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 3 } },
      util: {
        TextEncoder: { create: () => ({ encodeInto: (s) => new TextEncoder().encode(s) }) },
        TextDecoder: { create: () => ({ decodeToString: (b) => Buffer.from(b).toString('utf8') }) },
        generateRandomUUID: () => randomUUID()
      },
      cryptoFramework: {
        createMd: () => {
          const h = createHash('sha256');
          return { updateSync: (b) => { h.update(b.data); }, digestSync: () => ({ data: new Uint8Array(h.digest()) }) };
        }
      },
      asset: {
        Tag: { ALIAS: 1, SECRET: 2, ACCESSIBILITY: 3, CONFLICT_RESOLUTION: 4, RETURN_TYPE: 5 }, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 },
        ConflictResolution: { OVERWRITE: 0 }, ReturnType: { ALL: 0, ATTRIBUTES: 1 },
        addSync: (m) => { this.secrets.set(Buffer.from(m.get(1)).toString(), m.get(2)); },
        querySync: (m) => {
          const secret = this.secrets.get(Buffer.from(m.get(1)).toString());
          return secret === undefined ? [] : [new Map([[2, secret]])];
        },
        removeSync: (m) => { this.secrets.delete(Buffer.from(m.get(1)).toString()); }
      },
      http: {
        RequestMethod: { GET: 'GET', HEAD: 'HEAD', POST: 'POST' }, HttpDataType: { STRING: 0 },
        createHttp: () => ({ request: async (url) => { this.requests.push(url); return this.answer(url); }, destroy: noop })
      },
      i18n: { System: { getSystemLanguage: () => 'zh-Hans-CN' } },
      liveViewManager: { isLiveViewEnabled: async () => false },
      rpc: { RemoteObject: class { constructor(descriptor) { this.descriptor = descriptor; } } },
      AbilityConstant: { MemoryLevel: { MEMORY_LEVEL_MODERATE: 0, MEMORY_LEVEL_LOW: 1, MEMORY_LEVEL_CRITICAL: 2, MEMORY_LEVEL_BACKGROUND_MODERATE: 3, MEMORY_LEVEL_BACKGROUND_LOW: 4, MEMORY_LEVEL_BACKGROUND_CRITICAL: 5 } },
      ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_DARK: 0, COLOR_MODE_LIGHT: 1 } }
    };
  }

  // ---- Long-running tasks, as the reference of @kit.BackgroundTasksKit has them. Only the page's ability can ask for one. ----

  makeTasks() {
    return {
      BackgroundTaskMode: { MODE_DATA_TRANSFER: 1, MODE_TASK_KEEPING: 9 },
      ContinuousTaskCancelReason: { USER_CANCEL: 1, SYSTEM_CANCEL: 2 },
      BackgroundTaskSubmode: { SUBMODE_NORMAL_NOTIFICATION: 2, SUBMODE_LIVE_VIEW_NOTIFICATION: 3 },
      ContinuousTaskRequest: class {},
      startBackgroundRunning: async (context, request) => this.startTask(context, request),
      stopBackgroundRunning: async (_context, id) => this.stopTask(id),
      on: (type, told) => { this.taskListeners.add({ owner: 'ui', type, told }); },
      off: (type, told) => { this.taskListeners.forEach((l) => { if (l.type === type && (told === undefined || l.told === told)) this.taskListeners.delete(l); }); }
    };
  }

  startTask(context, request) {
    const [number, ...more] = request.backgroundTaskModes;
    const type = TASK_TYPES[number];
    assert.equal(more.length, 0, 'one type for one task');
    assert.deepEqual(request.backgroundTaskSubmodes, [type === 'transfer' ? 3 : 2], 'type and subtype belong together');
    assert.equal(typeof context.connectServiceExtensionAbility, 'function', 'the context of the page\'s ability');
    assert.ok(request.wantAgent, 'where a tap on the notice leads');
    this.tasksAsked.push({ at: this.now, type, front: this.front });
    if (!this.front || !this.grants.has(type) || this.task !== null) {
      throw Object.assign(new Error('Continuous task verification failed.'), { code: 9800005 });
    }
    const id = this.tasksAsked.length;
    const task = { id, type, notice: 7000 + id, since: this.now, written: this.now, suspended: false };
    this.task = task;
    if (type === 'transfer') { // the system ends one whose notice says nothing new for ten minutes
      const look = () => {
        if (this.task === task) {
          this.now - task.written > 10 * MINUTE ? this.cancelTask(2, 12) : this.schedule('system', look, MINUTE);
        }
      };
      this.schedule('system', look, MINUTE);
    }
    return { slotType: type === 'transfer' ? 4 : 2, contentType: type === 'transfer' ? 5 : 0, notificationId: task.notice, continuousTaskId: id };
  }

  stopTask(id) {
    if (this.task?.id !== id) {
      throw Object.assign(new Error('Continuous task verification failed.'), { code: 9800005 });
    }
    this.tasksEnded.push({ at: this.now, type: this.task.type });
    this.task = null;
    this.schedule('system', () => this.rest(), 2000);
  }

  writeProgress(notice) {
    if (this.task?.type !== 'transfer' || notice.id !== this.task.notice) {
      this.unknown.add('a notice of a transfer without one');
      throw Object.assign(new Error('Notification verification failed'), { code: 1600007 });
    }
    assert.equal(notice.content.notificationContentType, 5);
    assert.equal(notice.content.systemLiveView.typeCode, 8);
    assert.equal(notice.template.name, 'downloadTemplate');
    this.task.written = this.now;
    this.progress.push({ at: this.now, ...notice.template.data, text: notice.content.systemLiveView.text });
  }

  tellTask(type, info) {
    this.taskListeners.forEach((l) => { if (l.type === type) this.post(l.owner, () => l.told(info)); });
  }

  /** The user removes its notice (reason 1), or the system ends it (reason 2). */
  async endTask(reason = 1, detailedReason = 3) {
    this.cancelTask(reason, detailedReason);
    await this.settle();
  }

  cancelTask(reason, detailedReason) {
    const { id } = this.task;
    this.task = null;
    this.tellTask('continuousTaskCancel', { reason, id, detailedReason });
    this.post('ui', () => this.rest());
  }

  /** The system finds that it does not do what its type is for. */
  async suspendTask(suspendReason = 4) {
    this.task.suspended = true;
    this.tellTask('continuousTaskSuspend', { continuousTaskId: this.task.id, suspendState: true, suspendReason });
    await this.settle();
    this.rest();
  }

  makeSocket(owner) {
    const on = {};
    const line = { by: owner, at: this.now, to: '', up: 0, down: 0, closed: false };
    const later = (run) => this.post(owner, () => { if (!line.closed) run(); });
    return {
      on: (type, told) => { on[type] = told; },
      off: (type) => { delete on[type]; },
      connect: async ({ address }) => {
        line.to = `${address.address}:${address.port}`;
        this.dialed.push(line);
        if (!this.wifi) {
          throw Object.assign(new Error('Network unreachable'), { code: 2301101 });
        }
      },
      send: async ({ data }) => {
        line.up += data.byteLength;
        for (const part of [this.talk?.(Buffer.from(data), line) ?? []].flat()) {
          if (part.event !== undefined) { // 'error' or 'close', instead of an answer
            later(() => on[part.event]?.(part));
            continue;
          }
          line.down += part.length;
          later(() => on.message?.({ message: new Uint8Array(part).buffer, remoteInfo: {} }));
        }
      },
      close: async () => { line.closed = true; line.took = this.now - line.at; }
    };
  }

  metrics() {
    const c = this.core;
    return {
      ok: true, sessionId: c.running || c.ended ? c.sessions : 0, running: c.running, ready: c.running, tunChannelAlive: c.running, sampledAtMs: this.now,
      openFdCount: 40, processRssBytes: 60e6, heapAllocBytes: 4e6, activeConnections: 1, rxBytes: this.bytes, txBytes: this.bytes,
      tunRxBytes: this.bytes, tunTxBytes: this.bytes, tunRxPackets: this.bytes / 100, tunTxPackets: this.bytes / 100, effectivePowerMode: this.powerMode ?? 'balanced',
      oomScoreAdj: this.rankOf('vpn'),
      nodeFailover: c.report(),
      ...(c.ended && c.cause !== undefined ? { lastErrorCode: 'ERR_TUN_IO_EXITED', lastExitCause: c.cause } : {})
    };
  }

  // ---- The ability of the VPN, as the system's ability manager runs it (public source, ability_connect_manager.cpp). ----

  createVpn(want) {
    const ability = new loaded.code.vpn.VpnProcess();
    ability.context = this.context;
    this.vpn = ability;
    this.tellVpn(ability, () => ability.onCreate(want));
    return ability;
  }

  tellVpn(ability, run) {
    this.post('vpn', () => { if (this.vpn === ability) run(); });
  }

  /** A start creates the ability if there is none, and is then handed to it. */
  startVpn(want) {
    const ability = this.vpn ?? this.createVpn(want);
    const id = ++this.startId;
    this.vpnStarted = true;
    this.tellVpn(ability, () => ability.onRequest?.(want, id));
  }

  /** So does a connection. The first one asks the ability for its object, the next ones get the same. */
  connectVpn(want, options) {
    const id = this.linksAsked.length;
    this.linksAsked.push({ at: this.now, want });
    const code = this.refusesLink(id);
    if (code !== 0) {
      this.post('ui', () => options.onFailed(code));
      return id;
    }
    const link = { want, options, up: false };
    this.links.set(id, link);
    const ability = this.vpn ?? this.createVpn(want);
    const connected = (remote) => {
      if (this.links.get(id) === link) {
        link.up = true;
        this.post('ui', () => options.onConnect({}, remote));
      }
    };
    if (this.remote !== undefined) {
      connected(this.remote);
    } else {
      this.tellVpn(ability, () => {
        this.remote = ability.onConnect?.(want);
        assert.ok(this.remote !== undefined, 'the ability answers a connection with an object');
        connected(this.remote);
      });
    }
    return id;
  }

  /** With the last connection goes an ability that nobody ever started. */
  disconnectVpn(id) {
    const link = this.links.get(id);
    if (link === undefined) {
      throw Object.assign(new Error('no such connection'), { code: 16000011 });
    }
    this.links.delete(id);
    const ability = this.vpn;
    if (this.links.size === 0 && ability !== null) {
      this.remote = undefined;
      this.tellVpn(ability, () => ability.onDisconnect?.(link.want));
      if (!this.vpnStarted) {
        this.stopVpn();
      }
    }
  }

  cutLinks() {
    const cut = [...this.links.values()];
    this.links.clear();
    this.remote = undefined;
    cut.forEach((link) => this.post('ui', () => link.options.onDisconnect({})));
    return cut;
  }

  /**
   * How soon the system ends a process when memory runs short, the highest first (public source, resourceschedule_memmgr):
   * a page in front has 0. An extension has 500 as long as nobody is connected to it, and otherwise 100 more than the
   * process that is, which counts as 400 at most.
   */
  rankOf(owner) {
    if (owner === 'ui') {
      const behind = this.task !== null && !this.task.suspended ? 200 : this.uiRank; // others have measured 200 with a long-running task
      return this.page === null ? undefined : (this.page.uiVisible && this.screenOn ? 0 : behind);
    }
    if (this.vpn === null) {
      return undefined;
    }
    return [...this.links.values()].some((link) => link.up) ? Math.min(400, this.rankOf('ui')) + 100 : 500;
  }

  /** Memory runs short: the system ends so many processes, those of LinkFlow among others. At the same rank LinkFlow's go first. */
  async endForMemory(count, others) {
    const all = [...PROCESSES.map((p) => [p, this.rankOf(p)]), ...Object.entries(others)].filter(([, rank]) => rank > 0);
    const ended = all.sort((a, b) => b[1] - a[1]).slice(0, count).map(([name]) => name);
    ended.filter((name) => PROCESSES.includes(name)).forEach((name) => this.kill(name));
    await this.settle();
    return ended;
  }

  /** The system ends the process of the VPN and starts it again with the same request. */
  async restartVpn() {
    this.kill('vpn');
    this.startVpn(this.want);
    await this.settle();
  }

  /** A stop cuts the connections and ends the ability all the same. */
  stopVpn() {
    const ability = this.vpn;
    const cut = this.cutLinks();
    this.vpn = null;
    this.vpnStarted = false;
    if (ability !== null) {
      this.post('vpn', () => {
        if (cut.length > 0) {
          ability.onDisconnect?.(cut[0].want);
        }
        ability.onDestroy();
      });
    }
  }

  /** A file both processes share. */
  shared(name) {
    const file = path.join(this.dir, 'files', 'stage1_probe', name);
    return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : null;
  }
}
