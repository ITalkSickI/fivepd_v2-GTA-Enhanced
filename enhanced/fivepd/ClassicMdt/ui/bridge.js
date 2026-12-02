(() => {
    'use strict';

    const channel = 'fivepd-classic-host';
    const prefix = '/FivePD::CalloutManager::';
    const originalFetch = window.fetch.bind(window);
    const origin = window.location.origin;
    const setIds = { default: 'fivepd_incident_report', arrest: 'fivepd_arrest_report', ped: 'fivepd_ped_ticket' };
    const actions = Object.create(null);
    const displayedIncidents = new Map();
    const displayedRecords = new Map();
    let resource = 'fivepd';
    let generation = 0;
    let open = false;
    let initialized = false;
    let player;
    let activeDepartment;
    let refreshTimer;
    let toastTimer;
    let config;

    const array = value => Array.isArray(value) ? value : [];
    const items = value => array(Array.isArray(value) ? value : value && value.Items);
    const input = (value, limit = 120) => typeof value === 'string' ? value.trim().slice(0, limit) : '';
    const id = value => Number.isSafeInteger(Number(value)) && Number(value) > 0 ? Number(value) : 0;
    const safeText = (value, alternative = '-') => typeof value === 'string' && value.trim() ? value : alternative;
    const opaque = value => `v2:${value}`;
    const userId = value => typeof value === 'string' && /^v2:\d+$/.test(value) ? id(value.slice(3)) : 0;
    const exact = (a, b) => input(a).toLowerCase() === input(b).toLowerCase();
    const reportId = value => typeof value === 'string' && /^[a-zA-Z0-9_-]{1,80}$/.test(value) ? value : '';

    function toast(message) {
        const banner = document.getElementById('classic-status');
        banner.textContent = message;
        banner.hidden = false;
        window.clearTimeout(toastTimer);
        toastTimer = window.setTimeout(() => { banner.hidden = true; }, 8000);
    }

    function emit(type, payload = {}) {
        window.dispatchEvent(new MessageEvent('message', { data: { ...payload, type } }));
    }

    async function nui(event, body = {}, deadline = 8000) {
        const controller = new AbortController();
        const timeout = window.setTimeout(() => controller.abort(), deadline);
        try {
            const response = await originalFetch(`https://${resource}/${event}`, {
                method: 'POST', headers: { 'Content-Type': 'application/json; charset=UTF-8' },
                body: JSON.stringify(body), signal: controller.signal
            });
            if (!response.ok) throw new Error('Das Enhanced-Modul antwortet nicht.');
            let result = await response.json();
            if (typeof result === 'string') result = JSON.parse(result);
            if (result && result.Status === false) throw new Error(result.Message || 'FivePD hat den Vorgang abgelehnt. Prüfe Rechte und Eingaben.');
            return result;
        } finally {
            window.clearTimeout(timeout);
        }
    }

    async function mutate(event, body) {
        const result = await nui(event, body);
        if (!result || result.Status !== true) throw new Error('FivePD hat keinen erfolgreichen Abschluss bestätigt.');
        return result;
    }

    function dateOnly(value) {
        return typeof value === 'string' && /^\d{4}-\d{2}-\d{2}/.test(value) ? value.slice(0, 10) : '';
    }

    function age(birth) {
        if (!birth || birth < '1900-01-01') return '-';
        const today = new Date().toISOString().slice(0, 10);
        if (today < birth) return '-';
        return Number(today.slice(0, 4)) - Number(birth.slice(0, 4)) - Number(today.slice(5) < birth.slice(5));
    }

    function documentStatus(status) {
        if (typeof status === 'string') return ({ valid: 0, expired: 1, revoked: 2, suspended: 3 })[status.toLowerCase()] ?? null;
        return [0, 1, 3, 2][status] ?? null;
    }

    function license(licenses, index) {
        const label = ['Driving', 'Fishing', 'Hunting', 'Ccw'][index];
        const match = array(licenses).find(item => item && (item.Type === index || item.Type === label));
        if (!match) return null;
        const status = documentStatus(match.Status);
        return status === null ? null : { Status: status, ExpirationDate: dateOnly(match.ExpirationDate) || '-' };
    }

    async function findPed(first, last) {
        if (!first || !last) return null;
        const page = await nui('fivepd:pedHistory:getAllPageable', { Page: 1, Filters: { Firstname: first, Lastname: last, Gender: -1 } });
        const matches = items(page).filter(item => item && exact(item.Firstname, first) && exact(item.Lastname, last));
        if (matches.length > 1) throw new Error('Mehrere Personen haben diesen Namen. Bitte den Datensatz im 2.0-MDT auswählen.');
        if (id(matches[0]?.Id)) return nui('fivepd:pedHistory:get', { Id: id(matches[0].Id) });
        return null;
    }

    const plateKey = value => input(value, 16).toUpperCase();
    async function findVehicle(plate) {
        if (!plate) return null;
        const page = await nui('fivepd:vehicle:getAllPageable', { Page: 1, Filters: { LicensePlate: plate } });
        const match = items(page).find(item => item && plateKey(item.LicensePlate) === plate);
        return id(match?.Id) ? nui('fivepd:vehicle:get', { Id: id(match.Id) }) : null;
    }

    async function search(type, query) {
        const revision = generation;
        try {
            const result = await query();
            if (open && generation === revision) emit(type, result || { invalid: true });
        } catch (error) {
            if (open && generation === revision) emit(type, { invalid: true });
            throw error;
        }
    }

    actions.searchPed = data => search('pedcheck', async () => {
        const response = await findPed(input(data.firstname), input(data.lastname));
        const ped = response?.Data || response?.PedData || response;
        if (!id(ped?.Id)) return null;
        const birth = dateOnly(ped.Birthdate);
        return {
            invalid: false, First_name: safeText(ped.Firstname), Last_name: safeText(ped.Lastname),
            Birth_date: birth || '-', Age: age(birth), Id: ped.Id,
            Sex: ({ 0: 'Male', 1: 'Female', Male: 'Male', Female: 'Female' })[ped.Gender] || '-',
            Warrant: array(ped.Warrants).filter(value => typeof value === 'string' && value.trim()).join(', ') || '-',
            Arrests: array(ped.Arrests), Violations: array(ped.Violations), Address: safeText(ped.Address),
            playerLocation: safeText(response?.PlayerLocation, ''),
            DriverLicense: license(ped.Licenses, 0), FishingLicense: license(ped.Licenses, 1),
            HuntingLicense: license(ped.Licenses, 2), WeaponLicense: license(ped.Licenses, 3)
        };
    });

    actions.searchVehicle = data => search('vehiclecheck', async () => {
        const response = await findVehicle(plateKey(data.licensePlate));
        const vehicle = response?.Data || response?.VehicleData || response;
        if (!id(vehicle?.Id)) return null;
        const owner = vehicle.PedData || response.PedData;
        const status = (index, label) => documentStatus(array(vehicle.Documents)
            .find(item => item && (item.Type === index || item.Type === label))?.Status);
        return {
            invalid: false, OwnerFirstName: safeText(owner?.Firstname), OwnerLastName: safeText(owner?.Lastname),
            Flag: safeText(vehicle.Flag), Insurance: status(1, 'Insurance'), Registration: status(0, 'Registration'),
            LicensePlate: safeText(vehicle.LicensePlate), VehicleName: safeText(vehicle.Brand || vehicle.Name)
        };
    });

    function rank(value, admin = false) {
        const permission = value?.Permission || {};
        return {
            ID: id(value?.Id), id: id(value?.Id), Name: safeText(value?.Name, ''), name: safeText(value?.Name, ''),
            XP: value?.RequiredXp || 0, RankNumber: value?.RequiredXp || 0,
            CanKick: admin || permission.Kick === true, CanPromote: admin || permission.SetRank === true,
            CanChangeCallsign: admin || permission.DepartmentManager === true
        };
    }

    function member(user, ownId) {
        const identity = opaque(user.Id);
        return {
            id: user.Id, ID: user.Id, license: identity, License: identity, username: safeText(user.Name, 'Officer'),
            displayName: safeText(user.Name, 'Officer'), name: safeText(user.Name, 'Officer'),
            callsign: safeText(user.Callsign, ''), rank: safeText(user.Rank?.Name, ''), rankID: user.RankId || user.Rank?.Id || 0,
            status: user.Id === ownId ? 'online' : 'offline', online: user.Id === ownId,
            isAdmin: Boolean(user.Role & 1), admin: Boolean(user.Role & 1), XP: user.Xp || 0, xp: user.Xp || 0
        };
    }

    async function departmentSnapshot(user) {
        const departments = await nui('fivepd:department:getAll');
        let department = null;
        let players = [member(user, user.Id)];
        const deptId = id(user.DepartmentId);
        if (deptId) {
            const [detail, roster] = await Promise.all([
                nui('fivepd:department:get', { Id: deptId }),
                nui('fivepd:department:getUsers', { DepartmentId: deptId, Page: 1, Filters: {} })
            ]);
            const ranks = array(detail?.DepartmentRanks).map(item => rank(item?.Rank)).filter(item => item.ID);
            const members = items(roster).filter(item => id(item?.Id)).map(item => member(item, user.Id));
            if (detail) {
                department = {
                    ID: deptId, id: deptId, Name: safeText(detail.Name), name: safeText(detail.Name),
                    Shortname: safeText(detail.Callsign, ''), shortname: safeText(detail.Callsign, ''),
                    Ranks: ranks, ranks, members, applications: [], MaxMembers: detail.MaxUsers || 0,
                    maxMembers: detail.MaxUsers || 0, defaultRankId: detail.DefaultRankId || -1,
                    useGlobalRanks: detail.UseGlobalRanks === true
                };
                if (members.length) players = members;
            }
        }
        const list = items(departments).filter(item => id(item?.Id)).map(item => item.Id === deptId && department ? department : ({
            ID: item.Id, id: item.Id, Name: item.Name, name: item.Name, Shortname: '', shortname: '', Ranks: [], members: []
        }));
        return { department, list, players };
    }

    function recordToClassic(type, row) {
        const values = row.MappedValues || {};
        if (type === 'ped') return {
            citationID: row.Id, type, name: safeText(values.PedHistoryId?.Name, ''), date: dateOnly(values.SubmitDate),
            location: safeText(values.Location, ''), violations: [safeText(values.Offense)], fine: values.Fine ?? 0
        };
        if (type === 'arrest') return {
            caseID: row.Id, isCompleted: true, type, date: dateOnly(values.ArrestDate), time: '',
            defendantName: array(values.PedHistoryIds).map(item => item?.Name).filter(Boolean).join(', '),
            charges: [], factsOfArrest: safeText(values.Narrative, ''), signature: ''
        };
        return {
            caseID: row.Id, isCompleted: true, type, call: 'Report', date: dateOnly(values.SubmitDate), time: '',
            involved: [], victims: [], suspects: [], report: safeText(values.Description, ''), signature: ''
        };
    }

    async function recordsOf(user) {
        const records = new Map();
        const core = Object.entries(setIds).map(async ([type, SetId]) => {
            const page = await nui('fivepd:variableData:getEntitiesPageable', { SetId, Page: 1 });
            return items(page).filter(row => {
                const owner = row?.MappedValues?.UserId;
                return reportId(row?.Id) && id(owner?.Id ?? owner) === user.Id && row.SetId === SetId;
            }).map(row => {
                records.set(row.Id, SetId);
                return recordToClassic(type, row);
            });
        });
        const [classic, ...groups] = await Promise.allSettled([
            nui('fivepd:classic:record', { Action: 'list' }), ...core
        ]);
        const classicReports = array(classic.value?.Reports).filter(row => reportId(row?.caseID));
        const classicCitations = array(classic.value?.Citations).filter(row => reportId(row?.citationID));
        classicReports.forEach(row => records.set(row.caseID, `classic:${row.type}`));
        classicCitations.forEach(row => records.set(row.citationID, `classic:${row.type}`));
        return {
            reports: classicReports.concat(array(groups[0].value), array(groups[1].value)),
            citations: classicCitations.concat(array(groups[2].value)), records,
            archiveError: classic.status === 'rejected' ? classic.reason.message : null
        };
    }

    function incidentToClassic(event) {
        const location = event.Location;
        const coords = location && [location.X, location.Y, location.Z].every(Number.isFinite);
        return {
            identifier: event.Id, name: safeText(event.Title), description: safeText(event.Description, ''),
            location: coords ? [location.X, location.Y, location.Z].map(v => v.toFixed(0)).join(', ') : '-',
            responseCode: Number.isInteger(event.Priority) ? event.Priority : 0, status: 'Active'
        };
    }

    async function updateIncidents(revision) {
        const entries = items(await nui('fivepd:incident:getAllActive'));
        if (generation !== revision || !open) return;
        const next = new Map(entries.filter(item => reportId(item?.Id)).map(item => [item.Id, incidentToClassic(item)]));
        for (const [key, callout] of displayedIncidents) {
            if (!next.has(key)) emit('FIVEPD::CalloutManager::callouts', { event: 'callout::remove', callout });
        }
        for (const [key, callout] of next) {
            if (!displayedIncidents.has(key)) emit('FIVEPD::CalloutManager::callouts', { event: 'callout::add', callout });
        }
        displayedIncidents.clear();
        next.forEach((value, key) => displayedIncidents.set(key, value));
    }

    async function synchronize(revision) {
        if (!config) {
            const [settings, charges] = await Promise.all(['./config.json', './charge-config.json'].map(path => originalFetch(path)));
            if (!settings.ok || !charges.ok) throw new Error('Die Classic-MDT-Konfiguration fehlt.');
            const chargeConfig = await charges.json();
            if (!chargeConfig.charges || !chargeConfig.violations) throw new Error('Die Classic-Straftaten oder Verkehrsverstöße fehlen.');
            config = { ...await settings.json(), chargeConfig };
        }
        const details = await nui('fivepd:player:getDetails');
        if (!id(details?.User?.Id) || !details.User.AccessFivePD || details.User.FirstLogin) {
            throw new Error('Kein aktives FivePD-Profil. Öffne zuerst das 2.0-MDT (B) und schließe dort die Einrichtung ab.');
        }
        const user = details.User;
        const [organization, records] = await Promise.all([
            departmentSnapshot(user).catch(() => null), recordsOf(user).catch(() => null)
        ]);
        if (generation !== revision || !open) return false;
        player = user;
        activeDepartment = organization?.department;
        displayedRecords.clear();
        if (records) records.records.forEach((value, key) => displayedRecords.set(key, value));
        const volume = Number.isFinite(user.AudioVolume) ? Math.min(1, Math.max(0, user.AudioVolume)) : 1;
        emit('FIVEPD::CalloutManager::loadConfig', { config });
        emit('FIVEPD::InitialDepartmentConfig', { departments: organization?.list || [] });
        emit('FIVEPD::LoadInitialPlayers', { players: organization?.players || [member(user, user.Id)] });
        emit('FIVEPD::Login', {
            user: { ...member(user, user.Id), accountID: user.Id, rank: rank(user.Rank, Boolean(user.Role & 1)), loggedIn: true }, resourceName: resource,
            reports: records?.reports || [], citations: records?.citations || [],
            settings: { radioVolume: volume, emergencyVolume: volume }, department: organization?.department || null,
            enableSignature: config.isSignatureEnabled === true
        });
        initialized = true;
        emit('FIVEPD::Computer::UI', { display: true });
        if (records?.archiveError) toast(records.archiveError);
        else if (!organization || !records) toast('Einige Abteilungs- oder Akten-Daten konnten nicht geladen werden.');
        else document.getElementById('classic-status').hidden = true;
        return true;
    }

    function refreshIncidents(revision) {
        window.clearTimeout(refreshTimer);
        updateIncidents(revision).catch(() => {}).finally(() => {
            if (open && generation === revision) refreshTimer = window.setTimeout(() => refreshIncidents(revision), 8000);
        });
    }

    function hide() {
        ++generation;
        open = false;
        initialized = false;
        player = null;
        activeDepartment = null;
        window.clearTimeout(refreshTimer);
        window.clearTimeout(toastTimer);
        document.getElementById('classic-status').hidden = true;
        for (const callout of displayedIncidents.values()) emit('FIVEPD::CalloutManager::callouts', { event: 'callout::remove', callout });
        displayedIncidents.clear();
        displayedRecords.clear();
        emit('FIVEPD::Computer::UI', { display: false });
        emit('FIVEPD::unload');
    }

    async function close() {
        await mutate('fivepd:classic:close');
        hide();
        window.parent.postMessage({ channel, action: 'closed' }, origin);
    }

    async function updateOrganization(event, body) {
        await mutate(event, body);
        const revision = generation;
        if (open) window.setTimeout(() => {
            if (open && generation === revision) synchronize(revision).catch(error => toast(error.message));
        }, 500);
    }

    const requireId = (value, message = 'Keine gültige Auswahl.') => {
        const result = id(value);
        if (!result) throw new Error(message);
        return result;
    };
    const requiredText = (value, length = 120) => {
        const result = input(value, length);
        if (!result) throw new Error('Ein Pflichtfeld ist leer.');
        return result;
    };
    const requireRight = right => {
        if (!(player.Role & 1) && !(right && player.Rank?.Permission?.[right] === true)) {
            throw new Error('Dafür fehlen dir die FivePD-Rechte.');
        }
    };
    const ownDepartment = value => {
        const department = requireId(activeDepartment?.id, 'Du bist in keiner aktiven Abteilung.');
        if (value !== undefined && id(value) !== department) throw new Error('Dieser Vorgang ist nur in deiner eigenen Abteilung verfügbar.');
        return department;
    };
    const targetMember = value => {
        const target = requireId(userId(value));
        if (!array(activeDepartment?.members).some(entry => entry.id === target)) throw new Error('Das Mitglied gehört nicht zu deiner Abteilung.');
        return target;
    };

    actions.login = () => synchronize(generation);
    actions.logout = close;
    actions.register = () => { throw new Error('Die Profilerstellung erfolgt beim ersten Beitritt im 2.0-MDT (B).'); };
    actions.exitComputerMenu = close;
    actions.onJoinDepartment = data => updateOrganization('fivepd:department:join', { Id: requireId(data.departmentID) });
    actions.leaveDepartment = () => updateOrganization('fivepd:department:leave', {});
    actions.onCreateDepartment = data => {
        requireRight();
        if (data.requiresApplication === true || data.requireApplication === true) throw new Error('Das Bewerbungsverfahren von 1.x ist in Enhanced nicht verfügbar.');
        const callsign = requiredText(data.shortname, 12).toUpperCase();
        if (!/^[A-Z0-9]+$/.test(callsign)) throw new Error('Das Abteilungskürzel darf nur A–Z und 0–9 enthalten.');
        const format = [...callsign].map(Value => ({ Type: 1, Value }));
        format.push({ Type: 0 }, { Type: 3 }, { Type: 3 }, { Type: 3 }, { Type: 3 });
        return updateOrganization('fivepd:department:create', {
            Name: requiredText(data.name ?? data.fullname, 48), Callsign: callsign, CallsignFormat: format,
            MaxUsers: Math.max(1, Math.min(999, id(data.maxMembers ?? data.capacity) || 100))
        });
    };
    actions.kickPlayerFromDepartment = data => {
        requireRight('Kick');
        return updateOrganization('fivepd:department:removeUser', { Id: targetMember(data.license) });
    };
    actions.setPlayerRank = data => {
        requireRight('SetRank');
        const target = targetMember(data.license);
        const rankId = requireId(data.rankID);
        if (!array(activeDepartment?.Ranks).some(entry => entry.ID === rankId)) throw new Error('Dieser Rang gehört nicht zu deiner Abteilung.');
        return updateOrganization('fivepd:player:changeRank', { UserId: target, IdToChange: rankId });
    };
    actions.onDeleteDepartment = data => {
        requireRight();
        return updateOrganization('fivepd:department:delete', { Id: requireId(data.departmentID) });
    };
    actions.deleteRank = data => {
        requireRight('DepartmentManager');
        ownDepartment(data.departmentID);
        const RankId = requireId(data.rankID);
        if (!array(activeDepartment?.Ranks).some(entry => entry.ID === RankId)) throw new Error('Dieser Rang gehört nicht zu deiner Abteilung.');
        return updateOrganization('fivepd:rank:delete', { Id: RankId });
    };
    actions.getRank = () => ({ rank: rank(player.Rank) });
    actions.changeDisplayName = data => updateOrganization('fivepd:classic:record', {
        Action: 'name', Name: requiredText(data.displayName, 125)
    });
    actions.changeCallsign = data => {
        const callsign = requiredText(data.callsign, 24);
        if (!/^[A-Z0-9-]+$/.test(callsign)) throw new Error('Das Rufzeichen darf nur A–Z, 0–9 und Bindestriche enthalten.');
        return updateOrganization('fivepd:player:updateDetails', { Id: player.Id, CallsignFormatValues: [callsign] });
    };

    async function addClassicRecord(kind, data) {
        const result = await mutate('fivepd:classic:record', { Action: 'add', Kind: kind, Record: data });
        if (!reportId(result.Id)) throw new Error('FivePD hat keine gültige Aktennummer zurückgegeben.');
        displayedRecords.set(result.Id, `classic:${kind}`);
        return kind === 'ped' || kind === 'vehicle' ? { citationID: result.Id } : { caseID: result.Id };
    }

    async function deleteClassicRecord(kind, value) {
        const Id = reportId(value);
        if (!Id || displayedRecords.get(Id) !== `classic:${kind}`) {
            throw new Error('Diese Akte gehört nicht zum Classic-Archiv. Verwende dafür das 2.0-MDT.');
        }
        await mutate('fivepd:classic:record', { Action: 'delete', Kind: kind, Id });
        displayedRecords.delete(Id);
    }

    actions.uploadReport = data => addClassicRecord('default', data);
    actions.uploadArrestReport = data => addClassicRecord('arrest', data);
    actions.uploadCitation = data => addClassicRecord(data.ticketType === 'vehicle' ? 'vehicle' : 'ped', data);
    actions.deleteReport = data => deleteClassicRecord(data.type === 'arrest' ? 'arrest' : 'default', data.caseID);
    actions.deleteCitation = data => {
        const set = displayedRecords.get(reportId(data.citationID));
        return deleteClassicRecord(set === 'classic:vehicle' ? 'vehicle' : 'ped', data.citationID);
    };

    async function serviceRequest(cancel, value) {
        if (!Number.isInteger(value) || value < 0 || value > 7) throw new Error('Dieser Dienst ist nicht verfügbar.');
        const result = await nui('fivepd:classic:service', { Service: value, Cancel: cancel }, 13000);
        if (!result || result.Status !== true) throw new Error('FivePD hat den Dienst nicht bestätigt.');
        if (result.Message) toast(result.Message);
    }

    actions.callService = data => serviceRequest(false, data.service);
    actions.cancelService = data => serviceRequest(true, data.service);

    const inModern = {
        onApplicationToDepartment: 'Abteilungsbewerbungen werden in 2.0 über Abteilungsbeitritt und Rollen verwaltet.',
        acceptApplication: 'Abteilungsbewerbungen werden in 2.0 über Abteilungsbeitritt und Rollen verwaltet.',
        onSetAdmin: 'Serverrollen vergibst du im 2.0-MDT.', onRevokeAdmin: 'Serverrollen änderst du im 2.0-MDT.',
        sendAdminCode: 'In Enhanced gibt es keinen Admin-Code. Rechte werden serverseitig vergeben.',
        createNewRank: 'Neue Ränge und ihre Berechtigungen legst du im 2.0-MDT an.',
        saveDepartmentData: 'Abteilungen bearbeitest du im 2.0-MDT.',
        deleteAllReport: 'Sammellöschung ist im Classic-MDT deaktiviert.',
        markMsgRead: 'Alte 1.x-Mitteilungen sind in Enhanced nicht verfügbar.',
        callPlayerBackup: 'Spieler-Verstärkung rufst du über die Enhanced-Disposition.',
        acceptBackup: 'Verstärkung nimmst du über die Enhanced-Disposition an.'
    };

    function legacyResponse(body) {
        return new Response(JSON.stringify(JSON.stringify(body)), { headers: { 'Content-Type': 'application/json' } });
    }

    window.fetch = async (target, options) => {
        const url = new URL(target instanceof Request ? target.url : target, window.location.href);
        const route = url.pathname.startsWith(prefix) ? url.pathname.slice(prefix.length) :
            ['/exitComputerMenu', '/acceptBackup'].includes(url.pathname) ? url.pathname.slice(1) : '';
        if (url.protocol !== 'https:' || url.host !== resource || !route || (options?.method || '').toUpperCase() !== 'POST') {
            return originalFetch(target, options);
        }
        try {
            if (!open || (!initialized && route !== 'exitComputerMenu')) throw new Error('Das Classic-MDT ist nicht angemeldet.');
            if (!actions[route]) throw new Error(Object.hasOwn(inModern, route) ? inModern[route] : 'Dieser Classic-Aufruf wird nicht unterstützt.');
            const data = options.body ? JSON.parse(options.body) : {};
            const result = await actions[route](data && typeof data === 'object' && !Array.isArray(data) ? data : {});
            return legacyResponse({ status: 'successful', ...(result || {}) });
        } catch (error) {
            if (open) toast(error.name === 'AbortError' ? 'Zeitüberschreitung: FivePD hat nicht geantwortet.' : error.message);
            return legacyResponse({ status: 'failed', code: 'unexpected_error' });
        }
    };

    window.addEventListener('message', event => {
        if (event.source !== window.parent || event.origin !== origin || event.data?.channel !== channel) return;
        if (event.data.action === 'close') { hide(); return; }
        if (event.data.action !== 'open' || open) return;
        if (/^[A-Za-z0-9_-]+$/.test(event.data.resource || '')) resource = event.data.resource;
        open = true;
        const revision = ++generation;
        toast('Classic-MDT wird geladen … (Esc zum Schließen)');
        synchronize(revision).then(ok => { if (ok) refreshIncidents(revision); }).catch(error => {
            if (open && revision === generation) toast(error.name === 'AbortError' ? 'FivePD antwortet nicht. Schließe das MDT mit Esc und versuche es erneut.' : error.message);
        });
    });

    window.addEventListener('keydown', event => {
        if (!open || event.key !== 'Escape') return;
        event.preventDefault();
        event.stopImmediatePropagation();
        close().catch(() => toast('Das MDT konnte nicht geschlossen werden. Drücke F3 erneut.'));
    }, true);

    window.addEventListener('load', () => window.parent.postMessage({ channel, action: 'ready' }, origin), { once: true });
})();
