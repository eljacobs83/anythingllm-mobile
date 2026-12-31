import { NativeEventEmitter, NativeModules, Platform } from 'react-native';

/**
 * Siri and Shortcuts (iOS). iOS does not let an app replace Siri, so AnythingLLM offers App Intents instead (see
 * ios/AnythingLLM/Siri):
 *
 *  - "Ask AnythingLLM": Siri asks for the question and reads the answer out. With an external model the app stays
 *    in the background. An on-device model cannot run there, so Siri offers to continue in the app, as it does
 *    when a reply takes longer than Siri waits.
 *  - "Talk to AnythingLLM": opens a new chat that is already listening.
 *
 * iOS may start the app in the background just to answer, without showing any UI. index.js registers this module,
 * and the handler (database, providers, tools) is only loaded once a request arrives.
 */

export type SiriRequest =
    | { type: 'ask'; id: string; question: string }
    /** The user agreed to continue the request with this id in the app, which is now open */
    | { type: 'continue'; id: string }
    | { type: 'voice' };

/** Keep `status` in sync with SiriReplyStatus in SiriRequestBroker.swift. */
export type SiriReply =
    | { status: 'answered'; answer: string; spoken: string }
    | { status: 'needs_app' | 'not_set_up' | 'failed' };

const { SiriModule } = NativeModules;

export function isSiriAvailable(): boolean {
    // Matches the availability of the intents in AnythingLLMIntents.swift
    return Platform.OS === 'ios' && !!SiriModule && parseFloat(String(Platform.Version)) >= 16.4;
}

export function completeSiriRequest(id: string, reply: SiriReply): void {
    SiriModule?.complete(id, reply);
}

export function registerSiri(): void {
    if (!isSiriAvailable()) return;
    const handle = (request: SiriRequest) => {
        Promise.resolve()
            .then(() => (require('./handler') as typeof import('./handler')).handleSiriRequest(request))
            .catch((e) => {
                console.error('[Siri] could not handle request', e);
                if (request.type === 'ask') completeSiriRequest(request.id, { status: 'failed' });
            });
    };
    new NativeEventEmitter(SiriModule).addListener('SiriRequest', (request) => handle(request as SiriRequest));
    // Requests that came in while JS was still starting
    SiriModule.drainRequests()
        .then((requests: SiriRequest[]) => requests.forEach(handle))
        .catch((e: unknown) => console.error('[Siri] could not read pending requests', e));
}
