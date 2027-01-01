// The server controls the wait. Start sampling only after the whole request
// has arrived, then time from releasing the response to Swift's completion.
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {readFileSync, readdirSync, readlinkSync} from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import http2 from 'node:http2';
import net from 'node:net';
import {createInterface} from 'node:readline';
import {setTimeout as hold} from 'node:timers/promises';

const [bin, key, mode] = process.argv.slice(2);
const tls = {key: readFileSync(key), cert: readFileSync(process.env.TEST_CA)};
const requests = new Map(), connections = new Set();
let count = 0, failed = false;
function check(ok, message) {
    if (!ok) failed = true;
    console.log(ok ? 'PASS' : 'FAIL', mode, message);
}

async function listen(server, port = 0) {
    server.listen(port, '127.0.0.1');
    await once(server, 'listening');
    return server.address().port;
}

async function serve(req, res) {
    let bytes = 0;
    for await (const piece of req) bytes += piece.length;
    if (req.url === '/example') {
        connections.add(req.socket);
        await hold(1000);
        return res.end('ok');
    }
    if (req.url === '/stress') {
        count++;
        res.setHeader('Connection', 'close');
        return res.end('ok');
    }
    if (req.url.startsWith('/redirect/')) {
        res.writeHead(302, {Location: 'http://localhost:' + target + req.url.slice(9)});
        return res.end();
    }
    const deliver = requests.get(req.url);
    assert.ok(deliver, 'unexpected request ' + req.url);
    deliver({req, res, bytes});
}

const port = await listen(http.createServer(serve));
const target = await listen(http.createServer(serve));
const secure = await listen(https.createServer(tls, serve));
const h2 = await listen(http2.createSecureServer({...tls, allowHTTP1: true}, serve));
const origin = 'http://127.0.0.1:' + port;
const url = p => 'https://127.0.0.1:' + p;
const example = spawn(bin + '/net', [origin + '/example'], {stdio: 'inherit', timeout: 20000});
check((await once(example, 'exit'))[0] === 0 && connections.size === 1, 'GET, small and large POST, reused GET');

const child = spawn(bin + '/requests', [], {stdio: ['pipe', 'pipe', 'inherit']});
const pending = new Map();
child.on('exit', code => {
    if (code !== 0 || pending.size) throw Error('client exited with ' + code + ', waiting for ' + [...pending.keys()]);
});
let sequence = 0;
function answer(id) {
    const timer = setTimeout(() => { throw Error('stalled: ' + id); }, id === 'stress' ? 60000 : 15000);
    return new Promise(resolve => pending.set(id, values => {
        clearTimeout(timer);
        pending.delete(id);
        resolve(values);
    }));
}
const ready = answer('ready');
createInterface({input: child.stdout}).on('line', line => {
    const [id, ...args] = line.split(' ');
    assert.ok(pending.has(id), 'unexpected reply ' + line);
    pending.get(id)(args.map(Number));
});
const [http2Enabled] = await ready;

function command(name, ...args) {
    const id = name === 'stress' ? name : String(++sequence);
    const result = answer(id);
    child.stdin.write([name, id, ...args].join(' ') + '\n');
    return {id, result};
}

function start(base = origin, session = 'one', bytes = 0) {
    const path = '/hold-' + ++sequence;
    const arrived = new Promise(resolve => requests.set(path, resolve));
    const {id, result} = command('start', session, base + path, ...(bytes ? [bytes] : []));
    const waiting = Promise.race([arrived, result.then(code => { throw Error('ended before request ' + path + ': ' + code); })]);
    return {id, result, waiting, path};
}

async function release(jobs) {
    const held = await Promise.all(jobs.map(j => j.waiting));
    const time = performance.now();
    for (const {res} of held) res.end('ok');
    for (const job of jobs) assert.deepEqual(await job.result, [200, 1]);
    return performance.now() - time;
}

async function sample(milliseconds) {
    const [before] = await command('sample').result;
    const start = performance.now();
    // Only the artificial server hold is timed. Arrival, completion, session
    // invalidation and source disposal all signal their own events.
    await hold(milliseconds);
    const [after, live] = await command('sample').result;
    return {elapsed: performance.now() - start, cpu: (after - before) / 1e6, live};
}

function descriptors() {
    const base = '/proc/' + child.pid + '/fd';
    // Node uses Unix socket pairs for the child's standard I/O.
    return readdirSync(base).filter(fd => Number(fd) > 2).map(fd => readlinkSync(base + '/' + fd));
}

const initial = new Set(descriptors());
const idle = await sample(500);
const baseline = 100 * idle.cpu / idle.elapsed;
check(baseline < 10 && idle.live === 0, 'idle ' + baseline.toFixed(2) + '%');
async function measure(label, jobs, milliseconds = 500) {
    await Promise.all(jobs.map(j => j.waiting));
    const {cpu, elapsed, live} = await sample(milliseconds);
    const delay = await release(jobs);
    const percent = 100 * cpu / elapsed;
    check(live > 0 && percent < 10 && percent < baseline + 8 && delay < 250,
          label + ': cpu ' + percent.toFixed(2) + '%, sources ' + live + ', delivery ' + delay.toFixed(2) + ' ms');
}

const first = start();
await measure('new', [first]);
const upload = start(origin, 'one', 200000);
assert.equal((await upload.waiting).bytes, 200000);
assert.ok((await first.waiting).req.socket === (await upload.waiting).req.socket);
await measure('upload on reused connection', [upload]);
await measure('redirect to another host', [start(origin + '/redirect', 'redirect')]);
await measure('eight requests, two sessions', Array.from({length: 8}, (_, i) => start(origin, 'parallel' + i % 2)));
await measure('HTTPS', [start(url(secure), 'tls')]);
if (http2Enabled) {
    const job = start(url(h2), 'h2');
    assert.equal((await job.waiting).req.httpVersionMajor, 2);
    await measure('HTTP/2', [job]);
    const parallel = Array.from({length: 4}, () => start(url(h2), 'h2', 200000));
    await measure('HTTP/2 parallel uploads', parallel);
} else console.log('HTTP/2 unavailable in libcurl');

let time = 0, processor = 0, longest = 0;
for (let i = 0; i < 50; i++) {
    const job = start(origin, 'poll');
    const {res} = await job.waiting;
    res.setHeader('Connection', 'close');
    const {cpu, elapsed} = await sample(60);
    time += elapsed;
    processor += cpu;
    longest = Math.max(longest, await release([job]));
}
check(processor < 0.10 * time && longest < 250, '50 polls: cpu ' + (100 * processor / time).toFixed(2) +
      '%, worst delivery ' + longest.toFixed(2) + ' ms');

const paused = start();
await paused.waiting;
child.stdin.write('pause ' + paused.id + '\n');
const pause = await sample(250);
// Foundation may restart the GET on resume. Answer either transport.
requests.set(paused.path, ({res}) => res.end('ok'));
child.stdin.write('resume ' + paused.id + '\n');
const resumed = await release([paused]);
check(pause.cpu < 0.1 * pause.elapsed && resumed < 250, 'pause, resume and deliver');

const waiting = start();
await waiting.waiting;
child.stdin.write('cancel ' + waiting.id + '\n');
assert.equal((await waiting.result)[0], -999);
const handshake = net.createServer();
const tlsPort = await listen(handshake);
const accepted = once(handshake, 'connection');
const connecting = command('start', 'opening', url(tlsPort) + '/opening');
const [socket] = await accepted;
await once(socket, 'data'); // ClientHello arrived, no handshake reply.
child.stdin.write('cancel ' + connecting.id + '\n');
assert.equal((await connecting.result)[0], -999);
socket.destroy();
handshake.close();
check(true, 'cancel during connection and response wait');

const network = http.createServer(serve);
const address = await listen(network);
const endpoint = 'http://127.0.0.1:' + address;
const lost = start(endpoint, 'network');
const peer = (await lost.waiting).req.socket;
const offline = once(network, 'close');
network.close();
peer.destroy();
await offline;
assert.ok((await lost.result)[0] < 0);
assert.ok((await command('start', 'network', endpoint + '/offline').result)[0] < 0);
await listen(network, address);
await measure('same session after peer closure and outage', [start(endpoint, 'network')]);

async function close() {
    const [made, left] = await command('close').result;
    const fds = descriptors();
    const sockets = fds.filter(f => f.startsWith('socket:') && !initial.has(f)).length;
    if (sockets) console.log('open before', [...initial], 'after', fds);
    check(made > 0 && left === 0 && sockets === 0, 'sources created ' + made + ', live ' + left +
          ', descriptors ' + fds.length + ', sockets ' + sockets);
    return fds.length;
}

const base = await close();
// Closing a cached TLS connection can call back into a session in deinit.
if (http2Enabled) {
    for (let run = 0; run < 5; ++run) {
        await release([start(url(h2), 'closing')]);
        assert.ok(await close() <= base);
    }
}
const runs = Number(process.env.STRESS_RUNS ?? 1);
for (let i = 0; i < runs; ++i) {
    count = 0;
    const [done, made, left] = await command('stress', origin + '/stress', 3000).result;
    const remaining = await close();
    check(count === 9000 && done === count && left === 0 && remaining <= base,
          'stress ' + (i + 1) + '/' + runs + ': ' + done + ' replies, ' + made + ' sources, ' + remaining + ' descriptors');
}
child.stdin.end();
assert.equal((await once(child, 'exit'))[0], 0);
process.exit(failed ? 1 : 0);
