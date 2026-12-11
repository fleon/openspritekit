// The device as a game's diagnostics name it (`AndroidDevice`), in the
// environment the module starts with, as Android's `MainActivity` puts it
// there: `SKA_DEVICE_MODEL` the browser and its major version ("Chrome 143",
// "Safari 26.1"), `SKA_OS_NAME` the system it runs on ("macOS", "Android",
// "iOS") and `SKA_OS_VERSION` that system's version, bare as Android's is
// ("16", "15.1"), or empty where the browser doesn't say.
//
// User agents freeze the system's version (Chrome on Android always says
// "Android 10", Safari on iOS 26 "iPhone OS 18_6", desktop browsers an old
// macOS or Windows), so it's read where it's true: Chromium's client hints
// (`navigator.userAgentData`), and on iOS Safari's own version, which
// follows the system's.

/** What Chromium's client hints say of the system. */
export interface PlatformHints {
    platform: string;
    platformVersion: string;
}

/** How long the page waits for the client hints before starting without them. */
const HINTS_WAIT_MS = 500;

/** `NAME=value` pairs for the module's environment. */
export async function deviceEnvironment(agent: string = navigator.userAgent): Promise<string[]> {
    const os = system(agent, await platformHints());
    return [`SKA_DEVICE_MODEL=${browser(agent)}`, `SKA_OS_NAME=${os.name}`, `SKA_OS_VERSION=${os.version}`];
}

/** Chromium's high-entropy hints, or null in other browsers or when they're slow. */
async function platformHints(): Promise<PlatformHints | null> {
    const data = (navigator as Navigator & {
        userAgentData?: { getHighEntropyValues(hints: string[]): Promise<Partial<PlatformHints>> };
    }).userAgentData;
    if (!data) return null;
    try {
        const values = await Promise.race([
            data.getHighEntropyValues(["platformVersion"]),
            new Promise<null>((resolve) => setTimeout(() => resolve(null), HINTS_WAIT_MS)),
        ]);
        return values?.platform ? { platform: values.platform, platformVersion: values.platformVersion ?? "" } : null;
    } catch {
        return null;
    }
}

/** The browser and its major version, checked in order: Edge, Opera and
 * Samsung Internet name Chrome too, and every iOS browser names Safari. */
export function browser(agent: string): string {
    const named: [string, RegExp][] = [
        ["Edge", /Edg(?:e|A|iOS)?\/(\d+)/],
        ["Opera", /(?:OPR|OPT)\/(\d+)/],
        ["Samsung Internet", /SamsungBrowser\/(\d+)/],
        ["Firefox", /(?:Firefox|FxiOS)\/(\d+)/],
        ["Chrome", /(?:Chrome|CriOS)\/(\d+)/],
    ];
    for (const [name, pattern] of named) {
        const match = agent.match(pattern);
        if (match) return `${name} ${match[1]}`;
    }
    const safari = agent.match(/Version\/(\d+(?:\.\d+)?).*Safari\//);
    if (safari) return `Safari ${safari[1]}`;
    return "Browser";
}

/** The system's name and its version where it can be known. An iPad
 * asking for desktop sites says it's a Mac. */
export function system(agent: string, hints: PlatformHints | null = null): { name: string; version: string } {
    if (hints) {
        const name = ({ "Chrome OS": "ChromeOS", "Chromium OS": "ChromeOS" } as Record<string, string>)[hints.platform] ?? hints.platform;
        const [major = "", minor = ""] = hints.platformVersion.split(".");
        switch (name) {
            case "Android":
                return { name, version: major };
            case "macOS":
                return { name, version: minor && minor !== "0" ? `${major}.${minor}` : major };
            case "Windows":
                // Windows 11 reports 13 and up; 10 reports 1 to 10.
                return { name, version: Number(major) >= 13 ? "11" : Number(major) > 0 ? "10" : "" };
            default:
                return { name, version: "" };
        }
    }
    if (/iPhone|iPad|iPod/.test(agent)) {
        // Safari's own version follows the system's; other iOS browsers give none.
        const safari = /CriOS|FxiOS|EdgiOS|OPT\//.test(agent) ? null : agent.match(/Version\/(\d+(?:\.\d+)?)/);
        return { name: "iOS", version: safari?.[1] ?? "" };
    }
    if (/Android/.test(agent)) {
        // Firefox gives the true version; Chromium's reduced agent always says 10.
        const android = agent.match(/Android (\d+)/);
        return { name: "Android", version: android && !/Android 10; K\)/.test(agent) ? android[1] : "" };
    }
    if (/Windows/.test(agent)) return { name: "Windows", version: "" };
    if (/CrOS/.test(agent)) return { name: "ChromeOS", version: "" };
    if (/Mac OS X|Macintosh/.test(agent)) return { name: "macOS", version: "" };
    if (/Linux/.test(agent)) return { name: "Linux", version: "" };
    return { name: "", version: "" };
}
