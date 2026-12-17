// Test-only evaluator for the Luau subset these scripts use. It is stricter than
// real Luau on purpose: unknown globals and nil indexing throw.
const KEYWORDS = new Set('and break do else elseif end false for function if in local nil not or repeat return then true until while'.split(' '));
const LEVEL = { or: 1, and: 2, '<': 3, '>': 3, '<=': 3, '>=': 3, '~=': 3, '==': 3, '..': 4, '+': 5, '-': 5, '*': 6, '/': 6, '%': 6, '^': 8 };

export class Table {
  constructor(entries = []) { this.map = new Map(entries); }
  get(k) { return this.map.get(k); }
  set(k, v) {
    if (k === undefined) throw Error('table index is nil');
    if (v === undefined) this.map.delete(k); else this.map.set(k, v);
  }
  get length() { let n = 0; while (this.map.has(n + 1)) n++; return n; }
}
export const toTable = v => Array.isArray(v) ? new Table(v.map((x, i) => [i + 1, toTable(x)]))
  : v && typeof v === 'object' && !(v instanceof Table) ? new Table(Object.entries(v).filter(([, x]) => x !== undefined).map(([k, x]) => [k, toTable(x)])) : v;
export const fromTable = v => v instanceof Table ? Object.fromEntries([...v.map].map(([k, x]) => [k, fromTable(x)])) : v;

const type = v => v === undefined ? 'nil' : v instanceof Table ? 'table' : typeof v;
const same = (op, a, b, types) => {
  if (type(a) !== type(b) || !types.includes(type(a))) throw Error(`attempt to ${op} ${type(a)} and ${type(b)}`);
};
// work: loop turns and calls (the server guard). statements: what the client caps.
export const meter = { work: 0, statements: 0 };
const $ = {
  meter,
  truthy: v => v !== undefined && v !== false,
  index(t, k) {
    if (t instanceof Table) return t.get(k);
    throw Error(`attempt to index ${type(t)} with ${String(k)}`);
  },
  assign(t, k, v) { if (!(t instanceof Table)) throw Error(`attempt to assign to ${type(t)}.${String(k)}`); t.set(k, v); },
  call(f, ...args) { meter.work++; if (type(f) !== 'function') throw Error(`attempt to call ${type(f)}`); return f(...args); },
  len(v) { if (v instanceof Table) return v.length; if (type(v) === 'string') return Buffer.byteLength(v); throw Error(`attempt to get length of ${type(v)}`); },
  neg(v) { same('negate', v, 0, ['number']); return -v; },
  concat(a, b) { for (const v of [a, b]) if (!['string', 'number'].includes(type(v))) throw Error(`attempt to concatenate ${type(v)}`); return `${a}${b}`; },
  text(a, b) { same('join (the game prints 6 as 6.0)', a, b, ['string']); return a + b; },
  math(op, a, b) {
    same('do arithmetic on', a, b, ['number']);
    return op === '+' ? a + b : op === '-' ? a - b : op === '*' ? a * b : op === '/' ? a / b : op === '^' ? a ** b : a - Math.floor(a / b) * b;
  },
  compare(op, a, b) { same('compare', a, b, ['number', 'string']); return op === '<' ? a < b : op === '>' ? a > b : op === '<=' ? a <= b : a >= b; },
  table(items) { const t = new Table(); let n = 0; for (const [k, v] of items) t.set(k === undefined ? ++n : k, v); return t; },
};

function tokenize(source) {
  const pattern = /\s+|--[^\n]*|([A-Za-z_]\w*)|(\d+(?:\.\d+)?)|("[^"\n]*")|(\.\.|[<>=~]=|[-+*/%^#<>=(){}[\];:,.])/y;
  const tokens = [];
  while (pattern.lastIndex < source.length) {
    const at = pattern.lastIndex, m = pattern.exec(source);
    if (!m) throw Error(`unexpected text: ${source.slice(at, at + 20)}`);
    const kind = m[1] ? (KEYWORDS.has(m[1]) ? 'op' : 'name') : m[2] ? 'number' : m[3] ? 'string' : m[4] ? 'op' : null;
    if (kind) tokens.push({ kind, text: m[0] });
  }
  return tokens.concat({ kind: 'end', text: '<end>' });
}

// client: true enforces the documented client subset (no loops, only host calls).
// Returns the token count, which the client limits.
export function run(source, globals, { client = false } = {}) {
  const tokens = tokenize(source);
  let at = 0;
  const scopes = [new Set()];
  const peek = text => tokens[at].kind === 'op' && tokens[at].text === text;
  const accept = text => peek(text) && Boolean(++at);
  const expect = text => { if (!accept(text)) throw Error(`expected ${text}, got ${tokens[at].text}`); };
  const name = () => { if (tokens[at].kind !== 'name') throw Error(`expected name, got ${tokens[at].text}`); return tokens[at++].text; };
  const declare = id => { scopes.at(-1).add(id); return `L_${id}`; };
  const variable = id => {
    if (scopes.some(s => s.has(id))) return `L_${id}`;
    if (!(id in globals)) throw Error(`unknown global ${id}`);
    return `G.${id}`;
  };
  const block = (...ends) => {
    scopes.push(new Set());
    let js = '';
    while (!ends.some(peek) && tokens[at].kind !== 'end') js += '$.meter.statements++;' + statement();
    scopes.pop();
    return js;
  };
  const list = () => { const out = [expression()]; while (accept(',')) out.push(expression()); return out; };
  const fn = () => {
    scopes.push(new Set());
    expect('(');
    const params = [];
    if (!peek(')')) do params.push(declare(name())); while (accept(','));
    expect(')');
    const body = block('end');
    expect('end');
    scopes.pop();
    return `((${params.join(',')})=>{${body}})`;
  };
  const args = () => { expect('('); const out = peek(')') ? [] : list(); expect(')'); return out; };
  function suffixed() {
    let js, root = '(';
    if (accept('(')) { js = `(${expression()})`; expect(')'); } else { root = name(); js = variable(root); }
    let ref = { kind: 'var', js }, calls = false;
    for (;;) {
      if (accept('.')) ref = { kind: 'field', t: js, k: JSON.stringify(name()) };
      else if (accept('[')) { ref = { kind: 'field', t: js, k: expression() }; expect(']'); }
      else if (accept(':')) {
        if (client) throw Error('method call in client script');
        const method = JSON.stringify(name());
        js = `((o)=>$.call($.index(o,${method}),${['o', ...args()].join(',')}))(${js})`; calls = true; continue;
      } else if (peek('(')) {
        if (client && !js.startsWith('$.index(G.')) throw Error(`client scripts cannot call ${root}`);
        js = `$.call(${[js, ...args()].join(',')})`; calls = true; continue;
      } else return { js, ref, calls };
      calls = false;
      js = `$.index(${ref.t},${ref.k})`;
    }
  }
  function simple() {
    const token = tokens[at];
    if (token.kind === 'number' || token.kind === 'string') { at++; return token.text; }
    if (accept('nil')) return 'undefined';
    if (accept('true')) return 'true';
    if (accept('false')) return 'false';
    if (accept('function')) return fn();
    if (accept('not')) return `(!$.truthy(${expression(6)}))`;
    if (accept('#')) { if (client) throw Error('# in client script'); return `$.len(${expression(6)})`; }
    if (accept('-')) return `$.neg(${expression(6)})`;
    if (accept('{')) {
      const items = [];
      while (!peek('}')) {
        if (tokens[at].kind === 'name' && tokens[at + 1].text === '=') { const k = name(); at++; items.push(`["${k}",${expression()}]`); }
        else items.push(`[undefined,${expression()}]`);
        if (!accept(',')) break;
      }
      expect('}');
      return `$.table([${items.join(',')}])`;
    }
    return suffixed().js;
  }
  function expression(min = 0) {
    let left = simple();
    for (;;) {
      const op = tokens[at].kind === 'op' ? tokens[at].text : '', level = LEVEL[op];
      if (!level || level <= min) return left;
      at++;
      if (client && (op === '%' || op === '^')) throw Error(`${op} in client script`); // the game rejects it
      const right = expression(op === '..' ? level - 1 : level);
      left = op === 'and' ? `((v)=>$.truthy(v)?${right}:v)(${left})`
        : op === 'or' ? `((v)=>$.truthy(v)?v:${right})(${left})`
        : op === '==' ? `(${left}===${right})` : op === '~=' ? `(${left}!==${right})`
        : op === '..' ? `$.${client ? 'text' : 'concat'}(${left},${right})`
        : `$.${level === 3 ? 'compare' : 'math'}("${op}",${left},${right})`;
    }
  }
  const store = (ref, value) => ref.kind === 'var' ? `${ref.js}=${value};` : `$.assign(${ref.t},${ref.k},${value});`;
  function statement() {
    if (accept(';')) return '';
    if (accept('local')) {
      if (accept('function')) { const id = declare(name()); return `const ${id}=${fn()};`; }
      const ids = [name()];
      while (accept(',')) ids.push(name());
      const values = accept('=') ? list() : [];
      for (const id of ids) if (values.some(v => new RegExp(`\\bL_${id}\\b`).test(v))) throw Error(`${id} shadows itself, unsupported in this evaluator`);
      return `let ${ids.map((id, i) => `${declare(id)}=${values[i] ?? 'undefined'}`).join(',')};`;
    }
    if (accept('if')) {
      const branch = () => { const test = expression(); expect('then'); return `if($.truthy(${test})){${block('elseif', 'else', 'end')}}`; };
      let js = branch();
      while (accept('elseif')) js += `else ${branch()}`; // an elseif test is not counted as a statement
      if (accept('else')) js += `else{${block('end')}}`;
      expect('end');
      return js;
    }
    if (accept('for')) {
      if (client) throw Error('loop in client script');
      const ids = [name()];
      let head;
      scopes.push(new Set());
      if (accept('=')) {
        const [from, to, step = '1'] = list(), v = declare(ids[0]);
        head = `for(let ${v}=${from},e=${to},s=${step};s>0?${v}<=e:${v}>=e;${v}+=s)`;
      } else {
        while (accept(',')) ids.push(name());
        expect('in');
        const items = expression();
        head = `for(let [${ids.map(declare).join(',')}] of ${items})`;
      }
      expect('do');
      const body = block('end');
      expect('end');
      scopes.pop();
      return `${head}{$.meter.work++;${body}}`;
    }
    if (accept('return')) {
      const bare = ['end', 'else', 'elseif'].some(peek) || tokens[at].kind === 'end';
      return `return ${bare ? '' : expression()};`;
    }
    const first = suffixed();
    if (first.calls) return `${first.js};`;
    const refs = [first.ref];
    while (accept(',')) refs.push(suffixed().ref);
    expect('=');
    const values = list();
    return `{${values.map((v, i) => `const t${i}=${v};`).join('')}${refs.map((r, i) => store(r, i < values.length ? `t${i}` : 'undefined')).join('')}}`;
  }
  const js = block();
  if (tokens[at].kind !== 'end') throw Error(`unexpected ${tokens[at].text}`);
  Function('$', 'G', `"use strict";${js}`)($, globals);
  return tokens.length - 1;
}

export const pairs = t => [...t.map];
export const ipairs = t => Array.from({ length: t.length }, (_, i) => [i + 1, t.get(i + 1)]);
export const math = {
  min: Math.min, max: Math.max, floor: Math.floor, ceil: Math.ceil, abs: Math.abs,
  clamp: (v, a, b) => Math.min(Math.max(v, a), b),
};
