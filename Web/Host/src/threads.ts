// A threaded build's threads (`wasm32-wasip1-threads`): each is a worker
// with its own instance of the module on the one shared memory, started by
// `wasi_thread_start`. wasi-libc's `pthread_create` asks for one through
// the `wasi` module's `thread-spawn` import, and needs its thread id back at
// once, while a worker takes a moment to start; so the game's worker starts
// a pool of them before the game runs, each waiting on shared memory for a
// thread to run, and a spawn (from any thread) hands an idle one its start
// argument and wakes it. A thread that returns leaves its worker idle again.

/** The pool's shared state: the next thread id, the page's canvas as the
 *  threads may ask for it, the next sound voice, then each worker's slot. */
const NEXT_ID = 0;
const CANVAS_WIDTH = 1;
const CANVAS_HEIGHT = 2;
const SCALE_THOUSANDTHS = 3;
const NEXT_VOICE = 4;
const SLOTS = 8;
const SLOT_SIZE = 4;

/** A slot's state: its worker starting, then waiting for a thread, handed one, running it. */
const IDLE = 1;
const CLAIMED = 2;
const RUNNING = 3;

const ERRNO_AGAIN = 6;

/** How many workers wait for threads: enough for the runtime's own (six for
 *  its queues, their timers, two for Swift's tasks, the shape masks) and a
 *  game's, more on a machine with more cores. */
const defaultSize = () => Math.min(Math.max((navigator.hardwareConcurrency || 4) + 6, 14), 20);

export class ThreadPool {
    readonly state: Int32Array;
    /** How many workers the pool has. */
    readonly size: number;

    /** A new pool's state, or the state of the pool another worker made. */
    constructor(state?: SharedArrayBuffer, private readonly log: (line: string) => void = (line) => console.error(line)) {
        this.state = new Int32Array(state ?? new SharedArrayBuffer((SLOTS + defaultSize() * SLOT_SIZE) * 4));
        this.size = (this.state.length - SLOTS) / SLOT_SIZE;
        if (!state) {
            Atomics.store(this.state, NEXT_ID, 1);
            Atomics.store(this.state, NEXT_VOICE, 1);
        }
    }

    get buffer(): SharedArrayBuffer { return this.state.buffer as SharedArrayBuffer; }

    /** `thread-spawn`: a new thread's id, or a negative errno when every worker is busy. */
    spawn(argument: number): number {
        for (let slot = 0; slot < this.size; slot++) {
            const at = SLOTS + slot * SLOT_SIZE;
            if (Atomics.compareExchange(this.state, at, IDLE, CLAIMED) !== IDLE) continue;
            const id = Atomics.add(this.state, NEXT_ID, 1);
            Atomics.store(this.state, at + 1, id);
            Atomics.store(this.state, at + 2, argument);
            Atomics.store(this.state, at + 0, RUNNING);
            Atomics.notify(this.state, at);
            return id;
        }
        this.log(`E threads: all ${this.size} of the pool's workers are running threads; a new one can't start`);
        return -ERRNO_AGAIN;
    }

    /** Runs slot `slot`'s threads for ever: called by its worker once its instance is ready. */
    serve(slot: number, start: (id: number, argument: number) => void): never {
        const at = SLOTS + slot * SLOT_SIZE;
        for (;;) {
            Atomics.store(this.state, at, IDLE);
            for (let seen = Atomics.load(this.state, at); seen !== RUNNING; seen = Atomics.load(this.state, at)) {
                Atomics.wait(this.state, at, seen);
            }
            start(Atomics.load(this.state, at + 1), Atomics.load(this.state, at + 2));
        }
    }

    /** The canvas's size in pixels and the display's scale, for a thread that asks. */
    setCanvas(width: number, height: number, scale: number): void {
        Atomics.store(this.state, CANVAS_WIDTH, width);
        Atomics.store(this.state, CANVAS_HEIGHT, height);
        Atomics.store(this.state, SCALE_THOUSANDTHS, Math.round(scale * 1000));
    }

    canvas(): { width: number; height: number; scale: number } {
        return {
            width: Atomics.load(this.state, CANVAS_WIDTH),
            height: Atomics.load(this.state, CANVAS_HEIGHT),
            scale: Atomics.load(this.state, SCALE_THOUSANDTHS) / 1000,
        };
    }

    /** A sound voice's id, unique across the threads. */
    voice(): number {
        return Atomics.add(this.state, NEXT_VOICE, 1);
    }
}
