/* Observateur de vidéos, installé par WebKit dans un monde isolé par cadre.
   Ne lit ni les cookies, ni les requêtes réseau, ni le contenu protégé. */
(() => {
    'use strict';
    if (globalThis.airLecteurWatch) return;
    const frame = Math.random().toString(36).slice(2);
    const keys = new WeakMap(), encrypted = new WeakSet();
    let next = 0, pending = false, previous = '';
    function key(v) {
        if (!keys.has(v)) keys.set(v, frame + '-' + (++next));
        return keys.get(v);
    }
    function values() {
        const videos = [];
        function collect(root) {
            for (const v of root.querySelectorAll('video')) videos.push(v);
            for (const child of root.querySelectorAll('*')) {
                if (child.shadowRoot) collect(child.shadowRoot);
            }
        }
        collect(document);
        return videos.slice(0,40);
    }
    function source(v) {
        const restricted = encrypted.has(v) || !!v.mediaKeys || !!v.disableRemotePlayback ||
            v.hasAttribute('disableremoteplayback') ||
            v.webkitWirelessVideoPlaybackDisabled === true ||
            (v.getAttribute('x-webkit-airplay') || '').toLowerCase() === 'deny';
        let url = '', mime = '';
        if (!restricted) {
            const options = [[v.currentSrc, ''],[v.getAttribute('src') ? v.src : '', '']];
            for (const s of v.querySelectorAll('source[src]')) options.push([s.src, s.type || '']);
            for (const [candidate, type] of options) {
                if (!candidate || candidate.length > 32768 || !/^https?:\/\//i.test(candidate)) continue;
                try {
                    const u = new URL(candidate);
                    if (u.username || u.password) continue;
                    if (/\.mpd$/i.test(u.pathname) || /dash\+xml/i.test(type)) continue;
                    url = candidate; mime = type;
                    break;
                } catch {}
            }
        }
        const rect = v.getBoundingClientRect();
        return {key:key(v), url, mime, restricted,
            name:(v.title || v.getAttribute('aria-label') || '').slice(0,100),
            area:Math.round(rect.width * rect.height),
            pos:Number.isFinite(v.currentTime) ? Math.floor(v.currentTime) : 0,
            playing:!v.paused && !v.ended};
    }
    function scan(force) {
        pending = false;
        const items = values().map(source);
        const snapshot = JSON.stringify(items);
        if (!force && previous === snapshot) return;
        previous = snapshot;
        globalThis.webkit.messageHandlers.airMedia.postMessage({frame,items});
    }
    function queue() {
        if (pending) return;
        pending = true;
        setTimeout(() => scan(false), 240);
    }
    function direct(id) {
        const v = values().find(x => key(x) === id);
        if (!v || source(v).restricted) return false;
        // Un geste réel dans le cadre est nécessaire pour ouvrir AirPlay.
        let old = document.getElementById('airlecteur-control-' + frame);
        if (old) old.remove();
        const b = document.createElement('button');
        b.id = 'airlecteur-control-' + frame;
        b.type = 'button';
        b.style.cssText = 'all:initial;position:fixed;top:10%;right:12px;z-index:2147483647;pointer-events:auto;font:600 16px system-ui;color:#001a23;background:#63f0cb;padding:14px 20px;border-radius:26px;box-shadow:0 2px 6px #0006';
        b.textContent = 'AirPlay';
        b.addEventListener('click', e => {
            if (!e.isTrusted) return;
            e.preventDefault(); e.stopPropagation();
            if (source(v).restricted) { b.remove(); return; }
            try {
                if (v.webkitShowPlaybackTargetPicker) v.webkitShowPlaybackTargetPicker();
                else if (v.remote && v.remote.prompt) v.remote.prompt().catch(() => {});
                else { v.controls = true; if (v.webkitEnterFullscreen) v.webkitEnterFullscreen(); }
            } catch { v.controls = true; }
            b.remove();
        });
        (document.fullscreenElement || document.documentElement).appendChild(b);
        setTimeout(() => b.remove(), 22000);
        return true;
    }
    globalThis.airLecteurWatch = {scan:() => scan(true), direct};
    document.addEventListener('encrypted', e => { encrypted.add(e.target); queue(); }, true);
    for (const name of ['playing','play','pause','loadedmetadata','emptied','ended','resize','visibilitychange']) {
        document.addEventListener(name, queue, true);
    }
    new MutationObserver(queue).observe(document, {subtree:true,childList:true,attributes:true,attributeFilter:['src','disableremoteplayback']});
    window.addEventListener('pagehide', () => {
        previous = '';
        globalThis.webkit.messageHandlers.airMedia.postMessage({frame,items:[]});
    });
    window.addEventListener('pageshow', queue);
    setInterval(() => { if (!document.hidden) scan(false); }, 3000);
    scan(true);
})();
