// Fetching the bundle's files with progress the loading screen can show.

export interface Download {
    url: string;
    /**
     * The file's size as it arrives (decompressed): the bundle's manifest
     * has it, since a compressed response's Content-Length is the
     * compressed size.
     */
    size: number;
}

/** Fetches each file whole, reporting the bytes in so far across all of them. */
export async function fetchAll(
    downloads: Download[],
    progress: (loaded: number, total: number) => void,
): Promise<Uint8Array<ArrayBuffer>[]> {
    const total = downloads.reduce((sum, download) => sum + download.size, 0);
    const loaded = downloads.map(() => 0);
    const report = () => progress(loaded.reduce((sum, value) => sum + value, 0), total);
    return Promise.all(downloads.map(async (download, index) => {
        const response = await fetch(download.url);
        if (!response.ok) throw new Error(`${download.url}: ${response.status} ${response.statusText}`);
        if (!response.body) {
            const bytes = new Uint8Array(await response.arrayBuffer());
            loaded[index] = bytes.length;
            report();
            return bytes;
        }
        const reader = response.body.getReader();
        const chunks: Uint8Array[] = [];
        let received = 0;
        for (;;) {
            const { done, value } = await reader.read();
            if (done) break;
            chunks.push(value);
            received += value.length;
            loaded[index] = Math.min(received, download.size || received);
            report();
        }
        const bytes = new Uint8Array(received);
        let at = 0;
        for (const chunk of chunks) {
            bytes.set(chunk, at);
            at += chunk.length;
        }
        loaded[index] = download.size || received;
        report();
        return bytes;
    }));
}
