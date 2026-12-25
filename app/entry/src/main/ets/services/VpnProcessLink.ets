import { Want, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import type { VpnProcessLinkReport, VpnProcessLinkState } from '../common/ProbeModels';
import { VPN_LINK_PARAM } from '../common/VpnEventProtocol';

// A system that says no, or cuts the connection again within a minute, is not asked forever.
const MAX_REFUSALS: number = 3;
const ASK_AGAIN_AFTER_MS: number = 10000;
const LASTED_MS: number = 60000;
// Connecting to a process that is gone would create it, so its last sign of life must be recent. The page in front asks the
// VPN process for one every 3 to 6 seconds.
const ALIVE_WITHIN_MS: number = 6000;

/**
 * A connection from LinkFlow's own process to its running VPN process.
 *
 * When memory runs short the system ends processes by rank, whatever their size. A VPN process nobody is connected to
 * ranks below every ordinary app in the background; with a connection it ranks right behind the process that holds it.
 *
 * Nothing is sent over the connection, and it has no timer and wakes nobody. It never brings a VPN back: it is asked for
 * only after the VPN process has shown that it lives, and the VPN process does not take it for a start. When this process
 * ends, the VPN goes on as before. A system that refuses changes nothing but the rank.
 */
export class VpnProcessLink {
  private readonly context: common.UIAbilityContext;
  private readonly bundleName: string;
  private readonly abilityName: string;
  private readonly note: (code: number, message: string) => void;
  private readonly onCut: () => void;
  private state: VpnProcessLinkState = 'none';
  private session: string = '';
  private connectionId: number = -1;
  // Callbacks of a connection that was given up carry an older number.
  private turn: number = 0;
  private heldAtMs: number = 0;
  // Only a sign of life after this moment counts.
  private notBeforeMs: number = 0;
  private refusals: number = 0;
  private losses: number = 0;
  private lastCode: number = 0;

  public constructor(
    context: common.UIAbilityContext,
    bundleName: string,
    abilityName: string,
    note: (code: number, message: string) => void,
    onCut: () => void = () => {}
  ) {
    this.context = context;
    this.bundleName = bundleName;
    this.abilityName = abilityName;
    this.note = note;
    this.onCut = onCut;
  }

  /** The VPN process of this session wrote something at aliveAtMs. */
  public hold(generation: number, requestId: string, aliveAtMs: number): void {
    const session: string = `${generation}|${requestId}`;
    if (session !== this.session) {
      this.release();
      this.session = session;
      this.refusals = 0;
      this.notBeforeMs = 0;
    }
    const now: number = Date.now();
    if (this.state === 'none' && this.refusals < MAX_REFUSALS && aliveAtMs > this.notBeforeMs &&
      aliveAtMs <= now && now - aliveAtMs <= ALIVE_WITHIN_MS) {
      this.ask();
    }
  }

  /** Before every stop and start, and when this page goes. */
  public release(): void {
    const id: number = this.connectionId;
    this.forget();
    this.disconnect(id);
  }

  public report(): VpnProcessLinkReport {
    return { state: this.state, refusals: this.refusals, losses: this.losses, lastCode: this.lastCode };
  }

  private ask(): void {
    const turn: number = ++this.turn;
    let id: number = -1;
    const options: common.ConnectOptions = {
      onConnect: (): void => {
        if (turn !== this.turn) {
          this.disconnect(id); // it came up after it was given up
          return;
        }
        this.state = 'held';
        this.heldAtMs = Date.now();
        this.note(0, '[ui] vpn_process_link held');
      },
      // Cut by the system, or the VPN process has ended. Which of the two shows in whether it writes anything after this.
      onDisconnect: (): void => {
        if (turn === this.turn) {
          this.cut();
        }
      },
      onFailed: (code: number): void => {
        if (turn === this.turn) {
          this.refused(code);
        }
      }
    };
    const parameters: Record<string, Object> = {};
    parameters[VPN_LINK_PARAM] = true;
    const want: Want = { bundleName: this.bundleName, abilityName: this.abilityName, parameters: parameters };
    this.state = 'asked';
    try {
      id = this.context.connectServiceExtensionAbility(want, options);
      if (id < 0) {
        this.refused(id);
      } else if (turn === this.turn) {
        this.connectionId = id;
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.refused(error.code ?? -1);
    }
  }

  private refused(code: number): void {
    this.forget();
    this.refusals += 1;
    this.lastCode = code;
    this.notBeforeMs = Date.now() + ASK_AGAIN_AFTER_MS;
    this.note(code, '[ui] vpn_process_link refused');
  }

  private cut(): void {
    const now: number = Date.now();
    const held: boolean = this.state === 'held';
    const lasted: boolean = held && now - this.heldAtMs >= LASTED_MS;
    this.forget();
    this.losses += held ? 1 : 0;
    this.refusals = lasted ? 0 : this.refusals + 1;
    this.notBeforeMs = lasted ? now : now + ASK_AGAIN_AFTER_MS;
    this.note(0, '[ui] vpn_process_link cut');
    this.onCut();
  }

  private forget(): void {
    this.turn += 1;
    this.connectionId = -1;
    this.state = 'none';
  }

  private disconnect(id: number): void {
    if (id < 0) {
      return;
    }
    try {
      this.context.disconnectServiceExtensionAbility(id).catch((_err: BusinessError) => {
        // The system has dropped it already.
      });
    } catch (_err) {
      // The same.
    }
  }
}
