/** Longest reply Siri reads out. The full reply is in the app. */
const SPOKEN_MAX_CHARS = 600;

/** Turn a markdown reply into short plain text for Siri to read: no formatting, links or code. */
export function toSpokenText(markdown: string, maxChars: number = SPOKEN_MAX_CHARS): string {
    const text = markdown
        .replace(/<think>[\s\S]*?(<\/think>|$)/g, ' ')
        .replace(/```[\s\S]*?(```|$)/g, ' ')
        .replace(/!\[[^\]]*\]\([^)]*\)/g, ' ')
        .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
        .replace(/https?:\/\/\S+/g, ' ')
        // Table separator rows, horizontal rules, then cell borders
        .replace(/^[ \t]*\|?[ \t:|-]*-{3,}[ \t:|-]*$/gm, '')
        .replace(/^[ \t]*\|(.*)\|[ \t]*$/gm, (_row, cells: string) => cells.split('|').map((cell) => cell.trim()).filter(Boolean).join(', '))
        .replace(/^[ \t]*(#{1,6}|>|[-*+])[ \t]+/gm, '')
        .replace(/(\*\*|__|~~|`)/g, '')
        .replace(/(^|[\s(])[*_](\S(?:[^*_\n]*\S)?)[*_](?=[\s).,;:!?]|$)/gm, '$1$2')
        // Lines become sentences, so list items are not run together
        .split('\n')
        .map((line) => line.trim())
        .filter(Boolean)
        .map((line) => (/[.!?:;,。！？]$/.test(line) ? line : `${line}.`))
        .join(' ')
        .replace(/\s+/g, ' ')
        .trim();
    if (text.length <= maxChars) return text;

    const cut = text.slice(0, maxChars);
    const sentenceEnd = Math.max(...['. ', '! ', '? ', '。', '！', '？'].map((end) => cut.lastIndexOf(end)));
    if (sentenceEnd > maxChars / 3) return cut.slice(0, sentenceEnd + 1);
    const wordEnd = cut.lastIndexOf(' ');
    return `${cut.slice(0, wordEnd > 0 ? wordEnd : maxChars)}…`;
}
