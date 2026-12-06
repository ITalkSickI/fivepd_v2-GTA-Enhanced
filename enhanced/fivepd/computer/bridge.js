(() => {
    'use strict';

    const resource = typeof GetParentResourceName === 'function' ? GetParentResourceName() : location.hostname.replace(/^cfx-nui-/, '');
    const originalFetch = window.fetch.bind(window);
    const root = document.getElementById('root');
    const panel = document.getElementById('patrol-panel');
    const actions = document.getElementById('patrol-actions');
    const backHint = document.getElementById('patrol-back-hint');
    const path = document.getElementById('patrol-path');
    const status = document.getElementById('fivepd-status');
    const prefix = '/FivePD::CalloutManager::';
    const organizationActions = new Set([
        'changeDisplayName', 'changeCallsign', 'register', 'onJoinDepartment', 'leaveDepartment',
        'onCreateDepartment', 'onDeleteDepartment', 'saveDepartmentData', 'onApplicationToDepartment',
        'acceptApplication', 'kickPlayerFromDepartment', 'setPlayerRank', 'createNewRank', 'deleteRank'
    ]);
    let active = '';
    let generation = 0;
    let timer;
    let call;
    let panelRevision;
    let selection;
    const backups = new Set();
    const array = value => Array.isArray(value) ? value : [];

    function emit(type, payload = {}) {
        window.dispatchEvent(new MessageEvent('message', { data: { ...payload, type } }));
    }

    function notice(message) {
        status.textContent = message;
        status.hidden = false;
        clearTimeout(timer);
        timer = setTimeout(() => { status.hidden = true; }, 6500);
    }

    async function nui(route, payload = {}) {
        const result = await originalFetch(`https://${resource}/${route}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(payload),
            signal: AbortSignal.timeout(8000)
        });
        if (!result.ok) throw new Error('FivePD antwortet nicht.');
        const body = await result.json();
        if (!body?.ok) throw new Error(body?.message || 'FivePD hat den Vorgang abgelehnt.');
        return body.data;
    }

    const request = (action, body = {}) => nui('fivepdMdt', { action, body });

    function showCall(value) {
        if (call) emit('FIVEPD::CalloutManager::callouts', { event: 'callout::remove', callout: call, identifier: call.identifier });
        call = value || undefined;
        if (call) emit('FIVEPD::CalloutManager::callouts', { event: 'callout::add', callout: call });
    }

    function normalizeDepartment(department) {
        if (!department) return null;
        return { ...department, members: array(department.members), applications: array(department.applications), Ranks: array(department.Ranks) };
    }

    function normalizeReport(report) {
        const result = { ...report };
        for (const key of ['involved', 'victims', 'suspects', 'charges', 'violations']) {
            result[key] = array(result[key]);
        }
        return result;
    }

    function showProfile(data, show) {
        const departments = array(data.departments).map(normalizeDepartment);
        const login = data.login;
        emit('FIVEPD::CalloutManager::loadConfig', { config: data.config });
        emit('FIVEPD::InitialDepartmentConfig', { departments });
        emit('FIVEPD::LoadInitialPlayers', { players: array(data.players) });
        emit('FIVEPD::Login', {
            ...login,
            resourceName: resource,
            department: normalizeDepartment(login.department),
            reports: array(login.reports).map(normalizeReport),
            citations: array(login.citations).map(normalizeReport)
        });
        if (show) {
            root.hidden = false;
            emit('FIVEPD::Computer::UI', { display: true });
        }
        showCall(data.call);
        for (const backup of array(data.backups)) showBackup(backup);
    }

    function showBackup(backup) {
        if (!backup || backups.has(backup.backupID)) return;
        backups.add(backup.backupID);
        emit('FivePD::backupRequest', backup);
    }

    async function openMdt() {
        const revision = ++generation;
        active = 'mdt';
        panel.hidden = true;
        notice('Classic-MDT wird geladen …');
        try {
            const data = await request('open');
            if (active !== 'mdt' || revision !== generation) return;
            showProfile(data, true);
            status.hidden = true;
        } catch (error) {
            if (active === 'mdt' && revision === generation) notice(error.message);
        }
    }

    function close() {
        ++generation;
        if (active === 'mdt') {
            showCall(false);
            for (const backupID of backups) emit('FivePD::deleteBackupRequest', { backupID });
            backups.clear();
            emit('FIVEPD::Computer::UI', { display: false });
            emit('FIVEPD::unload');
        }
        active = '';
        selection = undefined;
        root.hidden = panel.hidden = status.hidden = true;
    }

    function openPanel(data) {
        active = 'panel';
        panelRevision = data.revision;
        selection = undefined;
        root.hidden = true;
        panel.hidden = false;
        document.getElementById('patrol-title').textContent = data.title;
        const ancestors = array(data.ancestors);
        path.textContent = ancestors.join(' / ');
        path.hidden = ancestors.length === 0;
        const hint = document.getElementById('patrol-hint');
        hint.textContent = data.hint || '';
        hint.hidden = !data.hint;
        const fragment = document.createDocumentFragment();
        let group;
        let sectionName;
        array(data.buttons).forEach((entry, index) => {
            const name = entry.section || '';
            if (name !== sectionName) {
                sectionName = name;
                group = document.createElement('div');
                group.className = 'patrol-group';
                if (name) {
                    const heading = document.createElement('h2');
                    heading.className = 'patrol-group-title';
                    heading.textContent = name;
                    group.append(heading);
                }
                fragment.append(group);
            }
            const button = document.createElement('button');
            button.type = 'button';
            button.textContent = entry.label;
            button.disabled = Boolean(entry.disabled);
            if (entry.back) button.dataset.back = '';
            button.addEventListener('click', () => selectAction(index + 1));
            group.append(button);
        });
        actions.replaceChildren(fragment);
        actions.scrollTop = 0;
        backHint.hidden = !backButton();
        const preferred = actions.querySelectorAll('button')[data.focus - 1];
        focusAction(preferred && !preferred.disabled ? preferred : actions.querySelector('button:not(:disabled)') || panel);
    }

    async function selectAction(index) {
        if (active !== 'panel' || selection) return;
        const current = {};
        selection = current;
        try {
            await nui('fivepdSelect', { index, revision: panelRevision });
        } catch (error) {
            if (selection === current) notice(error.message);
        } finally {
            if (selection === current) selection = undefined;
        }
    }

    function backButton() {
        return actions.querySelector('button[data-back]:not(:disabled)');
    }

    function focusAction(button) {
        button.focus({ preventScroll: true });
        if (button !== panel) button.scrollIntoView({ block: 'nearest' });
    }

    function moveFocus(direction) {
        const buttons = Array.from(actions.querySelectorAll('button:not(:disabled)'));
        if (!buttons.length) return;
        const index = buttons.indexOf(document.activeElement);
        const next = index === -1 ? (direction > 0 ? 0 : buttons.length - 1) : (index + direction + buttons.length) % buttons.length;
        focusAction(buttons[next]);
    }

    function legacyResponse(body) {
        return new Response(JSON.stringify(JSON.stringify(body)), { headers: { 'Content-Type': 'application/json' } });
    }

    window.fetch = async (target, options) => {
        const url = new URL(target instanceof Request ? target.url : target, location.href);
        const route = url.pathname.startsWith(prefix) ? url.pathname.slice(prefix.length)
            : ['/exitComputerMenu', '/acceptBackup'].includes(url.pathname) ? url.pathname.slice(1) : '';
        if (url.protocol !== 'https:' || url.host !== resource || !route || options?.method?.toUpperCase() !== 'POST') {
            return originalFetch(target, options);
        }
        try {
            if (active !== 'mdt') throw new Error('Das Classic-MDT ist geschlossen.');
            if (route === 'exitComputerMenu' || route === 'logout') {
                await nui('fivepdClose');
                return legacyResponse({ status: 'successful' });
            }
            if (['sendAdminCode', 'onSetAdmin', 'onRevokeAdmin'].includes(route)) {
                throw new Error('Serverrechte werden per FiveM ACE vergeben.');
            }
            const revision = generation;
            const data = await request(route, options.body ? JSON.parse(options.body) : {});
            if (active === 'mdt' && revision === generation) {
                if (route === 'searchPed') emit('pedcheck', data);
                if (route === 'searchVehicle') emit('vehiclecheck', data);
                if (route === 'login') showProfile(data, true);
                if (organizationActions.has(route)) {
                    const snapshot = await request('open');
                    if (active === 'mdt' && revision === generation) showProfile(snapshot, false);
                }
                if (data?.message) notice(data.message);
            }
            return legacyResponse({ status: 'successful', ...(data || {}) });
        } catch (error) {
            if (active === 'mdt') {
                if (route === 'searchPed') emit('pedcheck', { invalid: true });
                if (route === 'searchVehicle') emit('vehiclecheck', { invalid: true });
                notice(error.message);
            }
            return legacyResponse({ status: 'failed', code: 'unexpected_error' });
        }
    };

    window.addEventListener('message', ({ data }) => {
        if (!data || typeof data !== 'object') return;
        if (data.event === 'open') openMdt();
        if (data.event === 'close') close();
        if (data.event === 'panel') openPanel(data);
        if (active !== 'mdt') return;
        if (data.event === 'call') showCall(data.value);
        if (data.event === 'backup') showBackup(data.value);
        if (data.event === 'removeBackup' && backups.delete(data.value)) {
            emit('FivePD::deleteBackupRequest', { backupID: data.value });
        }
    });

    function askClose() {
        nui('fivepdClose').catch(error => notice(error.message));
    }
    document.getElementById('patrol-close').addEventListener('click', askClose);
    window.addEventListener('keydown', event => {
        if (!active) return;
        const key = event.key;
        if (key !== 'Escape' && (active !== 'panel' || !['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Enter'].includes(key))) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        if (key === 'ArrowUp' || key === 'ArrowDown') {
            moveFocus(key === 'ArrowUp' ? -1 : 1);
        } else if (!event.repeat) {
            if (key === 'Escape') askClose();
            else if (key === 'ArrowLeft') backButton()?.click();
            else if (panel.contains(document.activeElement) && document.activeElement.matches('button:not(:disabled)')) {
                document.activeElement.click();
            }
        }
    }, true);
    window.addEventListener('load', () => nui('fivepdReady').catch(error => notice(error.message)), { once: true });
})();
