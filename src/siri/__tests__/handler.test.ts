const mockProvider = { attachWorkspaceToProvider: jest.fn(), attachAbortSignal: jest.fn(), chat: jest.fn() };
const mockComplete = jest.fn();
const mockReset = jest.fn();
const mockCreateChat = jest.fn(async (_chat: any) => {});
const mockCreateSession = jest.fn(async () => ({ workspace: { slug: 'siri-chats' }, thread: { slug: 'thread-1' }, ephemeral: false }));
const mockStorage: Record<string, any> = {};
const mockSession = new Map<string, any>();

jest.mock('../index', () => ({ completeSiriRequest: mockComplete }));
jest.mock('@/database/models/WorkspaceChat', () => ({
    __esModule: true,
    default: {
        newChatItem: (props: any) => ({ uuid: 'chat-1', response: { textResponse: '' }, ...props }),
        create: mockCreateChat,
    },
}));
jest.mock('@/database/models/WorkspaceThread', () => ({ __esModule: true, default: { autoRename: jest.fn(), markUnread: jest.fn() } }));
jest.mock('@/quickContext', () => ({ createPersistentSession: mockCreateSession }));
jest.mock('@/store/UIStore', () => ({
    __esModule: true,
    default: { getFromStorage: async (key: string, fallback: any) => mockStorage[key] ?? fallback, session: mockSession },
}));
jest.mock('@/utils/constants', () => ({ generateUUID: () => 'uuid' }));
jest.mock('@/utils/AiProviders', () => ({ __esModule: true, default: () => mockProvider }));
jest.mock('@/utils/navigationRef', () => ({ resetToWhenReady: mockReset }));
jest.mock('@/utils/paths', () => ({ PATHS: { workspace_chat: 'chat' } }));
jest.mock('@/utils/SharedContent', () => ({ resolveShareTarget: async () => ({ wsSlug: 'ws', threadSlug: 'new-thread' }) }));
jest.mock('@/utils/Telemetry', () => ({ __esModule: true, default: { logEvent: jest.fn(), CUSTOM_EVENTS: { ACTIONS: {} } } }));
jest.mock('@/utils/ToolsManager', () => ({
    __esModule: true,
    default: { getTools: async () => [{ id: 'webSearch' }, { id: 'createScheduledJob' }] },
    isOnDeviceProviderName: (name: string) => name === 'native',
}));
jest.mock('@/i18n', () => ({ __esModule: true, default: { t: (key: string) => key } }));

// Required, not imported: imports are hoisted above the mocks' variables.
const { default: ActiveChatTurns } = require('@/utils/chat/activeTurns') as typeof import('@/utils/chat/activeTurns');
const { handleSiriRequest } = require('../handler') as typeof import('../handler');
const { consumeSiriHandoff } = require('../handoff') as typeof import('../handoff');

const ask = (id: string) => handleSiriRequest({ type: 'ask', id, question: 'Why?' });

beforeEach(() => {
    jest.clearAllMocks();
    jest.spyOn(console, 'log').mockImplementation(() => {});
    mockSession.clear();
    mockStorage.onboarding_data_handling_completed = true;
    mockStorage.llmPreference = { provider: 'openai', config: { model: 'some-model' } };
    mockProvider.chat.mockImplementation(async ({ onStream }: any) => onStream('chunk', '**Because.**'));
});

describe('handleSiriRequest', () => {
    it('answers with an external model and saves the chat', async () => {
        await ask('a');
        expect(mockComplete).toHaveBeenCalledWith('a', { status: 'answered', answer: '**Because.**', spoken: 'Because.' });
        expect(mockCreateChat).toHaveBeenCalledWith(expect.objectContaining({ prompt: 'Why?', workspaceThreadSlug: 'thread-1' }));
        expect(ActiveChatTurns.all()).toHaveLength(0);
    });

    it('only offers tools that work without the user looking at the app', async () => {
        await ask('b');
        const { toolset, autoApproveTools } = mockProvider.chat.mock.calls[0][0];
        expect(toolset.map((tool: any) => tool.id)).toEqual(['webSearch']);
        expect(autoApproveTools).toBeFalsy();
    });

    it('hands an on-device question to the app, which then sends it', async () => {
        mockStorage.llmPreference = { provider: 'native', config: { model: 'local' } };
        await ask('c');
        expect(mockComplete).toHaveBeenCalledWith('c', { status: 'needs_app' });
        expect(mockProvider.chat).not.toHaveBeenCalled();

        await handleSiriRequest({ type: 'continue', id: 'c' });
        expect(mockReset).toHaveBeenCalledWith('chat', { wsSlug: 'siri-chats', threadSlug: 'thread-1' });
        expect(consumeSiriHandoff('other-thread')).toBeNull();
        expect(consumeSiriHandoff('thread-1')).toMatchObject({ prompt: 'Why?' });
        expect(consumeSiriHandoff('thread-1')).toBeNull();
    });

    it('opens the running reply when the user continues before it is done', async () => {
        let finish = () => {};
        mockProvider.chat.mockImplementation(({ onStream }: any) => new Promise<void>((resolve) => {
            finish = () => { onStream('chunk', 'Late'); resolve(); };
        }));
        const asking = ask('d');
        await handleSiriRequest({ type: 'continue', id: 'd' });
        expect(mockReset).toHaveBeenCalledWith('chat', { wsSlug: 'siri-chats', threadSlug: 'thread-1' });
        expect(mockSession.size).toBe(0); // not sent a second time
        await new Promise<void>((resolve) => setTimeout(() => resolve(), 0));
        finish();
        await asking;
        expect(mockCreateChat).toHaveBeenCalledTimes(1);
    });

    it('reports a failed reply, and keeps it in the thread', async () => {
        mockProvider.chat.mockRejectedValue(new Error('no network'));
        await ask('e');
        expect(mockComplete).toHaveBeenCalledWith('e', { status: 'failed' });
        expect(mockCreateChat).toHaveBeenCalledWith(expect.objectContaining({ type: 'error' }));
    });

    it.each([
        ['onboarding is unfinished', { onboarding_data_handling_completed: false }],
        ['no model is selected', { llmPreference: { provider: 'openai', config: {} } }],
    ])('says it is not set up when %s', async (_case, storage) => {
        Object.assign(mockStorage, storage);
        await ask('f');
        expect(mockComplete).toHaveBeenCalledWith('f', { status: 'not_set_up' });
        await handleSiriRequest({ type: 'continue', id: 'f' });
        expect(mockReset).not.toHaveBeenCalled();
    });

    it('opens a new chat that listens', async () => {
        await handleSiriRequest({ type: 'voice' });
        expect(mockReset).toHaveBeenCalledWith('chat', { wsSlug: 'ws', threadSlug: 'new-thread' });
        expect(consumeSiriHandoff('new-thread')).toMatchObject({ listen: true });
    });
});
