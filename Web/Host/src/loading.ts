// The loading screen: what the player sees from the moment the page opens
// until the game draws its first frame. It shows what's being fetched and
// how far along it is, then what's being prepared, and it fades out over
// the canvas once the game is drawing. If anything fails it says so in
// place, with a way to try again.

export interface LoadingOptions {
    /** The game's name, over the bar. */
    title?: string;
    /** An image over the title: the game's icon. */
    icon?: string;
    /** The screen's colours: its background, its text and the bar's fill. */
    background?: string;
    foreground?: string;
    accent?: string;
    /** The lines it shows; English unless the page gives its own. */
    text?: Partial<LoadingText>;
}

export interface LoadingText {
    downloading: string;
    preparing: string;
    starting: string;
    failed: string;
    retry: string;
    unsupported: string;
}

const englishText: LoadingText = {
    downloading: "Loading…",
    preparing: "Preparing…",
    starting: "Starting…",
    failed: "The game couldn't start.",
    retry: "Try again",
    unsupported: "This browser can't run the game: it needs WebGL 2 and WebAssembly.",
};

const style = `
.osk-loading {
    position: absolute; inset: 0; z-index: 1;
    display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 20px;
    padding: 24px; box-sizing: border-box;
    background: var(--osk-background); color: var(--osk-foreground);
    font: 500 16px/1.4 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
    transition: opacity 400ms ease-out;
    user-select: none; -webkit-user-select: none;
}
.osk-loading.osk-done { opacity: 0; pointer-events: none; }
.osk-loading img { width: 96px; height: 96px; border-radius: 22px; }
.osk-loading h1 { margin: 0; font-size: 24px; font-weight: 600; text-align: center; }
.osk-loading .osk-bar {
    width: min(320px, 80%); height: 6px; border-radius: 3px; overflow: hidden;
    background: color-mix(in srgb, var(--osk-foreground) 18%, transparent);
}
.osk-loading .osk-fill {
    height: 100%; width: 0; border-radius: 3px; background: var(--osk-accent);
    transition: width 120ms linear;
}
.osk-loading .osk-bar.osk-indeterminate .osk-fill {
    width: 30%; animation: osk-sweep 1.1s ease-in-out infinite;
}
@keyframes osk-sweep { from { transform: translateX(-100%); } to { transform: translateX(340%); } }
@media (prefers-reduced-motion: reduce) {
    .osk-loading .osk-bar.osk-indeterminate .osk-fill { animation: none; width: 100%; opacity: 0.5; }
    .osk-loading { transition: none; }
}
.osk-loading .osk-status { min-height: 1.4em; opacity: 0.75; font-variant-numeric: tabular-nums; text-align: center; }
.osk-loading .osk-error { max-width: 480px; text-align: center; }
.osk-loading .osk-error small { display: block; margin-top: 8px; opacity: 0.6; word-break: break-word; }
.osk-loading button {
    font: inherit; padding: 10px 22px; border-radius: 999px; border: none; cursor: pointer;
    background: var(--osk-accent); color: var(--osk-background);
}
`;

export class LoadingScreen {
    private readonly root: HTMLDivElement;
    private readonly bar: HTMLDivElement;
    private readonly fill: HTMLDivElement;
    private readonly status: HTMLDivElement;
    private readonly text: LoadingText;

    constructor(container: HTMLElement, options: LoadingOptions = {}) {
        this.text = { ...englishText, ...options.text };
        if (!document.getElementById("osk-loading-style")) {
            const element = document.createElement("style");
            element.id = "osk-loading-style";
            element.textContent = style;
            document.head.appendChild(element);
        }
        if (getComputedStyle(container).position === "static") container.style.position = "relative";

        this.root = document.createElement("div");
        this.root.className = "osk-loading";
        this.root.setAttribute("role", "progressbar");
        this.root.setAttribute("aria-valuemin", "0");
        this.root.setAttribute("aria-valuemax", "100");
        this.root.style.setProperty("--osk-background", options.background ?? "#0b0d14");
        this.root.style.setProperty("--osk-foreground", options.foreground ?? "#f2f3f7");
        this.root.style.setProperty("--osk-accent", options.accent ?? "#7aa2ff");
        if (options.icon) {
            const icon = document.createElement("img");
            icon.src = options.icon;
            icon.alt = "";
            this.root.appendChild(icon);
        }
        if (options.title) {
            const title = document.createElement("h1");
            title.textContent = options.title;
            this.root.appendChild(title);
            this.root.setAttribute("aria-label", options.title);
        }
        this.bar = document.createElement("div");
        this.bar.className = "osk-bar";
        this.fill = document.createElement("div");
        this.fill.className = "osk-fill";
        this.bar.appendChild(this.fill);
        this.status = document.createElement("div");
        this.status.className = "osk-status";
        this.status.setAttribute("aria-live", "polite");
        this.root.append(this.bar, this.status);
        container.appendChild(this.root);
        this.downloading(0, 0);
    }

    /** Bytes in so far, of `total` (0 when unknown). */
    downloading(loaded: number, total: number): void {
        if (total > 0) {
            const share = Math.min(1, loaded / total);
            this.setBar(share);
            this.status.textContent = `${this.text.downloading} ${formatBytes(loaded)} / ${formatBytes(total)}`;
        } else {
            this.setBar(null);
            this.status.textContent = loaded > 0 ? `${this.text.downloading} ${formatBytes(loaded)}` : this.text.downloading;
        }
    }

    /** Compiling the module: no measure of how far along. */
    preparing(): void {
        this.setBar(null);
        this.status.textContent = this.text.preparing;
    }

    /** The game's own start, up to its first frame. */
    starting(): void {
        this.setBar(1);
        this.status.textContent = this.text.starting;
    }

    /** The game is drawing: fade out and go. */
    done(): void {
        this.root.classList.add("osk-done");
        this.root.addEventListener("transitionend", () => this.root.remove(), { once: true });
        // No transition when motion is reduced, so no transitionend either.
        setTimeout(() => this.root.remove(), 600);
    }

    unsupported(): void {
        this.fail(this.text.unsupported, undefined, false);
    }

    /** Says the start failed, with the reason in small print and a retry. */
    fail(message: string = this.text.failed, detail?: string, retry = true): void {
        this.root.classList.remove("osk-done");
        this.bar.remove();
        this.status.remove();
        const error = document.createElement("div");
        error.className = "osk-error";
        error.setAttribute("role", "alert");
        error.textContent = message;
        if (detail) {
            const small = document.createElement("small");
            small.textContent = detail;
            error.appendChild(small);
        }
        this.root.appendChild(error);
        if (retry) {
            const button = document.createElement("button");
            button.textContent = this.text.retry;
            button.addEventListener("click", () => location.reload());
            this.root.appendChild(button);
        }
    }

    private setBar(share: number | null): void {
        if (share === null) {
            this.bar.classList.add("osk-indeterminate");
            this.fill.style.width = "";
            this.root.removeAttribute("aria-valuenow");
        } else {
            this.bar.classList.remove("osk-indeterminate");
            this.fill.style.width = `${(share * 100).toFixed(1)}%`;
            this.root.setAttribute("aria-valuenow", String(Math.round(share * 100)));
        }
    }
}

function formatBytes(bytes: number): string {
    if (bytes < 1024 * 1024) return `${Math.max(0, Math.round(bytes / 1024))} KB`;
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}
