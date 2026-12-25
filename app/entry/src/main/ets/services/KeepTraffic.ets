import { BusinessError } from '@kit.BasicServicesKit';
import { socket } from '@kit.NetworkKit';
import type { KeepTrafficReport } from '../common/ProbeModels';

// The user's numbers.
const EVERY_MS: number = 30 * 60 * 1000;
const WANTED_BYTES: number = 15 * 1024;
// The resolver LinkFlow asks for domestic names anyway (ProfileConfigManager).
const RESOLVER: string = '223.5.5.5';
const RESOLVER_PORT: number = 53;
const CONNECT_TIMEOUT_MS: number = 4000;
const TIMEOUT_MS: number = 10000;
// An answer has more than 1 KB. A resolver that says less is not asked for ever.
const MAX_QUESTIONS: number = 40;
// "What is the public key of the DNS root?", with its length before it, as every resolver that checks signatures asks. It
// says nothing about the user, and its answer is long. One at a time: the resolver drops questions that come together.
const QUESTION: Array<number> = [
  0, 28, 0, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1,
  0, 0, 48, 0, 1,
  0, 0, 41, 16, 0, 0, 0, 128, 0, 0, 0
];

interface Passed {
  /** In both directions, without the headers of the network. */
  bytes: number;
  /** The system's code if the connection failed, -1 if the answers stopped, 0 otherwise. */
  code: number;
}

/**
 * The traffic of 「后台保活」: 15 KB every half hour, as ordinary questions to a public resolver on one connection.
 *
 * The VPN process owns this timer independently of the UI task. Delivery depends on system scheduling and connectivity.
 */
export class KeepTraffic {
  private abort: (() => void) | null = null;
  private generation: number = 0;
  private readonly admitted: () => boolean;
  private readonly wanted: () => boolean;
  private readonly onMade: (report: KeepTrafficReport) => void;
  private timer: number = -1;
  private runs: number = 0;
  private failures: number = 0;
  private bytes: number = 0;
  private lastAtMs: number = 0;
  private lastCode: number = 0;

  public constructor(wanted: () => boolean, onMade: (report: KeepTrafficReport) => void, admitted: () => boolean) {
    this.admitted = admitted;
    this.wanted = wanted;
    this.onMade = onMade;
  }

  /** Called whenever wanted() may have changed. The first half hour begins when it says yes. */
  public follow(): void {
    const wanted: boolean = this.wanted();
    if (wanted && this.timer < 0) {
      this.timer = setTimeout(() => this.due(), EVERY_MS);
    } else if (!wanted) {
      if (this.timer >= 0) {
        clearTimeout(this.timer);
        this.timer = -1;
      }
      this.generation += 1;
      if (this.abort !== null) {
        this.abort();
      }
    }
  }

  public report(): KeepTrafficReport {
    return {
      runs: this.runs,
      failures: this.failures,
      bytes: this.bytes,
      lastAtMs: this.lastAtMs,
      lastCode: this.lastCode
    };
  }

  private due(): void {
    this.timer = -1;
    this.follow();
    if (this.timer >= 0 && this.abort === null && this.admitted()) {
      void this.make();
    }
  }

  private async make(): Promise<void> {
    const generation: number = this.generation;
    let made: Passed = { bytes: 0, code: -1 };
    try {
      made = await this.run();
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      made.code = error.code ?? -1;
    }
    if (generation !== this.generation) {
      return;
    }
    this.runs += 1;
    this.failures += made.code === 0 ? 0 : 1;
    this.bytes += made.bytes;
    this.lastAtMs = Date.now();
    this.lastCode = made.code;
    this.onMade(this.report());
  }

  private run(): Promise<Passed> {
    return new Promise<Passed>((resolve: (made: Passed) => void) => {
      const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
      const question: ArrayBuffer = new ArrayBuffer(QUESTION.length);
      new Uint8Array(question).set(QUESTION);
      let bytes: number = 0;
      let questions: number = 0;
      let expected: number = 0; // of the answer at hand; 0: its length is not known yet
      let received: number = 0;
      let first: number = 0;
      let finished: boolean = false;
      let timer: number = -1;

      const finish = (code: number): void => {
        if (finished) {
          return;
        }
        finished = true;
        this.abort = null;
        clearTimeout(timer);
        try {
          tcp.off('message');
          tcp.off('error');
          tcp.off('close');
        } catch (_err) {
          // A missing listener must not prevent close.
        }
        try {
          tcp.close().catch((_err: BusinessError) => {
            // It is closed already.
          });
        } catch (_err) {
          // The same.
        }
        resolve({ bytes: bytes, code: code });
      };
      this.abort = (): void => finish(-1);
      const fail = (err: BusinessError): void => finish(err.code ?? -1);
      const ask = (): void => {
        expected = 0;
        received = 0;
        questions += 1;
        try {
          tcp.send({ data: question }).then(() => {
            bytes += question.byteLength;
          }, fail);
        } catch (err) {
          fail(err as BusinessError);
        }
      };

      timer = setTimeout(() => finish(-1), TIMEOUT_MS);
      try {
        tcp.on('message', (told: socket.SocketMessageInfo): void => {
          if (finished) {
            return;
          }
          const part: Uint8Array = new Uint8Array(told.message);
          for (let i = 0; i < part.length && expected === 0; i++) {
            if (received + i === 0) {
              first = part[i];
            } else {
              expected = 2 + first * 256 + part[i];
            }
          }
          received += part.length;
          bytes += part.length;
          if (expected > 0 && received >= expected) {
            if (bytes >= WANTED_BYTES) {
              finish(0);
            } else if (questions >= MAX_QUESTIONS) {
              finish(-1);
            } else {
              ask();
            }
          }
        });
        tcp.on('error', fail);
        tcp.on('close', (): void => finish(-1));
        const address: socket.NetAddress = { address: RESOLVER, port: RESOLVER_PORT, family: 1 };
        const options: socket.TCPConnectOptions = { address: address, timeout: CONNECT_TIMEOUT_MS };
        tcp.connect(options).then(() => {
          if (!finished) {
            ask();
          }
        }, fail);
      } catch (err) {
        fail(err as BusinessError);
      }
    });
  }
}
