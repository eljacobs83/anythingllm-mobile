import { toSpokenText } from '../speech';

describe('toSpokenText', () => {
    it('drops markdown formatting but keeps the words', () => {
        expect(toSpokenText('## Answer\nThe **capital** is *Paris*, see [the wiki](https://example.com/x).'))
            .toBe('Answer. The capital is Paris, see the wiki.');
    });

    it('reads list items as separate sentences', () => {
        expect(toSpokenText('Buy:\n- milk\n- eggs')).toBe('Buy: milk. eggs.');
    });

    it('reads table rows as cells and skips the separator', () => {
        expect(toSpokenText('| City | Temp |\n| --- | --- |\n| Oslo | 4 |')).toBe('City, Temp. Oslo, 4.');
    });

    it('leaves out code blocks, images, bare links and reasoning', () => {
        expect(toSpokenText('<think>hmm</think>Run this:\n```sh\nls\n```\n![x](y.png)\nhttps://example.com')).toBe('Run this:');
    });

    it('leaves arithmetic and identifiers alone', () => {
        expect(toSpokenText('2 * 3 * 4 is 24, stored in my_long_name.')).toBe('2 * 3 * 4 is 24, stored in my_long_name.');
    });

    it('cuts long replies at the end of a sentence, or else a word', () => {
        expect(toSpokenText('One two three. Four five six. Seven eight nine.', 32)).toBe('One two three. Four five six.');
        expect(toSpokenText('one two three four five six', 12)).toBe('one two…');
    });
});
