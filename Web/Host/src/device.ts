// The device as a game's diagnostics name it (`AndroidDevice`), in the
// environment the module starts with, as Android's `MainActivity` puts it
// there: `SKA_DEVICE_MODEL` the browser and its major version ("Chrome 143",
// "Safari 26.1"), and `SKA_OS_VERSION` the system the browser says it runs
// on, with its version where the browser gives a true one ("Android 16",
// "iOS 26.1"; desktop browsers freeze theirs, so just "macOS" or "Windows").

/** `NAME=value` pairs for the module's environment. */
export function deviceEnvironment(agent: string = navigator.userAgent): string[] {
    return [`SKA_DEVICE_MODEL=${browser(agent)}`, `SKA_OS_VERSION=${system(agent)}`];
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

/** The system, with the version a phone's browser gives. An iPad asking for
 * desktop sites says it's a Mac. */
export function system(agent: string): string {
    const apple = agent.match(/(?:iPhone|iPad|iPod).* OS (\d+)(?:_(\d+))?/);
    if (apple) return `iOS ${apple[1]}${apple[2] ? `.${apple[2]}` : ""}`;
    const android = agent.match(/Android (\d+(?:\.\d+)?)/);
    if (android) return `Android ${android[1]}`;
    if (/Windows/.test(agent)) return "Windows";
    if (/CrOS/.test(agent)) return "ChromeOS";
    if (/Mac OS X|Macintosh/.test(agent)) return "macOS";
    if (/Linux/.test(agent)) return "Linux";
    return "";
}
