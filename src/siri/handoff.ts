import uiStore from '@/store/UIStore';

/** What a chat screen should do as soon as it opens, on behalf of Siri: send a prompt, or start listening. */
export type SiriHandoff = { threadSlug: string } & ({ prompt: string } | { listen: true });

const PENDING_HANDOFF_KEY = '@pendingSiriHandoff';

export function stashSiriHandoff(handoff: SiriHandoff): void {
    uiStore.session.set(PENDING_HANDOFF_KEY, handoff);
}

/** Take the pending handoff if it is meant for this thread. It is only returned once. */
export function consumeSiriHandoff(threadSlug: string | null): SiriHandoff | null {
    const pending = uiStore.session.get(PENDING_HANDOFF_KEY) as SiriHandoff | undefined;
    if (!pending || pending.threadSlug !== threadSlug) return null;
    uiStore.session.delete(PENDING_HANDOFF_KEY);
    return pending;
}
