import Foundation

extension PlayerScripts {
    /// Appends a song to the end of the page's queue.
    ///
    /// Same mechanism as `playNext` (kaset `queueInjectionScript`): the player bar's own menu
    /// carries a `queueAddEndpoint` item; its target video is substituted for the click and
    /// restored. Here the item is the one inserting at the end of the queue, and success is
    /// confirmed by reading the page's queue model back. Result arrives as `queueResult`.
    ///
    /// For some signed-in radio queues YouTube answers "add to end" without any item. The song is
    /// then requested through "Play next", and only the position of the page's own insertion is
    /// changed to the end.
    static func addToQueue(videoId: String, attempt: Int = 0) -> String {
        """
        (function(targetVideoId) {
            const bridge = window.webkit && window.webkit.messageHandlers
                && window.webkit.messageHandlers.\(self.bridgeName);
            \(self.playerBarLookup)
            const startedAt = Date.now();
            let done = false;
            let didOpenMenu = false;

            let appending = false;
            let answeredAt = 0;
            let added = false;

            // Follows what the page does to its queue after a click.
            function watchQueueStore() {
                const queue = document.querySelector('ytmusic-player-queue');
                const holder = queue && queue.queue && queue.queue.store;
                const store = holder && (holder.store || holder);
                if (!store || typeof store.dispatch !== 'function' || typeof store.getState !== 'function') return;
                if (window.__kasetRestoreQueueStore) window.__kasetRestoreQueueStore();
                const dispatch = store.dispatch;
                store.dispatch = function (action) {
                    if (action && action.type === 'SET_QUEUE_CONTEXT_PARAMS') answeredAt = Date.now();
                    if (action && action.type === 'ADD_ITEMS') {
                        added = true;
                        if (appending) {
                            action = Object.assign({}, action, {
                                payload: Object.assign({}, action.payload, { index: store.getState().queue.items.length })
                            });
                        }
                    }
                    return dispatch.call(this, action);
                };
                window.__kasetRestoreQueueStore = function () {
                    store.dispatch = dispatch;
                    window.__kasetRestoreQueueStore = null;
                };
            }

            function report(success, reason) {
                if (done) return;
                done = true;
                if (window.__kasetRestoreQueueStore) window.__kasetRestoreQueueStore();
                if (didOpenMenu) { didOpenMenu = false; try { document.body.click(); } catch (_) {} }
                try {
                    if (bridge) {
                        bridge.postMessage({
                            kind: 'queueResult', op: 'add', videoId: targetVideoId,
                            attemptGeneration: \(attempt),
                            success: !!success, reason: reason || ''
                        });
                    }
                } catch (_) {}
            }

            function firstVideoId(root) {
                const seen = new Set();
                function visit(value, depth) {
                    if (!value || typeof value !== 'object' || depth > 7 || seen.has(value)) return '';
                    seen.add(value);
                    for (const [key, child] of Object.entries(value)) {
                        if ((key === 'videoId' || key === 'video_id') && typeof child === 'string' && child) return child;
                    }
                    for (const child of Object.values(value)) {
                        const found = visit(child, depth + 1);
                        if (found) return found;
                    }
                    return '';
                }
                return visit(root, 0);
            }

            function queueIds() {
                return Array.from(document.querySelectorAll('ytmusic-player-queue-item'))
                    .map(el => firstVideoId(el.data || el.__data || null));
            }

            function queueAddEndpoint(item) {
                const data = item && (item.data || item.__data);
                const endpoint = data && (data.serviceEndpoint || data.navigationEndpoint || data.endpoint);
                return (endpoint && endpoint.queueAddEndpoint) || null;
            }

            // The entry to click: "add to queue", or "play next" for the fallback.
            function findAddItem(items) {
                const list = Array.from(items);
                const position = appending ? 'INSERT_AFTER_CURRENT_VIDEO' : 'INSERT_AT_END';
                const byEndpoint = list.find(item => {
                    const add = queueAddEndpoint(item);
                    return !!add && add.queueInsertPosition === position;
                });
                if (byEndpoint || appending) return byEndpoint || null;
                return list.find(item => /add to queue|ajouter à la file/i.test(item.textContent || '')) || null;
            }

            const idsBefore = queueIds();

            function clickItem(item) {
                const add = queueAddEndpoint(item);
                const target = add && add.queueTarget;
                if (!target || typeof target.videoId !== 'string' || typeof item.click !== 'function') {
                    report(false, 'add-to-queue-endpoint-unavailable');
                    return;
                }
                const original = target.videoId;
                const onEmpty = target.onEmptyQueue && target.onEmptyQueue.watchEndpoint;
                const originalOnEmpty = onEmpty && onEmpty.videoId;
                target.videoId = targetVideoId;
                if (onEmpty) onEmpty.videoId = targetVideoId;
                answeredAt = 0;
                added = false;
                watchQueueStore();
                try { item.click(); } catch (_) {
                    target.videoId = original;
                    if (onEmpty) onEmpty.videoId = originalOnEmpty;
                    report(false, 'add-to-queue-click-threw');
                    return;
                }
                setTimeout(() => {
                    target.videoId = original;
                    if (onEmpty) onEmpty.videoId = originalOnEmpty;
                }, 0);

                const clickedAt = Date.now();
                const fallback = appending;
                (function verify() {
                    if (done || fallback !== appending) return;
                    const ids = queueIds();
                    if (ids.length > idsBefore.length && ids.includes(targetVideoId)
                        && (!appending || ids[ids.length - 1] === targetVideoId)) {
                        report(true, appending ? 'queue-appended' : 'queue-readback-confirmed');
                        return;
                    }
                    // Answered, with nothing to insert: no late insertion can follow.
                    if (!appending && answeredAt && !added && Date.now() - answeredAt > 1000) {
                        appending = true;
                        didOpenMenu = false;
                        try { document.body.click(); } catch (_) {}
                        setTimeout(openMenu, 400);
                        return;
                    }
                    if (Date.now() - clickedAt > 6000) {
                        report(false, 'queue-readback-timeout');
                        return;
                    }
                    setTimeout(verify, 150);
                })();
            }

            function currentVideoId() {
                const player = document.getElementById('movie_player');
                const data = player && typeof player.getVideoData === 'function' ? player.getVideoData() : null;
                return (data && (data.video_id || data.videoId)) || '';
            }

            function openMenu() {
                if (done) return;
                const bar = __kasetPlayerBar();
                const button = bar && (__kasetPlayerBarElement('menu', bar)
                    || bar.querySelector('ytmusic-menu-renderer button, ytmusic-menu-renderer tp-yt-paper-icon-button'));
                if (!button) {
                    if (Date.now() - startedAt < 8000) { setTimeout(openMenu, 150); return; }
                    report(false, 'player-bar-menu-not-found');
                    return;
                }
                didOpenMenu = true;
                button.click();
                const openedAt = Date.now();
                // A reopened menu keeps the previous track's entries for a moment, and updates
                // them in place: wait for the entry of the track that plays, then for the menu to
                // show (a page in the background may never lay it out).
                (function poll() {
                    if (done) return;
                    const item = findAddItem(document.querySelectorAll('ytmusic-menu-popup-renderer ytmusic-menu-service-item-renderer'));
                    const add = queueAddEndpoint(item);
                    const target = add && add.queueTarget && add.queueTarget.videoId;
                    const current = currentVideoId();
                    const stale = !!(target && current && target !== current);
                    const waited = Date.now() - openedAt;
                    const shown = !!item && (typeof item.getClientRects !== 'function' || item.getClientRects().length > 0);
                    if (item && !stale && (shown || waited > 1500)) { clickItem(item); return; }
                    if (waited > 4000) {
                        report(false, item ? 'menu-source-mismatch' : 'add-to-queue-item-not-found');
                        return;
                    }
                    setTimeout(poll, 100);
                })();
            }
            openMenu();
        })(\(self.literal(videoId)));
        """
    }
}
