/* Headless test of the actual 1.5.2 bundle with stubbed FiveM NUI callbacks. */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || path.join(path.dirname(process.execPath), '..', 'node_modules', 'playwright'));

const root = path.resolve(process.argv[2] || path.join(__dirname, '..'));
const origin = 'https://cfx-nui-fivepd';
const callbacks = [];
const archive = new Map();
let profile = { Id: 41, Name: 'Officer Fixture', AccessFivePD: true, FirstLogin: false, DepartmentId: 7, Callsign: 'UNIT-41', AudioVolume: 0.6 };
const reply = async (route, value) => route.fulfill({ json: value, headers: { 'Access-Control-Allow-Origin': origin } });
const mime = { '.js': 'application/javascript', '.html': 'text/html', '.css': 'text/css', '.json': 'application/json', '.mp3': 'audio/mpeg', '.png': 'image/png', '.ttf': 'font/ttf' };

async function serve(route) {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin === origin) {
        if (url.pathname === '/') return route.fulfill({ contentType: 'text/html', body: '<!doctype html><link rel="stylesheet" href="/ClassicMdt/ui/host.css"><script defer src="/ClassicMdt/ui/host.js"></script><body></body>' });
        const file = path.resolve(root, '.' + url.pathname);
        if (!file.startsWith(path.join(root, 'ClassicMdt', 'ui') + path.sep) || !fs.existsSync(file)) return route.fulfill({ status: 404 });
        return route.fulfill({ contentType: mime[path.extname(file)] || 'application/octet-stream', path: file });
    }
    if (url.hostname !== 'fivepd') return route.abort();
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: {
        'Access-Control-Allow-Origin': origin, 'Access-Control-Allow-Methods': 'POST', 'Access-Control-Allow-Headers': 'Content-Type'
    } });
    const body = request.postDataJSON();
    const event = url.pathname.slice(1);
    callbacks.push({ event, body });
    let response;
    switch (event) {
        case 'fivepd:player:getDetails': response = { User: profile }; break;
        case 'fivepd:department:getAll': response = [{ Id: 7, Name: 'Los Santos PD' }]; break;
        case 'fivepd:department:get': response = { Id: 7, Name: 'Los Santos PD', Callsign: 'LSPD', DepartmentRanks: [{ Rank: { Id: 12, Name: 'Officer I' } }] }; break;
        case 'fivepd:department:getUsers': response = { Items: [profile, { Id: 42, Name: 'Another Officer', IdentifierLicense: 'do-not-copy' }] }; break;
        case 'fivepd:department:join': response = { Status: true }; break;
        case 'fivepd:variableData:getEntitiesPageable': response = { Items: [] }; break;
        case 'fivepd:incident:getAllActive': response = [{ Id: '51019e44-a54d-44ea-a13c-89e225d35a85', Title: 'Fixture callout', Description: 'Respond', Location: { X: 4, Y: 5, Z: 6 }, Priority: 1 }]; break;
        case 'fivepd:pedHistory:getAllPageable': response = { Items: body.Filters.Firstname === 'Alex' ? [{ Id: 18, Firstname: 'Alex', Lastname: 'Fixture' }] : [] }; break;
        case 'fivepd:pedHistory:get': response = { Id: 18, Firstname: 'Alex', Lastname: 'Fixture', Gender: 0, Birthdate: '1997-08-01T00:00:00', Warrants: ['Test warrant'], Licenses: [{ Type: 0, Status: 2, ExpirationDate: '2030-01-02T00:00:00' }] }; break;
        case 'fivepd:vehicle:getAllPageable': response = { Items: [{ Id: 80, LicensePlate: 'TEST 18' }] }; break;
        case 'fivepd:vehicle:get': response = { Id: 80, LicensePlate: 'TEST 18', Brand: 'Police Cruiser', PedData: { Firstname: 'Alex', Lastname: 'Fixture' }, Documents: [{ Type: 0, Status: 0 }, { Type: 1, Status: 3 }] }; break;
        case 'fivepd:classic:service': response = { Status: true, Message: 'Fixture assistance' }; break;
        case 'fivepd:classic:close': response = { Status: true }; break;
        case 'fivepd:classic:record': {
            if (body.Action === 'list') {
                response = { Status: true, Reports: [...archive.values()].filter(r => r.caseID), Citations: [...archive.values()].filter(r => r.citationID) };
            } else if (body.Action === 'add') {
                const Id = String(archive.size + 1).padStart(32, '9');
                const isCitation = ['ped', 'vehicle'].includes(body.Kind);
                archive.set(Id, { ...body.Record, type: body.Kind, [isCitation ? 'citationID' : 'caseID']: Id, isCompleted: !isCitation });
                response = { Status: true, Id };
            } else {
                response = { Status: archive.delete(body.Id) };
            }
            break;
        }
        default: throw new Error('Unexpected mocked callback: ' + event);
    }
    return reply(route, response);
}

async function main() {
    const edge = path.join(process.env['ProgramFiles(x86)'] || '', 'Microsoft', 'Edge', 'Application', 'msedge.exe');
    const launchOptions = fs.existsSync(edge) ? { executablePath: edge } : {};
    const browser = await chromium.launch({ ...launchOptions, headless: true });
    try {
        const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
        await context.route('**/*', serve);
        await context.addInitScript(() => {
            window.__classicEvents = [];
            window.addEventListener('message', event => { if (event.data?.type) window.__classicEvents.push(event.data); });
        });
        const page = await context.newPage();
        const errors = [];
        page.on('pageerror', error => errors.push(error.message));
        const diagnostics = [];
        page.on('console', message => { if (message.type() === 'error') diagnostics.push(message.text()); });
        await page.goto(origin);
        const opener = () => page.evaluate(() => window.postMessage({ Event: 'fivepd:classic:open', Resource: 'fivepd' }, location.origin));
        await opener();
        await page.waitForSelector('#fivepd-classic-frame');
        const frame = await (await page.$('#fivepd-classic-frame')).contentFrame();
        const event = async (type, index = 0) => {
            await frame.waitForFunction(([key, n]) => window.__classicEvents.filter(event => event.type === key).length > n, [type, index]);
            return frame.evaluate(([key, n]) => window.__classicEvents.filter(event => event.type === key)[n], [type, index]);
        };
        const call = (action, data) => frame.evaluate(async ([action, data]) => {
            const response = await fetch(`https://fivepd/FivePD::CalloutManager::${action}`, {
                method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data)
            });
            return JSON.parse(await response.json());
        }, [action, data]);

        const login = await event('FIVEPD::Login');
        assert.equal(login.user.username, 'Officer Fixture');
        assert.equal(login.department.Ranks[0].Name, 'Officer I');
        assert.ok(!JSON.stringify(login).includes('do-not-copy'));
        assert.equal((await event('FIVEPD::LoadInitialPlayers')).players.length, 2);
        assert.ok((await event('FIVEPD::CalloutManager::loadConfig')).config.chargeConfig.charges);
        assert.equal((await event('FIVEPD::CalloutManager::callouts')).callout.name, 'Fixture callout');
        assert.equal(await frame.locator('#root').evaluate(element => element.children.length > 0), true);
        await frame.waitForFunction(() => document.getElementById('root').firstElementChild?.style.display === 'block');
        const visibleText = await frame.locator('body').innerText();
        assert.ok(visibleText.trim().length > 20, `Original React UI did not render: ${visibleText.slice(0, 500)}; ${diagnostics.join('; ')}`);
        assert.equal((await call('searchPed', { firstname: 'Alex', lastname: 'Fixture' })).status, 'successful');
        assert.equal((await event('pedcheck')).DriverLicense.Status, 3);
        assert.equal((await call('searchPed', { firstname: 'Missing', lastname: 'Fixture' })).status, 'successful');
        assert.equal((await event('pedcheck', 1)).invalid, true);
        assert.equal((await call('searchVehicle', { licensePlate: ' test 18 ' })).status, 'successful');
        assert.equal((await event('vehiclecheck')).Insurance, 2);
        const record = await call('uploadReport', { report: 'Saved report', location: 'Police station' });
        assert.equal(record.status, 'successful');
        const citation = await call('uploadCitation', { ticketType: 'vehicle', name: 'Alex Fixture', violations: ['Speeding'], amount: 20 });
        assert.equal(citation.status, 'successful');
        assert.equal(await archive.get(citation.citationID).type, 'vehicle');
        assert.equal((await call('deleteCitation', { citationID: citation.citationID })).status, 'successful');
        assert.equal((await call('callService', { service: 0 })).status, 'successful');
        assert.equal((await call('cancelService', { service: 0 })).status, 'successful');
        assert.equal((await call('sendAdminCode', { adminCode: 'not-a-credential' })).status, 'failed');
        assert.equal((await call('deleteAllReport', {})).status, 'failed');
        assert.ok(!callbacks.some(request => 'adminCode' in request.body));
        await frame.locator('body').press('Escape');
        await page.waitForSelector('#fivepd-classic-frame', { state: 'hidden' });
        await opener();
        assert.equal((await event('FIVEPD::Login', 1)).reports[0].caseID, record.caseID);
        assert.equal((await call('deleteReport', { type: 'default', caseID: record.caseID })).status, 'successful');
        await frame.locator('body').press('Escape');
        await page.waitForSelector('#fivepd-classic-frame', { state: 'hidden' });
        profile = { ...profile, FirstLogin: true };
        await opener();
        await frame.waitForFunction(() => document.getElementById('classic-status').innerText.includes('Einrichtung'));
        assert.equal(await frame.evaluate(() => window.__classicEvents.filter(event => event.type === 'FIVEPD::Login').length), 2);
        assert.deepEqual(errors, []);
        console.log('Classic MDT browser checks passed: original React UI, profile gate, department, calls, both searches, archive, assistance, safe refusals and Escape.');
    } finally { await browser.close(); }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
