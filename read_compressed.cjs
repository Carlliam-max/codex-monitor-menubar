const { createReadStream } = require("node:fs");
const { createInterface } = require("node:readline");
const { createZstdDecompress } = require("node:zlib");

async function lastUsage(path) {
    const source = createReadStream(path);
    const decoded = createZstdDecompress();
    source.on("error", error => decoded.destroy(error));
    source.pipe(decoded);
    try {
        let usage = null;
        for await (const line of createInterface({ input: decoded, crlfDelay: Infinity })) {
            if (!line.includes('"token_count"')) continue;
            try {
                const row = JSON.parse(line);
                if (row.type === "event_msg" && row.payload?.type === "token_count" &&
                    row.payload.info && typeof row.payload.info === "object") {
                    usage = row.payload.info;
                }
            } catch (error) {
                if (!(error instanceof SyntaxError)) throw error;
            }
        }
        return usage;
    } finally {
        source.destroy();
        decoded.destroy();
    }
}

async function main() {
    const result = {};
    for (const path of process.argv.slice(2)) {
        try {
            result[path] = await lastUsage(path);
        } catch {
            // A missing or incomplete archive should not hide other sessions.
        }
    }
    process.stdout.write(JSON.stringify(result));
}

main().catch(() => { process.exitCode = 1; });
