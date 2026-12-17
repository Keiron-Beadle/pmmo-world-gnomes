// Run with: node --test tests/garden.test.mjs
// Joins the real server and client scripts through a mock engine. It checks the
// documented limits on every tick but cannot prove the real engine agrees.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { run, toTable, fromTable, Table, pairs, ipairs, math, meter } from './luau.mjs';

const root = new URL('../', import.meta.url);
const read = path => readFileSync(new URL(path, root), 'utf8');
const json = path => JSON.parse(read(path));
const HZ = 60, bytes = s => Buffer.byteLength(s), ID = /^[A-Za-z0-9_-]{1,64}$/;
const CLIENT = ['scripts/shared/rules.luau', 'scripts/client/garden.luau'];
const [GATHER, AIM, CHARGE, FLY, SETTLE, OVER] = [1, 2, 3, 4, 5, 6];
const most = { calls: 0, statements: 0, work: 0 };

function checkFields(fields, where) {
  assert.ok(Object.keys(fields).length <= 12, `${where} has ${Object.keys(fields).length} fields`);
  for (const [k, v] of Object.entries(fields)) {
    assert.match(k, ID);
    if (typeof v === 'string') assert.ok(bytes(v) <= 128, `${where}.${k}`);
    else if (typeof v === 'number') assert.ok(Number.isFinite(v) && Math.abs(v) < (where === 'view' ? 2 ** 30 : 1e12), `${where}.${k} = ${v}`);
    else assert.equal(typeof v, 'boolean', `${where}.${k}`);
    if (where === 'view' && typeof v === 'number') assert.ok(Number.isInteger(v) && v >= 0, `${k} = ${v}`);
  }
}
function makeHooks() {
  const events = {};
  return {
    table: toTable({ Add(event, id, fn) { (events[event] ??= new Map()).set(id, fn); } }),
    fire(event, ...args) { for (const fn of events[event]?.values() ?? []) { const r = fn(...args); if (r !== undefined) return r; } },
  };
}

class Client {
  constructor() {
    this.hooks = makeHooks(); this.view = toTable({ data: {}, items: {}, saved: {}, now: 0, width: 1220, height: 645 }); this.drawn = [];
    const op = (kind, at, color, text) => {
      at.forEach(x => assert.ok(Number.isFinite(x), `bad number in ${kind}`));
      assert.match(color, /^([0-9a-f]{6}|[0-9a-f]{8})$/);
      this.drawn.push({ kind, at, color, text });
    };
    const draw = toTable({
      rect(x, y, w, h, c) { assert.ok(w >= 0 && h >= 0, `rect ${w} x ${h}`); op('rect', [x, y, w, h], c); },
      circle(x, y, r, c) { assert.ok(r >= 0, `radius ${r}`); op('circle', [x, y, r], c); },
      text(x, y, t, s, c) { assert.equal(typeof t, 'string'); op('text', [x, y, s], c, t); },
    });
    const globals = { shared: new Table(), view: this.view, draw, hook: this.hooks.table, math: toTable(math) };
    this.tokens = CLIENT.reduce((n, f) => n + run(read(f), globals, { client: true }), 0);
  }
  frame() {
    this.drawn = [];
    for (const [event, arg] of [['Update', 1 / HZ], ['Draw']]) {
      meter.statements = 0; this.hooks.fire(event, arg);
      most.statements = Math.max(most.statements, meter.statements);
      assert.ok(meter.statements <= 1024, `${meter.statements} statements in ${event}`);
    }
    most.calls = Math.max(most.calls, this.drawn.length);
    assert.ok(this.drawn.length <= 64, `${this.drawn.length} draw calls, turn ${this.view.get('data').get('turn') % 8}`);
    return this.drawn;
  }
}

// What a client knows after reading every view so far, decoded a second time here.
function decode(p) {
  const v = p.view, s = p.seen ??= { gnomes: [], hp: [], land: [] };
  if (v.turn === undefined) return p.seen = undefined;
  let t = v.turn; const take = n => { const r = t % n; t = Math.floor(t / n); return r; };
  Object.assign(s, { phase: take(8), active: take(8), weapon: take(4), slot: take(8), wind: take(32) - 16, round: take(2), power: take(64) * 2, me: t, banner: v.banner, tag: v.tag, boom: v.boom });
  s.hp[s.slot] = v.label; s.team = Math.floor(s.active / 2) + 1; s.serial = v.speed % 8;
  for (let i = 0; i < 4; i++) { const g = v[`t${i + 1}`], r = Math.floor(g / 2); s.gnomes[i * 2 + g % 2] = { x: r % 1024, y: Math.floor(r / 1024) % 512, face: Math.floor(r / 2 ** 19) }; }
  const c = Math.floor(v.land / 32); s.land[v.land % 32] = { x: c % 1024, y: Math.floor(c / 1024) % 512, r: Math.floor(c / 2 ** 19) };
  s.alive = s.gnomes.filter(g => g.y > 0).length;
  s.craters = s.land.slice(4).filter(c => c?.r > 0).length;
}

export class Game {
  // net: send a view to the client every this many ticks. draw: run the client at all.
  constructor({ offset = 0, net = 1, draw = true } = {}) {
    this.tick = 0; this.net = net; this.draw = draw; this.players = []; this.entities = new Map(); this.hooks = makeHooks(); this.ids = 0;
    const spawn = id => {
      assert.match(id, ID);
      const e = toTable({ id }); e.data = new Map();
      e.set('set', (_, name, v) => { const f = fromTable(v); checkFields(f, name); e.data.set(name, f); });
      e.set('has', (_, name) => e.data.has(name));
      this.entities.set(id, e);
      return e;
    };
    const ecs = toTable({ now: () => 1797000000 + offset, find: id => this.entities.get(id), spawn });
    this.binds = {};
    const shared = new Table(), input = toTable({ bind: (k, r) => { assert.match(k, /^[1-90BCEFGHIJKLNOPRTUXYZ]$/); assert.ok(!(k in this.binds)); this.binds[k] = r; } });
    run(read(CLIENT[0]), { shared });
    run(read('scripts/server/garden.luau'), { shared, ecs, HZ, hook: this.hooks.table, pairs, ipairs, math: toTable(math), input, tonumber: Number });
    this.hooks.fire('Start');
  }
  guard(fn) { meter.work = 0; const r = fn(); most.work = Math.max(most.work, meter.work); assert.ok(meter.work < 8000, `${meter.work} loop turns and calls`); return r; }
  join(name) { const p = { id: ++this.ids, name, view: {}, client: new Client() }; this.players.push(p); return p; }
  quit(p) { this.players = this.players.filter(o => o !== p); }
  press(p, key) {
    assert.ok(key in this.binds, key);
    const entity = this.binds[key] ? this.entities.get('table') : undefined;
    this.guard(() => this.hooks.fire('Input', toTable({ id: p.id, name: p.name }), key, entity));
  }
  step(n = 1) {
    while (n-- > 0) {
      this.tick++;
      const snaps = this.players.map(p => toTable({ id: p.id, x: 0, z: 0, hp: 100, seated: false }));
      this.blocked = this.guard(() => this.hooks.fire('Step', this.tick, toTable(snaps), new Table()));
      this.players.forEach((p, i) => {
        p.view = fromTable(snaps[i]).view; checkFields(p.view, 'view'); decode(p);
        if (!this.draw) return;
        if (this.tick % this.net === 0) p.client.view.set('data', toTable(p.view));
        p.client.frame();
      });
    }
  }
  until(p, test, seconds = 40) { for (let i = 0; i < seconds * HZ; i++) { if (test(p.seen)) return; this.step(); } assert.fail(`waited ${seconds} s in phase ${p.seen?.phase}: ${test}`); }
  // Seats everyone, starts, and waits for the gnomes to land.
  begin(...names) { const all = names.map(n => this.join(n)); all.forEach(p => this.press(p, 'E')); this.step(2); this.press(all[0], 'F'); this.step(90); return all; }
  who(all) { return all[all[0].seen.team - 1]; }
  shoot(p, power) { this.press(p, 'F'); this.until(p, s => s.power >= power || s.phase !== CHARGE, 4); this.press(p, 'F'); this.step(); }
  nextTurn(p) { this.until(p, s => s.phase === SETTLE || s.phase === OVER); this.until(p, s => s.phase !== SETTLE); this.step(20); }
}
const texts = p => p.client.frame().filter(d => d.text).map(d => d.text);

test('sit down, start alone, and the computer takes its turns', () => {
  const g = new Game(), p = g.join('Ana');
  g.step(); assert.match(p.view.lobby, /Play/);
  assert.equal(p.client.drawn.length, 0, 'nothing covers the lobby');
  p.client.view.set('target', toTable({ id: 'table', distance: 1, WarTable: { open: true } }));
  assert.equal(texts(p)[0], p.view.lobby);
  g.press(p, 'F'); g.step(); assert.match(p.view.lobby, /Play/);
  g.press(p, 'E'); g.step(90);
  assert.equal(p.seen.phase, GATHER); assert.match(p.view.tag, /^Here: Ana\./); assert.equal(g.blocked, undefined);
  assert.equal(p.seen.land.slice(0, 4).filter(h => h.r > 0).length, 4);
  g.press(p, 'F'); g.step(90);
  assert.equal(p.seen.phase, AIM); assert.equal(p.seen.alive, 4); assert.equal(g.blocked, true); assert.equal(p.seen.me, 1);
  const shots = { 1: 0, 2: 0 };
  for (let i = 0; i < 6 && p.seen.phase !== OVER; i++) {
    const team = p.seen.team, from = g.tick;
    if (team === 1) g.shoot(p, 30);
    g.nextTurn(p); shots[team]++;
    if (team === 2) assert.ok(g.tick - from < 20 * HZ, 'the computer does not wait for the clock');
  }
  assert.ok(shots[1] && shots[2]);
  g.press(p, 'X'); g.step(); assert.match(p.view.lobby, /Play/); assert.equal(g.blocked, undefined);
});

test('teams and their gnomes take turns, and the clock moves the game on', () => {
  const g = new Game({ offset: 5 }), all = g.begin('Ana', 'Bo', 'Cy'), order = [];
  assert.equal(all[0].seen.alive, 6);
  for (let i = 0; i < 6; i++) {
    const s = all[0].seen; order.push(s.active);
    assert.equal(s.banner, `${['Ana', 'Bo', 'Cy'][s.team - 1]}:  Beetroot Bomb`);
    const from = g.tick; g.until(all[0], s => s.phase === SETTLE); g.until(all[0], s => s.phase === AIM);
    assert.ok(g.tick - from > 28 * HZ && g.tick - from < 32 * HZ); g.step(2);
  }
  assert.equal(new Set(order).size, 6, `${order}`);
  const teams = order.map(a => Math.floor(a / 2));
  for (let i = 1; i < 6; i++) assert.equal(teams[i], (teams[i - 1] + 1) % 3);
  assert.equal(all[0].seen.active, order[0]);
});

test('only the player whose turn it is can act; walking, hopping and aiming work', () => {
  const g = new Game({ offset: 2 }), all = g.begin('Ana', 'Bo'), p = g.who(all), other = all.find(o => o !== p);
  const me = () => ({ ...p.seen.gnomes[p.seen.active] });
  let from = me(); g.press(other, 'L'); g.press(other, 'F'); g.step(20);
  assert.deepEqual(me(), from); assert.equal(p.seen.phase, AIM);
  let walked = 0;
  for (let i = 0; i < 25; i++) { const x = me().x, way = i % 2; g.press(p, 'JL'[way]); g.step(6); if (Math.abs(me().x - x) > 5) walked++; assert.equal(me().face, way); }
  assert.ok(walked >= 14 && walked <= 16, `${walked} steps before running out`);
  from = me(); g.press(p, 'U'); g.step(20); assert.ok(Math.abs(me().y - from.y) < 2, 'too tired to hop');
  const up = () => Math.floor(Math.floor(p.view.speed / 8) / 2048) - 1024;
  const flat = up(); for (let i = 0; i < 3; i++) g.press(p, 'I'); g.step(); assert.ok(up() > flat);
  for (let i = 0; i < 40; i++) g.press(p, 'K'); g.step(); assert.ok(up() < 0);
  for (const k of '321') { g.press(p, k); g.step(); assert.equal(p.seen.weapon, +k); }
  g.nextTurn(p); g.nextTurn(p);
  from = { ...p.seen.gnomes[p.seen.active] }; const b = g.who(all); g.press(b, 'U'); g.step(25);
  assert.ok(p.seen.gnomes[p.seen.active].y > from.y + 10 || p.seen.team !== all.indexOf(b) + 1, 'hop');
});

test('beetroot bomb: crater, shared damage and knockback', () => {
  const g = new Game({ offset: 3 }), all = g.begin('Ana', 'Bo'), p = g.who(all), i = p.seen.active;
  for (let n = 0; n < 20; n++) g.press(p, 'K');
  const before = { ...p.seen.gnomes[i] };
  g.shoot(p, 4); assert.equal(p.seen.phase, FLY); assert.equal(p.seen.banner, 'Beetroot Bomb!');
  g.until(p, s => s.phase === SETTLE, 4); let flew = 0, tags = new Set();
  g.until(p, s => { flew = Math.max(flew, Math.hypot(s.gnomes[i].x - before.x, s.gnomes[i].y - before.y)); if (s.tag) tags.add(s.tag); return s.phase !== SETTLE; });
  g.step(100);
  assert.equal(p.seen.craters, 1); assert.equal(p.seen.land.find((c, s) => s > 3 && c.r > 0).r, 38);
  assert.ok(flew > 15, `thrown ${flew}`);
  const lost = 100 - p.seen.hp[i]; assert.ok(lost >= 10 || p.seen.gnomes[i].y === 0, `lost ${lost}`);
  if (lost < 100 && tags.size) assert.ok([...tags].some(t => /^-\d+$/.test(t)));
});

test('turnip timer: bounces, counts down and bursts after three seconds', () => {
  let burst = 0, bounced = 0;
  for (let offset = 0; offset < 12; offset++) {
    const g = new Game({ offset, draw: offset < 3 }), all = g.begin('Ana', 'Bo'), p = g.who(all);
    g.press(p, '2'); for (let n = 0; n < 6; n++) g.press(p, 'I');
    g.shoot(p, 12); const serials = new Set(), tags = new Set(), from = g.tick, round = p.seen.round;
    g.until(p, s => { serials.add(s.serial); if (s.phase === FLY) tags.add(s.tag); return s.phase !== FLY; }, 5);
    const time = (g.tick - from) / HZ; g.step(90);
    if (serials.size > 1) bounced++;
    if (p.seen.craters === 1) { burst++; assert.ok(Math.abs(time - 3) < 0.1, `${time} s`); assert.deepEqual([...tags], ['3', '2', '1']); }
    assert.equal(round, p.seen.round);
  }
  assert.ok(burst >= 6 && bounced >= 6, `${burst} burst, ${bounced} bounced`);
});

test('leaf blower: pushes a close neighbor, no crater, no effect on far ones', () => {
  let pushed = 0;
  for (let offset = 0; offset < 40 && pushed < 3; offset++) {
    const g = new Game({ offset, draw: false }), all = g.begin('Ana', 'Bo', 'Cy', 'Di'), p = g.who(all), me = p.seen.active, a = p.seen.gnomes[me];
    const j = p.seen.gnomes.findIndex((o, i) => i !== me && Math.abs(o.x - a.x) < 80 && Math.abs(o.x - a.x) > 20 && Math.abs(o.y - a.y) < 35);
    if (j < 0) continue;
    const b = { ...p.seen.gnomes[j] }, way = b.x > a.x ? 1 : -1;
    if (p.seen.gnomes.some((o, i) => i !== j && i !== me && Math.abs(o.x - a.x) < 110)) continue;
    g.press(p, way > 0 ? 'L' : 'J'); g.step(20);
    g.press(p, '3'); g.press(p, 'F'); g.step(25);
    assert.ok((p.seen.gnomes[j].x - b.x) * way > 40 || p.seen.gnomes[j].y === 0); pushed++;
    g.until(p, s => s.phase === AIM || s.phase === OVER); g.step(120);
    assert.equal(p.seen.craters, 0);
    assert.ok(p.seen.gnomes[j].y === 0 || p.seen.hp[j] <= 85);
    p.seen.gnomes.forEach((o, i) => { if (i !== j && i !== me) assert.equal(p.seen.hp[i], '100'); });
  }
  assert.ok(pushed >= 2, `${pushed} pushes`);
});

test('walking off into the pond drowns a gnome and ends the turn', () => {
  const g = new Game({ offset: 1 }), all = g.begin('Ana', 'Bo'), p = all[0];
  let drowned = false;
  for (let turn = 0; turn < 12 && !drowned; turn++) {
    const q = g.who(all), i = p.seen.active;
    for (let n = 0; n < 20 && p.seen.phase === AIM; n++) { g.press(q, n % 5 === 4 ? 'U' : 'L'); g.step(13); }
    g.until(p, s => s.phase === SETTLE || s.phase === OVER); g.step(4);
    if (p.seen.gnomes[i].y === 0) { drowned = true; assert.equal(Math.floor(p.seen.boom / 4) % 8, 4, 'splash'); }
    else g.nextTurn(p);
  }
  assert.ok(drowned);
});

test('the computer beats a player who never moves, then a rematch starts clean', () => {
  let games = 0;
  for (let offset = 0; offset < 4; offset++) {
    const g = new Game({ offset, net: 3 }), [p] = g.begin('Ana');
    let turns = 0; while (p.seen.phase !== OVER && turns < 80) { g.nextTurn(p); turns++; }
    if (p.seen.banner === 'Old Mossbeard wins!') games++;
    assert.equal(p.seen.phase, OVER, `still going after ${turns} turns`);
    assert.ok(texts(p).includes(p.seen.banner)); assert.equal(g.blocked, undefined);
    const round = p.seen.round; g.press(p, 'F'); g.step(130); g.until(p, s => s.phase === AIM);
    assert.equal(p.seen.phase, AIM); assert.notEqual(p.seen.round, round); assert.ok(p.seen.craters <= 1);
  }
  assert.ok(games >= 3, `computer won ${games} of 4`);
});

test('leaving or disconnecting mid-turn passes the turn and can end the battle', () => {
  for (const how of ['press', 'quit']) {
    const g = new Game({ offset: 7 }), all = g.begin('Ana', 'Bo', 'Cy'), p = g.who(all), [a, b] = all.filter(o => o !== p);
    g.press(p, 'F'); g.step(5);
    how === 'press' ? g.press(p, 'X') : g.quit(p);
    g.step(); assert.equal(a.seen.phase, SETTLE); g.step(90);
    assert.equal(a.seen.alive, 4); assert.notEqual(g.who([a]), p); assert.equal(a.seen.phase, AIM);
    if (how === 'press') { g.press(p, 'E'); g.step(90); assert.equal(p.seen.alive, 4, 'can come back to watch'); g.press(p, 'X'); }
    g.quit(b); g.step(200);
    assert.equal(a.seen.phase, OVER); assert.equal(a.seen.banner, `${a.name} wins!`);
    g.quit(a); g.step(2);
    const late = g.join('Late'); g.step(); assert.match(late.view.lobby, /Play/);
  }
});

test('late arrivals watch, then play the rematch', () => {
  const g = new Game({ offset: 4, net: 3 }), all = g.begin('Ana', 'Bo'), w = g.join('N'.repeat(40));
  g.step(); assert.match(w.view.lobby, /Watch/);
  g.press(w, 'E'); g.step(150);
  assert.equal(w.seen.me, 0); assert.equal(w.seen.alive, 4); g.press(w, 'F'); g.step(2); assert.equal(w.seen.phase, AIM);
  g.quit(all[1]); g.until(all[0], s => s.phase === OVER); g.press(w, 'F'); g.step(60);
  assert.equal(w.seen.me, 2); assert.ok(/^(Ana|Player 3):  /.test(w.seen.banner));
});

test('the screen agrees with the server on gnomes and craters', () => {
  const g = new Game({ offset: 6, net: 3 }), all = g.begin('Ana', 'Bo', 'Cy', 'Di'), p = all[0];
  for (let turn = 0; turn < 14 && p.seen.phase !== OVER; turn++) {
    g.shoot(g.who(all), 20 + turn * 4); g.nextTurn(p); if (p.seen.phase === OVER) break;
    g.step(150);
    const s = 1.22, beards = p.client.drawn.filter(d => d.color === 'f7f1e3');
    assert.equal(beards.length, p.seen.alive);
    for (const n of p.seen.gnomes.filter(n => n.y > 0)) assert.ok(beards.some(d => Math.hypot(d.at[0] / s - n.x, (645 - d.at[1]) / s - 13 - n.y) < 2), `gnome at ${n.x}, ${n.y}`);
    assert.equal(p.client.drawn.filter(d => d.kind === 'circle' && d.color === '74b48e').length, 2 + p.seen.craters);
    assert.ok(p.client.drawn.filter(d => /^\d+$/.test(d.text)).length >= p.seen.alive);
  }
  assert.ok(p.seen.craters >= 3);
});

test('a shot on the screen moves smoothly and ends where it bursts', () => {
  const g = new Game({ offset: 8 }), all = g.begin('Ana', 'Bo'), p = g.who(all), s = 1.22;
  for (let n = 0; n < 5; n++) g.press(p, 'I'); g.shoot(p, 60);
  let last, longest = 0, frames = 0;
  g.until(p, v => {
    const beet = p.client.drawn.find(d => d.color === '8e2457');
    if (v.phase === FLY && beet) { if (last) longest = Math.max(longest, Math.hypot(beet.at[0] - last.at[0], beet.at[1] - last.at[1])); last = beet; frames++; }
    return v.phase !== FLY;
  });
  assert.ok(frames > 30 && longest / s < 12, `${frames} frames, longest jump ${longest / s}`);
  const b = Math.floor(p.seen.boom / 32);
  if (Math.floor(p.seen.boom / 4) % 8 === 0) assert.ok(Math.hypot(last.at[0] / s - b % 1024, (645 - last.at[1]) / s - Math.floor(b / 1024)) < 16);
});

test('sixteen players mashing keys never cause an error or pass a limit', () => {
  let seed = 9; const rnd = n => (seed = seed * 48271 % 2147483647) % n;
  const phases = new Set(); let crowdedMax = 0;
  for (const keys of ['EFFFFFFJLIKU123', 'EEEFFFFFJLIKU123X']) {
    const g = new Game({ offset: 11, net: 2 }); for (let i = 0; i < 16; i++) g.join(`P${i}`);
    const watcher = g.players[0]; g.draw = false;
    for (let i = 0; i < 9000; i++) {
      g.press(g.players[rnd(16)], keys[rnd(keys.length)]);
      if (rnd(1500) === 0) { g.quit(g.players[1 + rnd(15)]); g.join(`Q${i}`); }
      g.step();
      watcher.client.view.set('data', toTable(watcher.view)); watcher.client.frame(); // one screen is enough
      if (watcher.seen) { phases.add(watcher.seen.phase); if (watcher.seen.alive === 8) crowdedMax = Math.max(crowdedMax, watcher.seen.craters); }
      if (!watcher.seen) g.press(watcher, 'E');
    }
  }
  assert.deepEqual([...phases].sort(), [1, 2, 3, 4, 5, 6]);
  assert.ok(crowdedMax >= 3);
});

test('the fullest possible screen in every phase stays within 64 draw calls', () => {
  // alive gnomes -> craters, the same cap as regrow() on the server.
  const cap = n => Math.min(16, 30 - (n > 6 ? 3 : n > 4 ? 4 : 6) * n), table = [];
  for (let alive = 1; alive <= 8; alive++) for (let phase = 1; phase <= 6; phase++) for (const weapon of [1, 2, 3]) for (const kind of [0, 1, 2, 3, 4, 5]) {
    const c = new Client();
    const view = {
      turn: phase + 8 * (0 + 8 * (weapon + 4 * (0 + 8 * (20 + 32 * (0 + 2 * 30))))) + 8388608,
      banner: 'W', tag: '9', label: '100', shot: 500 + 1024 * 200, speed: 1 + 8 * (1100 + 2048 * 1100), boom: 1 + 4 * (kind + 8 * (500 + 1024 * 200)),
    };
    for (let i = 0; i < 20; i++) {
      for (let t = 0; t < 4; t++) { const w = i % 2, on = t * 2 + w < alive; view[`t${t + 1}`] = w + (on ? 2 * (100 + t * 90 + 1024 * 200) : 0); }
      view.land = i + 32 * (i < 4 || i - 4 < cap(alive) ? 300 + 1024 * (150 + 512 * 20) : 0);
      c.view.set('data', toTable(view)); c.frame();
    }
    for (let i = 0; i < 110; i++) c.frame(); // craters wait two seconds after a battle starts
    c.view.get('data').set('boom', view.boom + 1); c.frame();
    if (phase > 1) assert.equal(c.drawn.filter(d => d.kind === 'circle' && d.color === '74b48e').length, 2 + cap(alive));
    (table[alive] ??= [])[phase] = Math.max(table[alive]?.[phase] ?? 0, c.drawn.length);
  }
  console.log('draw calls by gnomes left:', table.map((r, i) => `${i}: ${Math.max(...r.slice(1))}`).slice(1).join(', '));
});

test('package and client stay inside the documented limits', () => {
  const world = json('world.json'), c = new Client(), size = bytes(CLIENT.map(read).join(''));
  assert.ok(c.tokens <= 4096, `${c.tokens} tokens`); assert.ok(size <= 16384, `${size} bytes`);
  assert.deepEqual(Object.keys(world).sort(), ['engine_version', 'entry_map', 'files', 'max_players', 'name']);
  const disk = ['models', 'scripts/server', 'scripts/client', 'scripts/shared'].flatMap(d => readdirSync(new URL(d, root)).map(f => `${d}/${f}`)).concat('hud.json');
  assert.deepEqual([...world.files].sort(), disk.sort());
  for (const f of world.files) assert.ok(bytes(read(f)) <= 65536);
  for (const f of world.files.filter(f => f.startsWith('models/'))) for (const p of json(f)) {
    for (const k of Object.keys(p)) assert.ok(['shape', 'position', 'rotation', 'size', 'color', 'glow', 'ink'].includes(k), k);
    assert.ok(['cube', 'round', 'pole', 'cone'].includes(p.shape)); assert.match(p.color, /^[0-9a-f]{6}$/);
    p.size.forEach(s => assert.ok(s > 0 && s <= 30)); p.position.forEach(s => assert.ok(Math.abs(s) <= 30));
  }
  const map = json(`maps/${world.entry_map}.json`);
  assert.equal(map.player_spawns.length, world.max_players);
  for (const s of map.player_spawns) assert.ok(s.every(v => Math.abs(v) < map.field_limit));
  for (const d of map.decorations) assert.ok(world.files.includes(`models/${d.visual}.json`));
  console.log(`client: ${c.tokens} tokens, ${size} bytes. Most seen: ${most.calls} draw calls, ${most.statements} statements, ${most.work} server loop turns and calls`);
});
