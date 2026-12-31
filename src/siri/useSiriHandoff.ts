import { useEffect, useRef } from 'react';
import { type ChatHandlerInterface } from '@/hooks/useChatHandler';
import uiStore from '@/store/UIStore';
import { consumeSiriHandoff } from './handoff';

/** Continues a Siri request on the chat screen it was handed to. Does nothing for any other thread. */
export default function useSiriHandoff(
    threadSlug: string | null,
    chatHandler: Pick<ChatHandlerInterface, 'setPrompt'>,
    startListening: () => Promise<void>,
): void {
    const latest = useRef({ chatHandler, startListening });
    latest.current = { chatHandler, startListening };

    useEffect(() => {
        // Deferred: this effect runs before the chat handler's own, which attach the workspace to the provider.
        const timer = setTimeout(() => {
            const handoff = consumeSiriHandoff(threadSlug);
            if (!handoff) return;
            if ('listen' in handoff) {
                latest.current.startListening().catch((e) => console.error('[Siri] could not start listening', e));
                return;
            }
            // While a model downloads the chat cannot send yet - leave the question in the input.
            latest.current.chatHandler.setPrompt(handoff.prompt, !uiStore.session.has('@downloadInProgress'));
        }, 0);
        return () => clearTimeout(timer);
    }, [threadSlug]);
}
