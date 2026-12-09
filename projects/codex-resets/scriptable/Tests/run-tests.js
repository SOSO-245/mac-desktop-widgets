const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert/strict'), path = require('node:path');
const root = path.resolve(__dirname, '..'), source = fs.readFileSync(path.join(root, 'CodexResets.js'), 'utf8');
const fixtures = {
  status: JSON.parse(fs.readFileSync(path.join(__dirname, 'Fixtures/status.json'), 'utf8')),
  history: JSON.parse(fs.readFileSync(path.join(__dirname, 'Fixtures/history.json'), 'utf8')),
  rss: fs.readFileSync(path.join(root, "../Tests/Fixtures/resetwhen-preview.xml"), "utf8"),
  agPrimary: fs.readFileSync(path.join(__dirname, 'Fixtures/antigravity-primary.html'), 'utf8'),
  agBackup: JSON.parse(fs.readFileSync(path.join(__dirname, 'Fixtures/antigravity-backup.json'), 'utf8'))
};
let count = 0;
const check = (name, fn) => { fn(); count++; console.log('PASS ' + name); };
const pure = source.split('// MODEL START')[1].split('\n').slice(1).join('\n').split('// MODEL END')[0];
const ctx = vm.createContext({ Date, Number, Error, Math, Intl, REFRESH_MS: 300000, HOUR: 3600000 });
vm.runInContext(pure, ctx);
const t = Date.parse('2026-10-25T10:00:00Z');
const base = () => ({ body: structuredClone(fixtures.status), checkedAt: t });
const current = () => {
  const s = base();
  s.body.meta.generated_at = new Date(t).toISOString();
  s.body.data.scheduled_reset = null;
  s.body.data.latest_reset.announced_at = new Date(t - 50 * 3600000).toISOString();
  return s;
};

check('v1 live envelope accepted', () => assert.equal(ctx.validate(fixtures.status, 'status'), fixtures.status));
check('legacy shape rejected', () => assert.throws(() => ctx.validate({ events: [] }, 'status')));
check('missing status rejected', () => assert.throws(() => ctx.validate({ data: { stats: { total: 2 } }, meta: fixtures.status.meta }, 'status')));
check('bad date rejected', () => { const s = current(); s.body.data.latest_reset.announced_at = 'bad'; assert.throws(() => ctx.validate(s.body, 'status')); });
check('no plan elapsed days and hours', () => { const m = ctx.model(current(), null, t); assert.equal(m.phase, 'elapsed'); assert.equal(ctx.elapsed(t - m.last), '2 天 2 小时'); });
check('future plan uses absolute date', () => { const s = current(); s.body.data.scheduled_reset = { status: 'scheduled', scheduled_for: new Date(t + 60000).toISOString() }; assert.equal(ctx.model(s, null, t).phase, 'scheduled'); });
check('deadline waits for confirmation', () => { const s = current(); s.body.data.scheduled_reset = { status: 'scheduled', scheduled_for: new Date(t).toISOString() }; assert.equal(ctx.model(s, null, t).phase, 'awaiting'); });
check('undated plan not invented', () => { const s = current(); s.body.data.scheduled_reset = { status: 'scheduled', scheduled_for: null }; assert.equal(ctx.model(s, null, t).phase, 'undated'); });
check('watch is not a scheduled reset', () => { const s = current(); s.body.data.active_watch = { expires_at: new Date(t + 60000).toISOString() }; const m = ctx.model(s, null, t); assert.equal(m.phase, 'elapsed'); assert.equal(m.watch, true); });
check('expired watch hidden', () => { const s = current(); s.body.data.active_watch = { expires_at: new Date(t - 1).toISOString() }; assert.equal(ctx.model(s, null, t).watch, false); });
check('no cache no false zero', () => { const m = ctx.model(null, null, t); assert.equal(m.phase, 'unavailable'); assert.equal(m.total, null); });
check('failed refresh marks cache', () => { const s = current(); s.issue = true; assert.equal(ctx.model(s, null, t).stale, true); });
check('old generated data marked cache', () => { const s = current(); s.body.meta.generated_at = new Date(t - 7 * 3600000).toISOString(); assert.equal(ctx.model(s, null, t).stale, true); });
check('count uses server total not history length', () => { const s = current(); s.body.data.stats.total = 67; assert.equal(ctx.model(s, { body: fixtures.history }, t).total, 67); });
check('future last reset not elapsed', () => { const s = current(); s.body.data.latest_reset.announced_at = new Date(t + 60000).toISOString(); assert.equal(ctx.model(s, null, t).last, null); });
check('429 seconds and HTTP date', () => { assert.equal(ctx.retryTime('120', t), t + 120000); assert.equal(ctx.retryTime(new Date(t + 3600000).toUTCString(), t), t + 3600000); });
check('refresh requested at imminent deadline', () => assert.equal(ctx.nextRefresh({ phase: 'scheduled', deadline: t + 45000, last: null }, t).getTime(), t + 45000));
check('invalid history rejected', () => assert.throws(() => ctx.validate({ data: [{ announced_at: 'bad' }], meta: fixtures.status.meta }, 'history')));

// Antigravity parsing & forecast checks
check('antigravity primary HTML parsed and sorted', () => {
  const ev = ctx.parseAntigravityHTML(fixtures.agPrimary);
  assert.equal(ev.length, 6);
  assert.equal(ev[0].id, 'reset-2026-12-05-681895');
  assert.equal(ev[3].reset_type, 'ag_multi');
  assert.equal(ev[5].reset_type, 'ag_all');
});
check('antigravity bad HTML rejected', () => assert.throws(() => ctx.parseAntigravityHTML('<html>no script</html>')));
check('antigravity backup JSON filters non-reset policy events', () => {
  const parsed = ctx.parseAntigravityBackup(fixtures.agBackup);
  assert.equal(parsed.events.length, 4);
  assert(parsed.events.every(e => e.id !== 'gh-1890-policy'));
});
check('four-day history stays quiet across the old thresholds and screenshot timing', () => {
  const latest = Date.parse('2026-12-05T22:05:13Z');
  const events = Array.from({length: 5}, (_, i) => ({ announced_at: new Date(latest - i * 4 * 86400000).toISOString() }));
  for (const days of [0.5, 2.8, 3.6, 4.6, 8]) {
    const now = latest + days * 86400000;
    const m = ctx.antigravityModel({ events, generatedAt: now, checkedAt: now }, now);
    assert.equal(m.median, 4);
    assert.equal(m.phase, 'elapsed');
    assert.equal(m.stale, false);
    assert.equal(ctx.hasFreshPlan(m), false);
    assert.equal(ctx.crossPlatformAlert('codex', null, m), null);
  }
});
check('site watch, cancelled plans and stale cache never interrupt the other platform', () => {
  const s = current();
  s.body.data.active_watch = { expires_at: new Date(t + 60000).toISOString() };
  assert.equal(ctx.crossPlatformAlert('antigravity', ctx.model(s, null, t), null), null);
  for (const phase of ['scheduled', 'awaiting', 'undated']) {
    assert.equal(ctx.crossPlatformAlert('antigravity', { phase, stale: true }, null), null);
    assert.equal(ctx.crossPlatformAlert('antigravity', { phase, stale: false }, null).platform, 'codex');
  }
  s.body.data.scheduled_reset = { status: 'cancelled', scheduled_for: new Date(t + 60000).toISOString() };
  assert.equal(ctx.hasFreshPlan(ctx.model(s, null, t)), false);
});
check('view mode parameter and cross-platform alerts', () => {
  const m1 = ctx.resolveViewMode('antigravity', 'small', { defaultMode: 'auto', primaryPlatform: 'codex' });
  assert.equal(m1.mode, 'single'); assert.equal(m1.platform, 'antigravity');
  const m2 = ctx.resolveViewMode('', 'medium', { defaultMode: 'auto', primaryPlatform: 'codex' });
  assert.equal(m2.mode, 'both'); assert.equal(m2.platform, 'codex');
  const m3 = ctx.resolveViewMode('', 'small', { defaultMode: 'auto', primaryPlatform: 'codex' });
  assert.equal(m3.mode, 'single'); assert.equal(m3.platform, 'codex');
  const m4 = ctx.resolveViewMode('both', 'small', { defaultMode: 'auto', primaryPlatform: 'codex' });
  assert.equal(m4.mode, 'both'); assert.equal(m4.platform, 'codex');
  const alertAg = ctx.crossPlatformAlert('codex', { phase: 'elapsed' }, { phase: 'elapsed', median: 4 });
  assert.equal(alertAg, null);
  const alertCodex = ctx.crossPlatformAlert('antigravity', { phase: 'scheduled' }, { phase: 'elapsed', median: 4 });
  assert.equal(alertCodex.platform, 'codex');
  assert.equal(ctx.resolveWidgetURL({ mode: 'both', platform: 'codex' }, { phase: 'elapsed', watch: false }, { watch: true }), 'https://codex-resets.com/zh-CN');
  assert.equal(ctx.resolveWidgetURL({ mode: 'single', platform: 'antigravity' }, {}, {}), 'https://resetwhen.com/zh');
  assert.equal(ctx.shouldSetWidgetURL(''), false);
  assert.equal(ctx.shouldSetWidgetURL('codex,url'), true);
  assert.equal(ctx.resolveViewMode('antigravity,url', 'small', { defaultMode: 'auto', primaryPlatform: 'codex' }).platform, 'antigravity');
});
check('cycleSettings cycles codex -> antigravity -> both -> codex', () => {
  const s1 = ctx.cycleSettings({ defaultMode: 'auto', primaryPlatform: 'codex' }, 'small');
  assert.equal(s1.defaultMode, 'antigravity'); assert.equal(s1.primaryPlatform, 'antigravity'); assert.equal(s1.lastFamily, 'small');
  const s2 = ctx.cycleSettings(s1, 'small');
  assert.equal(s2.defaultMode, 'both');
  const s3 = ctx.cycleSettings(s2, 'small');
  assert.equal(s3.defaultMode, 'codex'); assert.equal(s3.primaryPlatform, 'codex');
  const m1 = ctx.cycleSettings({ defaultMode: 'auto', primaryPlatform: 'codex' }, 'medium');
  assert.equal(m1.defaultMode, 'codex'); assert.equal(m1.lastFamily, 'medium');
  const m2 = ctx.cycleSettings(m1, 'medium');
  assert.equal(m2.defaultMode, 'antigravity');
  const m3 = ctx.cycleSettings(m2, 'medium');
  assert.equal(m3.defaultMode, 'both');
});

// Scriptable adapter: catches unsupported API use; this is not an iPhone renderer.
class Node {
  constructor(kind = 'column', value = null) { this.kind = kind; this.value = value; this.children = []; this.spacing = 0; }
  addStack() { const n = new Node(); this.children.push(n); return n; }
  addText(s) { assert.equal(typeof s, 'string'); const n = new Node('text', s); this.children.push(n); return n; }
  addDate(d) { assert(Number.isFinite(d.getTime())); const n = new Node('date', d); this.children.push(n); return n; }
  addSpacer(size = 0) { this.children.push({ kind: 'spacer', size }); }
  layoutHorizontally() { this.kind = 'row'; } layoutVertically() { this.kind = 'column'; } centerAlignContent() {}
  setPadding(...values) { this.padding = values; } applyTimerStyle() { this.timer = true; }
  async presentSmall() {} async presentMedium() {} async presentLarge() {}
}
function height(n) {
  if (n.kind === 'text' || n.kind === 'date') return n.font.n * 1.25;
  if (n.kind === 'spacer') return n.size;
  if (n.size?.height) return n.size.height;
  const h = n.children.map(height), gap = n.spacing * Math.max(0, h.length - 1);
  return (n.kind === 'row' ? Math.max(0, ...h) : h.reduce((a, b) => a + b, 0) + gap) + (n.padding ? n.padding[0] + n.padding[2] : 0);
}
async function run(family, scenario, store = new Map(), widgetParameter = '', extraConfig = {}) {
  const requests = [], widgets = []; let finished = false;
  const fm = {
    documentsDirectory: () => '/doc',
    joinPath: (a, b) => a + '/' + b,
    fileExists: k => store.has(k),
    createDirectory: () => {},
    readString: k => { if (!store.has(k)) throw Error(); return store.get(k); },
    writeString: (k, v) => store.set(k, v)
  };
  class Request {
    constructor(url) { this.url = url; requests.push(url); }
    async loadString() {
      let kind = 'history';
      if (this.url.endsWith('status')) kind = 'status';
      else if (this.url.includes('antigravity-reset.org')) kind = 'ag_primary';
      else if (this.url.endsWith('/api/nudge')) kind = 'hearts';
      else if (this.url.endsWith('/api/gemini')) kind = 'nextreset';
      else if (this.url.endsWith('/rss.xml')) kind = 'ag_feed';
      else if (this.url === 'https://resetwhen.com/zh') kind = 'grade';
      else if (this.url.includes('resetgemini.com')) kind = 'ag_backup';
      const result = scenario(kind, this);
      if (result instanceof Error) throw result;
      this.response = { statusCode: result.code || 200, headers: result.headers || {} };
      return typeof result.body === 'string' ? result.body : JSON.stringify(result.body);
    }
  }
  const environment = {
    console, Date, Number, Math, Intl, JSON, Error, Promise,
    FileManager: { local: () => fm },
    Request,
    args: { widgetParameter },
    config: { runsInWidget: true, runsInApp: false, widgetFamily: family, ...extraConfig },
    Color: class { constructor(hex, alpha) { this.hex = hex; this.alpha = alpha; } },
    LinearGradient: class {}, Point: class {}, Size: class { constructor(w, h) { this.width = w; this.height = h; } },
    Font: { boldSystemFont: n => ({ n }), mediumSystemFont: n => ({ n }) },
    ListWidget: Node,
    Script: { setWidget: w => widgets.push(w), complete: () => { finished = true; } }
  };
  await vm.runInNewContext('(async()=>{' + source + '})()', environment);
  assert(finished); assert.equal(widgets.length, 1);
  if (/\b(?:url|open|web)\b/i.test(widgetParameter)) {
    assert(['https://codex-resets.com/zh-CN', 'https://resetwhen.com/zh'].includes(widgets[0].url));
  } else {
    assert.equal(widgets[0].url, undefined);
  }
  return { requests, widget: widgets[0], store };
}

(async () => {
  const shiftAgHTML = (daysAgoLatest = 1.0) => {
    const shiftMs = Date.now() - Date.parse('2026-12-05T22:05:13Z') - daysAgoLatest * 86400000;
    return fixtures.agPrimary.replace(/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z/g, iso => new Date(Date.parse(iso) + shiftMs).toISOString());
  };
  const fresh = (kind, agDays = 4.5) => {
    if (kind === 'grade') return {body:'<h3>官方额外全员重置可能性</h3><div><span>明天前（24小时内）</span><span>中等</span></div><div><span>3 天内（12月12日前）</span><span>较高</span></div><div><span>5 天内（12月14日前）</span><span>很高</span></div>'};
    if (kind === 'hearts') return {body:{cycle:'this-cycle', count:11518}};
    if (kind === 'nextreset') return {code:503,body:''};
    if (kind === 'ag_feed') {
      const events = ctx.parseAntigravityHTML(shiftAgHTML(agDays));
      const items = events.map((e,i) => '<item><title>Quota reset</title><link>https://x.com/_mohansolo/status/'+(100+i)+'</link><pubDate>'+new Date(e.announced_at).toUTCString()+'</pubDate><category>full_reset</category></item>');
      return {body:'<rss version="2.0"><channel>'+items.join('')+'</channel></rss>'};
    }
    if (kind === 'ag_primary') return { body: shiftAgHTML(agDays) };
    if (kind === 'ag_backup') return Error('backup not needed');
    const b = structuredClone(fixtures[kind]);
    b.meta.generated_at = new Date().toISOString();
    return { body: b };
  };

  const widgetText = n => [n.value, ...(n.children || []).flatMap(widgetText)].filter(v => typeof v === 'string');
  for (const family of ['small','medium','large']) {
    const quiet = await run(family, kind => fresh(kind), new Map(), 'antigravity');
    const labels = widgetText(quiet.widget);
    check('24h grade and heart sampling visible on '+family, () => assert(labels.some(t=>t.includes('24h 中等 · 3天 较高 · 5天 很高')) && labels.includes('爱心采样中')));
    const active = await run(family, kind => kind === 'ag_feed' ? {body:fixtures.rss} : fresh(kind), new Map(), 'antigravity');
    check('official plan replaces grade on '+family, () => {
      const labels = widgetText(active.widget);
      assert(labels.includes('时间待定')); assert(!labels.some(t=>t.includes('24h 中等')));
    });
  }
  check('RSS rules, trusted post, later reset and clear deadline', () => {
    const t = Date.parse('2026-11-22T00:00:00Z'), read = xml=>ctx.readResetWhenRSS(xml,t);
    assert.equal(read(fixtures.rss).plan.deadline,null);
    const phrase='The team announced a follow-up reset once rollout completed';
    for (const other of ['We may reset quotas','We will reset the cache','We will not reset quotas','Reset odds are high']) assert.equal(read(fixtures.rss.replace(phrase,other)).plan,null);
    assert.equal(read(fixtures.rss.replace('_mohansolo/status/212384','another/status/212384')).plan,null);
    assert.equal(read(fixtures.rss.replace(phrase,'We will reset Gemini quotas on 2026-11-23 12:30 UTC')).plan.deadline,Date.parse('2026-11-23T12:30:00Z'));
    for(const [kind,title] of [['full_reset','Quota reset'],['limit_change','The reset was cancelled']]){
      const item='<item><title>'+title+'</title><category>'+kind+'</category><link>https://x.com/_mohansolo/status/3</link><pubDate>Sat, 21 Nov 2026 09:18:00 GMT</pubDate></item>';
      assert.equal(read(fixtures.rss.replace('</channel>',item+'</channel>')).plan,null);
    }
  });
  check('NextReset uses the active primary post only', () => {
    const old={kind:'reset',sourceUrl:'https://x.com/_mohansolo/status/1',announcedAt:'2026-11-17T00:00:00Z'};
    const item={kind:'preview',sourceUrl:'https://x.com/_mohansolo/status/2',announcedAt:'2026-11-20T18:38:40Z',rawText:'Will issue a reset after rollout!'};
    const read=active_preview=>ctx.readNextReset(JSON.stringify({product:'google_gemini',active_preview,latest_reset:old,data:[old,item]}),Date.now());
    assert.equal(read(null).plan,null); assert.equal(read(item).plan.id,'2'); assert.equal(read({...item,rawText:'We may issue a reset'}).plan,null);
  });
  check('heart speed and matched subsequent resets are measured from real windows only', () => {
    let log; const day=86400000, hour=3600000, start=Date.parse('2026-10-01T07:00:00Z'), dates=[start-day];
    for(let d=0;d<13;d++){
      log=ctx.recordHearts(log,{cycle:'a',count:d*30},start+d*day,true);
      log=ctx.recordHearts(log,{cycle:'a',count:d*30+20},start+d*day+hour,true);
      if(d%3===0) dates.push(start+d*day+9000000);
    }
    const now=start+12*day+hour, value=ctx.paceSummary(log,now,dates,true,false);
    assert(value.pace.includes('20/时')); assert.equal(value.evidence,'同频次日重置 4/12');
    ctx.recordHearts(log,{cycle:'a',count:0},now+300000,true); assert.equal(log.points.at(-1).count,380);
    ctx.recordHearts(log,{cycle:'b',count:2},now+600000,true);
    ctx.recordHearts(log,{cycle:'a',count:99999},now+900000,true);
    assert.equal(ctx.paceSummary(log,now+900000,dates,true,false).pace,'爱心采样中');
  });
  for (const param of ['codex', 'antigravity', 'both']) {
    for (const family of ['small', 'medium', 'large']) {
      const preview = await run(family, kind => {
        const response = fresh(kind, 6);
        if (kind === 'status') {
          response.body.data.scheduled_reset = null;
          response.body.data.active_watch = { expires_at: new Date(Date.now() + 3600000).toISOString() };
        }
        return response;
      }, new Map(), param);
      const labels = widgetText(preview.widget);
      check(param + ' ' + family + ' has no historical or watch alert', () => {
        assert(!labels.some(v => /⚡|高概率|预测窗口|^提醒$/.test(v)));
        assert(labels.some(v => v.includes('暂无') || v.includes('缓存')));
      });
    }
  }
  for (const param of ['', 'codex', 'antigravity', 'both']) {
    for (const family of ['small', 'medium', 'large']) {
      for (const phase of ['elapsed', 'scheduled', 'awaiting', 'undated', 'offline']) {
        const r = await run(family, (kind) => {
          if (phase === 'offline') return Error('offline');
          const res = fresh(kind, 4.5);
          if (kind === 'status') {
            res.body.data.scheduled_reset = phase === 'elapsed'
              ? null
              : { status: 'scheduled', scheduled_for: phase === 'undated' ? null : new Date(Date.now() + (phase === 'awaiting' ? -60000 : 60000)).toISOString() };
          }
          return res;
        }, new Map(), param);
        check(`${param || 'default'} ${family} ${phase} layout budget`, () => assert(height(r.widget) < (family === 'large' ? 329 : 155), height(r.widget)));
      }
    }
  }

  const first = await run('large', kind => fresh(kind, 4.5));
  assert.equal(first.requests.length, 6);
  const cached = await run('large', () => { throw Error('cache should prevent request'); }, first.store);
  check('fresh cache avoids repeat network', () => assert.equal(cached.requests.length, 0));

  for (const [key, value] of first.store) {
    const d = JSON.parse(value);
    d.checkedAt = Date.now() - 400000;
    first.store.set(key, JSON.stringify(d));
  }
  const preserved = await run('large', () => ({ body: '<html>bad</html>' }), first.store);
  check('bad response preserves valid codex and antigravity cache', () => {
    const c = JSON.parse(preserved.store.get('/doc/CodexResetsMobile-v1/status.json'));
    assert.equal(c.body.data.stats.total, fixtures.status.data.stats.total);
    const ag = JSON.parse(preserved.store.get('/doc/CodexResetsMobile-v1/resetwhen-feed.json'));
    assert.equal(ag.value.events.length, 6);
  });

  const fallback = await run('medium', (kind) => {
    if (kind === 'grade') return {body:'<h3>官方额外全员重置可能性</h3><div><span>明天前（24小时内）</span><span>中等</span></div><div><span>3 天内（12月12日前）</span><span>较高</span></div><div><span>5 天内（12月14日前）</span><span>很高</span></div>'};
    if (kind === 'hearts') return {body:{cycle:'this-cycle', count:11518}};
    if (kind === 'nextreset') return {code:503,body:''};
    if (kind === 'ag_feed') {
      const events = ctx.parseAntigravityHTML(shiftAgHTML(agDays));
      const items = events.map((e,i) => '<item><title>Quota reset</title><link>https://x.com/_mohansolo/status/'+(100+i)+'</link><pubDate>'+new Date(e.announced_at).toUTCString()+'</pubDate><category>full_reset</category></item>');
      return {body:'<rss version="2.0"><channel>'+items.join('')+'</channel></rss>'};
    }
    if (kind === 'ag_primary' || kind === 'ag_feed') return { code: 503, body: 'unavailable' };
    if (kind === 'ag_backup') {
      const b = structuredClone(fixtures.agBackup);
      b.meta.generated_at = new Date().toISOString();
      return { body: b };
    }
    return fresh(kind, 4.5);
  });
  check('antigravity primary failure falls back to backup JSON', () => {
    const ag = JSON.parse(fallback.store.get('/doc/CodexResetsMobile-v1/antigravity.json'));
    assert.equal(ag.events.length, 4);
    assert.equal(ag.issue, false);
  });

  const rate = await run('large', () => ({ code: 429, headers: { 'Retry-After': '120' }, body: '{}' }));
  const again = await run('large', () => { throw Error('backoff should prevent request'); }, rate.store);
  check('429 backoff without old cache', () => assert.equal(again.requests.length, 0));

  for (const [key,value] of first.store) {
    const body = JSON.parse(value);
    if (body.retryAt) { body.retryAt = 0; first.store.set(key, JSON.stringify(body)); }
  }
  const notModified = await run('large', () => ({ code: 304, body: '' }), first.store);
  check('304 reuses validated body for both platforms', () => {
    const c = JSON.parse(notModified.store.get('/doc/CodexResetsMobile-v1/status.json'));
    assert(c.checkedAt > Date.now() - 10000);
    assert.equal(c.issue, false);
    const ag = JSON.parse(notModified.store.get('/doc/CodexResetsMobile-v1/resetwhen-feed.json'));
    assert(ag.checkedAt > Date.now() - 10000);
    assert.equal(ag.issue, false);
  });

  const smallInit = await run('small', kind => fresh(kind, 4.5));
  const tap1 = await run('small', kind => fresh(kind, 4.5), smallInit.store, '', { runsInWidget: false, runsInApp: false, widgetFamily: undefined });
  check('Run Script tap toggles codex -> antigravity without wiping cache', () => {
    const s = JSON.parse(tap1.store.get('/doc/CodexResetsMobile-v1/settings.json'));
    assert.equal(s.defaultMode, 'antigravity');
    assert.equal(s.primaryPlatform, 'antigravity');
  });
  const tap2 = await run('small', kind => fresh(kind, 4.5), tap1.store, '', { runsInWidget: false, runsInApp: false, widgetFamily: undefined });
  check('Run Script second tap toggles antigravity -> both', () => {
    const s = JSON.parse(tap2.store.get('/doc/CodexResetsMobile-v1/settings.json'));
    assert.equal(s.defaultMode, 'both');
  });
  const tap3 = await run('small', kind => fresh(kind, 4.5), tap2.store, '', { runsInWidget: false, runsInApp: false, widgetFamily: undefined });
  check('Run Script third tap toggles both -> codex', () => {
    const s = JSON.parse(tap3.store.get('/doc/CodexResetsMobile-v1/settings.json'));
    assert.equal(s.defaultMode, 'codex');
    assert.equal(s.primaryPlatform, 'codex');
  });
  const tapUrl = await run('medium', kind => fresh(kind, 4.5), new Map(), 'both,url');
  check('explicit url parameter preserves widget url', () => {
    assert(['https://codex-resets.com/zh-CN', 'https://resetwhen.com/zh'].includes(tapUrl.widget.url));
  });
  const toggleWidgetView = await run('small', kind => fresh(kind, 4.5), smallInit.store, 'toggle', { runsInWidget: true, runsInApp: false });
  assert.equal(ctx.resolveViewMode('toggle', 'small', JSON.parse(toggleWidgetView.store.get('/doc/CodexResetsMobile-v1/settings.json') || '{"defaultMode":"auto","primaryPlatform":"codex"}')).platform, 'codex');
  const tapToggleInApp = await run('small', kind => fresh(kind, 4.5), toggleWidgetView.store, 'toggle', { runsInWidget: false, runsInApp: true, widgetFamily: undefined });
  check('toggle Parameter auto-cycles even when iOS sets runsInApp=true', () => {
    const s = JSON.parse(tapToggleInApp.store.get('/doc/CodexResetsMobile-v1/settings.json'));
    assert.equal(s.defaultMode, 'antigravity');
    assert.equal(s.primaryPlatform, 'antigravity');
  });
  const tapToggleInApp2 = await run('small', kind => fresh(kind, 4.5), tapToggleInApp.store, 'toggle', { runsInWidget: false, runsInApp: true, widgetFamily: undefined });
  check('toggle Parameter second tap switches antigravity -> both', () => {
    const s = JSON.parse(tapToggleInApp2.store.get('/doc/CodexResetsMobile-v1/settings.json'));
    assert.equal(s.defaultMode, 'both');
  });

  console.log(`PASS ${count} checks. Layout budget uses approximate metrics; iPhone visual acceptance pending.`);
})().catch(e => { console.error(e); process.exitCode = 1; });
