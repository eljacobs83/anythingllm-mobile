import WorkspaceChat from '@/database/models/WorkspaceChat';
import WorkspaceThread from '@/database/models/WorkspaceThread';
import AssistantTurn from '@/hooks/useChatHandler/turn';
import { createPersistentSession, type FeatureWorkspace, type QuickContextSession } from '@/quickContext';
import { type DynamicChatMessage } from '@/screens/WorkspaceChat/ChatHistory';
import uiStore from '@/store/UIStore';
import getLLM from '@/utils/AiProviders';
import { type IStreamEvent, type IStreamResponse } from '@/utils/AiProviders/baseOpenAILikeProvider';
import ActiveChatTurns from '@/utils/chat/activeTurns';
import { isAbortError } from '@/utils/chat/abort';
import { resetToWhenReady } from '@/utils/navigationRef';
import { PATHS } from '@/utils/paths';
import { resolveShareTarget } from '@/utils/SharedContent';
import Telemetry from '@/utils/Telemetry';
import ToolsManager, { isOnDeviceProviderName } from '@/utils/ToolsManager';
import i18n from '@/i18n';
import { completeSiriRequest, type SiriReply, type SiriRequest } from './index';
import { stashSiriHandoff } from './handoff';
import { toSpokenText } from './speech';

/** Where questions asked through Siri are saved. The slug is what Workspace.create derives from the name. */
export const SIRI_WORKSPACE: FeatureWorkspace = {
    name: 'Siri Chats',
    slug: 'siri-chats',
    systemPrompt: [
        'You are AnythingLLM, answering a question the user asked out loud through Siri.',
        'Your reply is read aloud: answer in one to three short sentences of plain text, with no markdown, lists, tables, links or code unless the user asks for them.',
        'The user cannot answer you before you reply, so make a sensible assumption rather than asking a question.',
    ].join(' '),
};

/**
 * Tools a question may use, if the user has them switched on. Only quick lookups: anything that needs a tap to
 * approve, or that creates something, has nobody to look at it while Siri waits.
 */
const SIRI_TOOL_IDS = ['webSearch', 'webScraping', 'getTime', 'getLocation', 'calendarEventReading'];

/** Stops a reply nobody is waiting for any more, eg. when iOS suspended the app halfway through it. */
const REPLY_TIMEOUT_MS = 2 * 60 * 1000;

/** What `continue` should open for a request. Resolves to null when there is no thread (setup is unfinished). */
type Destination = QuickContextSession | { question: string } | null;
const destinations = new Map<string, Promise<Destination>>();

function log(message: string, ...args: any[]) {
    console.log(`\x1b[36m[Siri]\x1b[0m ${message}`, ...args);
}

export async function handleSiriRequest(request: SiriRequest): Promise<void> {
    if (request.type === 'ask') return ask(request.id, request.question);
    if (request.type === 'continue') return continueInApp(request.id);
    return startVoiceChat();
}

const isOnboarded = () => uiStore.getFromStorage('onboarding_data_handling_completed', false);

async function ask(id: string, question: string): Promise<void> {
    let reply: SiriReply = { status: 'failed' };
    let setDestination: (destination: Destination) => void = () => {};
    destinations.set(id, new Promise((resolve) => { setDestination = resolve; }));
    try {
        const [onboarded, preferences] = await Promise.all([
            isOnboarded(),
            uiStore.getFromStorage('llmPreference', { provider: 'unknown', config: {} as Record<string, any> }),
        ]);
        const { provider, config } = preferences;
        if (!onboarded || !provider || provider === 'unknown' || !config?.model) {
            reply = { status: 'not_set_up' };
        } else if (isOnDeviceProviderName(provider)) {
            // iOS limits the memory of background apps far below what a model needs.
            setDestination({ question });
            reply = { status: 'needs_app' };
        } else {
            const session = await createPersistentSession(SIRI_WORKSPACE);
            setDestination(session);
            reply = await answer(session, question, provider, config);
        }
    } finally {
        setDestination(null); // no effect if already set
        completeSiriRequest(id, reply);
        // Siri has the answer, so nothing will ask to continue this request.
        if (reply.status === 'answered') destinations.delete(id);
        log('Request finished', reply.status);
        Telemetry.logEvent(Telemetry.CUSTOM_EVENTS.ACTIONS.SIRI_ASKED, { status: reply.status });
    }
}

/**
 * Answer the question in its thread without a chat screen. The reply is registered in ActiveChatTurns like any
 * other, so if the user continues in the app the thread shows it streaming, and it is saved the same way.
 */
async function answer(session: QuickContextSession, question: string, providerName: string, config: Record<string, any>): Promise<SiriReply> {
    const { workspace, thread } = session;
    const chat = WorkspaceChat.newChatItem({ workspaceThreadSlug: thread.slug, prompt: question }) as DynamicChatMessage;
    const turn = new AssistantTurn(chat);
    const abortController = new AbortController();
    const { signal } = abortController;
    let timedOut = false;
    const timeout = setTimeout(() => {
        timedOut = true;
        abortController.abort();
    }, REPLY_TIMEOUT_MS);

    let saved: DynamicChatMessage | null = null;
    let failed = false;
    try {
        const provider = getLLM(providerName, config);
        provider.attachWorkspaceToProvider(workspace);
        provider.attachAbortSignal(signal);
        ActiveChatTurns.begin({
            uuid: turn.uuid,
            workspaceSlug: workspace.slug,
            threadSlug: thread.slug,
            chat: turn.snapshot(),
            provider,
            awaitingApproval: false,
            abort: () => abortController.abort(),
        });
        await WorkspaceThread.autoRename({ thread, prompt: question });

        try {
            const toolset = (await ToolsManager.getTools()).filter((tool) => SIRI_TOOL_IDS.includes(tool.id));
            await provider.chat({
                messages: [chat],
                streaming: true,
                onStream: (event: IStreamEvent, data: IStreamResponse) => {
                    if (turn.applyEvent(event, data).changed && !signal.aborted) ActiveChatTurns.update(thread.slug, turn.uuid, turn.snapshot());
                },
                toolset,
            });
        } catch (e) {
            if (!signal.aborted && !isAbortError(e)) {
                log('Reply failed', e);
                failed = true;
                turn.fail((e as Error)?.message || i18n.t('chat.errors.processing'));
            }
        }
        if (timedOut) {
            failed = true;
            turn.fail(i18n.t('chat.errors.processing'));
        } else if (signal.aborted) {
            return { status: 'failed' }; // stopped from the chat screen - discarded, as there
        }

        const finished = turn.finalize();
        await WorkspaceChat.create(finished);
        saved = finished;
        if (!ActiveChatTurns.isViewed(thread.slug)) await WorkspaceThread.markUnread(thread.slug);

        const text = finished.response?.textResponse?.trim() ?? '';
        const spoken = toSpokenText(text);
        if (failed || finished.type === 'error' || !text) return { status: 'failed' };
        return { status: 'answered', answer: text, spoken: spoken || i18n.t('siri.answer_in_app') };
    } finally {
        clearTimeout(timeout);
        ActiveChatTurns.end(thread.slug, turn.uuid, saved);
    }
}

/** The app is open now: show the request's thread, or start it if the question has not been sent yet. */
async function continueInApp(id: string): Promise<void> {
    const destination = await destinations.get(id);
    destinations.delete(id);
    if (!destination) return; // the app itself shows what is left to set up
    if (!('question' in destination)) {
        resetToWhenReady(PATHS.workspace_chat, { wsSlug: destination.workspace.slug, threadSlug: destination.thread.slug });
        return;
    }
    const { workspace, thread } = await createPersistentSession(SIRI_WORKSPACE);
    stashSiriHandoff({ threadSlug: thread.slug, prompt: destination.question });
    resetToWhenReady(PATHS.workspace_chat, { wsSlug: workspace.slug, threadSlug: thread.slug });
}

async function startVoiceChat(): Promise<void> {
    if (!(await isOnboarded())) return;
    const target = await resolveShareTarget();
    if (!target.threadSlug) return;
    stashSiriHandoff({ threadSlug: target.threadSlug, listen: true });
    resetToWhenReady(PATHS.workspace_chat, target);
}
