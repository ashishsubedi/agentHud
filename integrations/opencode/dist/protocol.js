export function encodeMessage(msg) {
    return JSON.stringify(msg) + '\n';
}
export function parseMessage(line) {
    try {
        const parsed = JSON.parse(line);
        if (parsed && typeof parsed === 'object' && parsed.version === 1 && typeof parsed.type === 'string') {
            return parsed;
        }
        return null;
    }
    catch {
        return null;
    }
}
