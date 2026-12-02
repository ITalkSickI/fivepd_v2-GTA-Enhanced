(() => {
    'use strict';
    const channel = 'fivepd-classic-host';
    const origin = window.location.origin;
    let iframe;
    let open = false;
    let ready = false;
    let resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : 'fivepd';

    function notifyOpen() {
        if (open && ready) {
            iframe.focus();
            iframe.contentWindow.postMessage({ channel, action: 'open', resource }, origin);
        }
    }

    function hide() {
        open = false;
        if (iframe) {
            iframe.hidden = true;
            if (ready) iframe.contentWindow.postMessage({ channel, action: 'close' }, origin);
        }
    }

    function show() {
        open = true;
        if (!iframe) {
            iframe = document.createElement('iframe');
            iframe.id = 'fivepd-classic-frame';
            iframe.title = 'FivePD Classic MDT';
            iframe.src = '/ClassicMdt/ui/index.html';
            document.body.append(iframe);
        }
        iframe.hidden = false;
        notifyOpen();
    }

    window.addEventListener('message', event => {
        const data = event.data;
        if (!data || typeof data !== 'object') return;
        if (iframe && event.source === iframe.contentWindow) {
            if (event.origin !== origin || data.channel !== channel) return;
            if (data.action === 'ready') { ready = true; notifyOpen(); }
            if (data.action === 'closed') hide();
            return;
        }
        if (event.source && event.source !== window) return;
        if (data.Event === 'fivepd:classic:open') {
            if (/^[A-Za-z0-9_-]+$/.test(data.Resource || '')) resource = data.Resource;
            show();
        } else if (data.Event === 'fivepd:classic:close' || data.Event === 'fivepd:lifecycle:stop') {
            hide();
        }
    });

    window.addEventListener('keydown', event => {
        if (!open || event.key !== 'Escape') return;
        event.preventDefault();
        fetch(`https://${resource}/fivepd:classic:close`, {
            method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}'
        }).then(response => { if (response.ok) hide(); }).catch(() => {});
    }, true);
})();
