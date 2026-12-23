// The game's sound through Web Audio (`WebAudioBackend` in the module asks,
// through the game's worker): its own sounds and soundtrack, in whichever
// container it ships them (`.wav`, `.mp3`, `.m4a`, `.ogg`), decoded by the
// browser. The page keeps the pack's audio for it, as a
// worker has no Web Audio.
//
// A browser lets a page make sound only after the player's first touch or
// key: the context starts suspended and resumes on that gesture, and what
// was asked meanwhile (the soundtrack above all) starts then.

type ReadFile = (path: string) => Uint8Array | null;

interface Track {
    path: string;
    gain: GainNode;
    source: AudioBufferSourceNode | null;
    volume: number;
}

export class GameAudio {
    readonly context: AudioContext;
    private readonly output: GainNode;
    /** Every sound plays through it, for their level; the soundtrack doesn't. */
    private readonly sounds: GainNode;
    private readonly buffers = new Map<string, AudioBuffer>();
    private readonly decoding = new Map<string, Promise<AudioBuffer | null>>();
    private readonly voices = new Map<number, { source: AudioBufferSourceNode; gain: GainNode }>();
    private track: Track | null = null;
    private unlocked = false;
    private suspendedByGame = false;

    /** `decoded` hears each file's duration once it's decoded: the game asks for it. */
    constructor(private readonly readFile: ReadFile, private readonly decoded: (path: string, duration: number) => void = () => {}) {
        this.context = new AudioContext({ latencyHint: "interactive" });
        this.output = this.context.createGain();
        this.output.connect(this.context.destination);
        this.sounds = this.context.createGain();
        this.sounds.connect(this.output);
        const unlock = () => {
            this.unlocked = true;
            if (!this.suspendedByGame) void this.context.resume();
            if (this.context.state === "running") {
                for (const event of ["pointerdown", "keydown", "touchend"]) removeEventListener(event, unlock, true);
            }
        };
        for (const event of ["pointerdown", "keydown", "touchend"]) addEventListener(event, unlock, true);
    }

    /** Decodes a file ahead of its first play. */
    load(path: string): Promise<AudioBuffer | null> {
        const known = this.decoding.get(path);
        if (known) return known;
        const bytes = this.readFile(path);
        const decoded = bytes
            ? this.context.decodeAudioData(bytes.slice().buffer).then((buffer) => {
                console.log(`audio: ${path} decoded, ${buffer.duration.toFixed(2)} s`);
                this.buffers.set(path, buffer);
                this.decoded(path, buffer.duration);
                return buffer;
            }, (error: unknown) => {
                console.error(`audio: ${path} would not decode`, error);
                return null;
            })
            : Promise.resolve(null);
        if (!bytes) console.error(`audio: no ${path} in the game's files`);
        this.decoding.set(path, decoded);
        return decoded;
    }

    /**
     * Plays a sound now (if it's decoded), `pan` from -1 (left) to 1 (right);
     * a looping one on `voice`, the id the game stops it by.
     */
    play(path: string, rate: number, volume: number, pan: number, loop: boolean, voice: number): void {
        const buffer = this.buffers.get(path);
        if (!buffer) {
            void this.load(path);
            return;
        }
        const source = this.context.createBufferSource();
        source.buffer = buffer;
        source.playbackRate.value = rate > 0 ? rate : 1;
        source.loop = loop;
        const gain = this.context.createGain();
        gain.gain.value = volume;
        source.connect(gain);
        const last = pan ? gain.connect(new StereoPannerNode(this.context, { pan })) : gain;
        last.connect(this.sounds);
        source.start();
        if (!loop || !voice) {
            source.onended = () => last.disconnect();
            return;
        }
        this.voices.set(voice, { source, gain });
    }

    /** Turns every sound to `level` times its own volume, those playing too. */
    soundLevel(level: number): void {
        ramp(this.sounds.gain, level, this.context.currentTime, 0);
    }

    stop(voice: number, fade: number): void {
        const playing = this.voices.get(voice);
        if (!playing) return;
        this.voices.delete(voice);
        this.fadeOut(playing.gain, playing.source, fade);
    }

    /**
     * Crossfades to `path` (null fades the soundtrack out). The track plays
     * from its start once, then repeats frames `start` to `end`, counted at
     * the file's own sample rate. The track already playing keeps going.
     */
    music(path: string | null, start: number, end: number, volume: number, fade: number): void {
        const now = this.context.currentTime;
        if (path && this.track?.path === path) {
            if (this.track.volume !== volume) {
                this.track.volume = volume;
                ramp(this.track.gain.gain, volume, now, fade);
            }
            return;
        }
        if (this.track) {
            const old = this.track;
            this.track = null;
            this.fadeOut(old.gain, old.source, fade);
        }
        if (!path) return;
        const gain = this.context.createGain();
        gain.gain.value = 0;
        gain.connect(this.output);
        const track: Track = { path, gain, source: null, volume };
        this.track = track;
        void this.load(path).then((buffer) => {
            if (!buffer || this.track !== track) {
                gain.disconnect();
                return;
            }
            const rate = fileSampleRate(this.readFile(path)) ?? buffer.sampleRate;
            const source = this.context.createBufferSource();
            source.buffer = buffer;
            source.loop = true;
            source.loopStart = Math.min(start / rate, buffer.duration);
            // Past the file's end (a whole-track loop): the buffer's end.
            source.loopEnd = end / rate < buffer.duration ? end / rate : 0;
            source.connect(gain);
            source.start();
            track.source = source;
            ramp(gain.gain, track.volume, this.context.currentTime, fade);
        });
    }

    /** The game went away (1) or came back (0). */
    suspend(suspended: boolean): void {
        this.suspendedByGame = suspended;
        if (suspended) void this.context.suspend();
        else if (this.unlocked) void this.context.resume();
    }

    private fadeOut(gain: GainNode, source: AudioBufferSourceNode | null, fade: number): void {
        const now = this.context.currentTime;
        ramp(gain.gain, 0, now, fade);
        if (source) {
            source.stop(now + Math.max(fade, 0.01));
            source.onended = () => gain.disconnect();
        } else {
            gain.disconnect();
        }
    }
}

function ramp(parameter: AudioParam, value: number, now: number, fade: number): void {
    parameter.cancelScheduledValues(now);
    parameter.setValueAtTime(parameter.value, now);
    if (fade > 0) parameter.linearRampToValueAtTime(value, now + fade);
    else parameter.setValueAtTime(value, now);
}

/**
 * The sample rate a file was made at, which its loop points count in: an
 * MPEG-4 audio track's media timescale (`mdhd`), or a WAV's header. The
 * browser decodes to its own rate, so the decoded buffer can't say.
 */
function fileSampleRate(bytes: Uint8Array | null): number | null {
    if (!bytes || bytes.length < 12) return null;
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const tag = (at: number) => String.fromCharCode(bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]);
    if (tag(0) === "RIFF" && tag(8) === "WAVE") return bytes.length >= 28 ? view.getUint32(24, true) : null;
    // moov > trak > mdia > (mdhd, hdlr): the timescale of the track whose
    // handler is `soun`.
    const boxes = (from: number, to: number, visit: (type: string, body: number, end: number) => void) => {
        let at = from;
        while (at + 8 <= to) {
            let size = view.getUint32(at);
            let header = 8;
            if (size === 1 && at + 16 <= to) {
                size = Number(view.getBigUint64(at + 8));
                header = 16;
            } else if (size === 0) {
                size = to - at;
            }
            if (size < header || at + size > to) return;
            visit(tag(at + 4), at + header, at + size);
            at += size;
        }
    };
    let rate: number | null = null;
    boxes(0, bytes.length, (type, body, end) => {
        if (type !== "moov") return;
        boxes(body, end, (type, body, end) => {
            if (type !== "trak" || rate) return;
            boxes(body, end, (type, body, end) => {
                if (type !== "mdia") return;
                let timescale = 0;
                let sound = false;
                boxes(body, end, (type, body) => {
                    if (type === "mdhd") timescale = view.getUint32(body + (bytes[body] === 1 ? 20 : 12));
                    if (type === "hdlr") sound = tag(body + 8) === "soun";
                });
                if (sound && timescale > 0) rate = timescale;
            });
        });
    });
    return rate;
}
