// The module's requests (`URLSession`, from the runtime's `WASINetworking`)
// made by the page's `fetch`: started by `fetch_start`, answered through the
// module's `ska_web_fetch_done` once each settles. A server answers a page
// only if it allows the page's origin (CORS); one that doesn't reads to the
// game as a failed connection, as no network would.

import type { Memory } from "./memory.js";

export interface NetworkExports {
    ska_web_fetch_done(id: number, status: number, headers: number, headersLength: number, body: number, bodyLength: number, failure: number): void;
}

const enum Failure { None = 0, Network = 1, TimedOut = 2, Cancelled = 3 }

// The request's cache policy, as `URLSession` hands it over.
const cacheModes: RequestCache[] = ["default", "no-store", "force-cache", "only-if-cached"];

export class Network {
    private readonly requests = new Map<number, { controller: AbortController; timedOut: boolean }>();
    private readonly encoder = new TextEncoder();

    constructor(private readonly memory: Memory, private readonly module: () => NetworkExports | null) {}

    /**
     * Starts request `id`. `idle` is how long it may go without the
     * response or its next bytes, and `deadline` how long the whole transfer
     * may take, in milliseconds (0 for no limit): Apple's request and
     * resource timeouts. Either running out fails it as timed out.
     */
    start(id: number, url: string, method: string, headers: string, body: Uint8Array<ArrayBuffer>, idle: number, deadline: number, cache: number): void {
        const controller = new AbortController();
        const request = { controller, timedOut: false };
        this.requests.set(id, request);
        const timeOut = () => { request.timedOut = true; controller.abort(); };
        let idleTimer: ReturnType<typeof setTimeout> | undefined;
        const stillWaiting = () => {
            if (idle <= 0) return;
            if (idleTimer !== undefined) clearTimeout(idleTimer);
            idleTimer = setTimeout(timeOut, idle);
        };
        const deadlineTimer = deadline > 0 ? setTimeout(timeOut, deadline) : undefined;
        stillWaiting();
        let fields: Record<string, string> = {};
        try { fields = JSON.parse(headers) as Record<string, string>; } catch { /* none */ }
        const withBody = body.length > 0 && method !== "GET" && method !== "HEAD";
        fetch(url, { method, headers: fields, body: withBody ? body : undefined, signal: controller.signal, cache: cacheModes[cache] ?? "default" })
            .then(async (response) => {
                stillWaiting();
                const chunks: Uint8Array[] = [];
                let length = 0;
                const reader = response.body?.getReader();
                for (;;) {
                    if (!reader) break;
                    const { done, value } = await reader.read();
                    if (done) break;
                    stillWaiting();
                    chunks.push(value);
                    length += value.length;
                }
                const data = new Uint8Array(length);
                let at = 0;
                for (const chunk of chunks) {
                    data.set(chunk, at);
                    at += chunk.length;
                }
                const answered: Record<string, string> = {};
                response.headers.forEach((value, key) => { answered[key] = value; });
                this.answer(id, response.status, JSON.stringify(answered), data, Failure.None);
            })
            .catch(() => {
                this.answer(id, 0, "{}", new Uint8Array(0), request.timedOut ? Failure.TimedOut : controller.signal.aborted ? Failure.Cancelled : Failure.Network);
            })
            .finally(() => {
                if (idleTimer !== undefined) clearTimeout(idleTimer);
                if (deadlineTimer !== undefined) clearTimeout(deadlineTimer);
                this.requests.delete(id);
            });
    }

    cancel(id: number): void {
        this.requests.get(id)?.controller.abort();
    }

    private answer(id: number, status: number, headers: string, body: Uint8Array, failure: Failure): void {
        const module = this.module();
        if (!module) return;
        const headerBytes = this.encoder.encode(headers);
        const headerPointer = this.memory.allocBytes(headerBytes);
        const bodyPointer = this.memory.allocBytes(body);
        try {
            module.ska_web_fetch_done(id, status, headerPointer, headerBytes.length, bodyPointer, body.length, failure);
        } finally {
            this.memory.free(headerPointer);
            this.memory.free(bodyPointer);
        }
    }
}
