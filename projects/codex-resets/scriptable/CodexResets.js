// Variables used by Scriptable.
// icon-color: teal; icon-glyph: history;
// Codex & 反重力重置手机版 · Scriptable · 无需账户、密钥或电脑供数。
// codex-resets-scriptable
const SCRIPT_VERSION = "1.2.1";
// 数据：codex-resets.com 与 antigravity-reset.org 社区公告；不代表个人账户额度。
const WEBSITE = "https://codex-resets.com/zh-CN";
const AG_WEBSITE = "https://antigravity-reset.org/zh-CN";
const API = "https://codex-resets.com/api/v1/";
const AG_BACKUP_API = "https://resetgemini.com/data/resets.json";
const REFRESH_MS = 5 * 60 * 1000;
const HOUR = 3600000;

// MODEL START — 与离线测试共用，测试数据不进入日常显示。
const DAY = 86400000;
const SITE_URLS = {
  codex: "https://codex-resets.com/zh-CN",
  antigravity: "https://antigravity-reset.org/zh-CN"
};
function timestamp(value) {
  if (typeof value !== "string" || !/(Z|[+-]\d\d:\d\d)$/.test(value)) return null;
  const n = Date.parse(value); return Number.isFinite(n) ? n : null;
}
function mapAgScope(raw) {
  const s = typeof raw === "string" ? raw.toLowerCase() : "";
  if (s === "all") return "ag_all";
  if (s === "multi") return "ag_multi";
  return "ag_gemini";
}
function resetTypeLabel(type) {
  switch (type) {
    case "regular": return "常规额度";
    case "banked": return "储备额度";
    case "ag_gemini": return "Gemini 配额";
    case "ag_multi": return "多模型重置";
    case "ag_all": return "全模型重置";
    default: return "额度重置";
  }
}
function validate(body, kind) {
  if (!body || body.meta?.api_version !== "v1" || timestamp(body.meta.generated_at) === null)
    throw new Error("数据版本或时间无效");
  if (kind === "history") {
    if (!Array.isArray(body.data) || body.data.some(e => !e || timestamp(e.announced_at) === null))
      throw new Error("记录格式无效");
  } else {
    const d = body.data;
    if (!d || typeof d !== "object" || !d.stats || !Number.isInteger(d.stats.total) || d.stats.total < 0)
      throw new Error("状态格式无效");
    for (const key of ["scheduled_reset", "latest_reset", "active_watch"]) {
      if (!(key in d) || (d[key] !== null && (typeof d[key] !== "object" || Array.isArray(d[key]))))
        throw new Error("状态字段缺失");
    }
    if (d.latest_reset && timestamp(d.latest_reset.announced_at) === null) throw new Error("记录日期无效");
    if (d.scheduled_reset?.scheduled_for != null && timestamp(d.scheduled_reset.scheduled_for) === null)
      throw new Error("计划日期无效");
  }
  return body;
}
function parseAntigravityHTML(html) {
  if (typeof html !== "string") throw new Error("反重力页面格式无效");
  const m = html.match(/<script\b[^>]*\bid=(?:"agr-resets-json"|'agr-resets-json')[^>]*>([\s\S]*?)<\/script>/i);
  if (!m) throw new Error("缺少反重力重置数据");
  const items = JSON.parse(m[1].trim());
  if (!Array.isArray(items)) throw new Error("反重力数据格式无效");
  const seen = new Set(), events = [];
  for (const item of items) {
    if (!item || typeof item.id !== "string" || !item.id || seen.has(item.id)) continue;
    const t = timestamp(item.iso_utc);
    if (t === null) continue;
    seen.add(item.id);
    events.push({
      id: item.id,
      reset_type: mapAgScope(item.scope),
      announced_at: item.iso_utc,
      source_url: typeof item.source_url === "string" ? item.source_url : null
    });
  }
  if (!events.length) throw new Error("反重力重置记录为空");
  events.sort((a, b) => timestamp(b.announced_at) - timestamp(a.announced_at));
  return events;
}
function parseAntigravityBackup(body) {
  if (!body || body.meta?.api_version !== "v1" || timestamp(body.meta?.generated_at) === null || !Array.isArray(body.data))
    throw new Error("反重力备用数据格式无效");
  const seen = new Set(), events = [];
  for (const item of body.data) {
    if (!item || item.kind !== "reset") continue;
    if (item.product != null && item.product !== "antigravity") continue;
    if (typeof item.id !== "string" || !item.id || seen.has(item.id)) continue;
    if (timestamp(item.announced_at) === null) continue;
    seen.add(item.id);
    events.push({
      id: item.id,
      reset_type: mapAgScope(item.scope),
      announced_at: item.announced_at,
      source_url: typeof item.source?.url === "string" ? item.source.url : null
    });
  }
  if (!events.length) throw new Error("反重力备用记录为空");
  events.sort((a, b) => timestamp(b.announced_at) - timestamp(a.announced_at));
  return { events, generatedAt: timestamp(body.meta.generated_at) };
}
function quantile(sorted, q) {
  if (!sorted.length) return 0;
  if (sorted.length === 1) return sorted[0];
  const pos = (sorted.length - 1) * Math.min(1, Math.max(0, q));
  const base = Math.floor(pos), rest = pos - base;
  return base + 1 < sorted.length ? sorted[base] + rest * (sorted[base + 1] - sorted[base]) : sorted[base];
}
function ptParts(ms) {
  try {
    if (typeof Intl !== "undefined" && Intl.DateTimeFormat) {
      const fmt = new Intl.DateTimeFormat("en-US", {
        timeZone: "America/Los_Angeles",
        year: "numeric", month: "2-digit", day: "2-digit",
        hour: "2-digit", minute: "2-digit", second: "2-digit",
        weekday: "short", hour12: false
      });
      const map = {};
      for (const p of fmt.formatToParts(new Date(ms))) map[p.type] = p.value;
      const hour = Number(map.hour) % 24;
      return {
        year: Number(map.year), month: Number(map.month), day: Number(map.day),
        hour, minute: Number(map.minute), second: Number(map.second),
        weekday: map.weekday
      };
    }
  } catch (_) {}
  const d = new Date(ms - 8 * HOUR);
  const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  return {
    year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate(),
    hour: d.getUTCHours(), minute: d.getUTCMinutes(), second: d.getUTCSeconds(),
    weekday: names[d.getUTCDay()]
  };
}
function nextPeakWindow(now) {
  const baseMs = now - (ptParts(now).hour * 3600 + ptParts(now).minute * 60 + ptParts(now).second) * 1000;
  for (let offset = 0; offset < 10; offset++) {
    const approxMid = baseMs + offset * DAY + 12 * HOUR;
    const p = ptParts(approxMid);
    if (p.weekday === "Sun") continue;
    const startGuess = approxMid - (p.hour - 10) * HOUR - p.minute * 60000 - p.second * 1000;
    const ps = ptParts(startGuess);
    const start = startGuess - (ps.hour - 10) * HOUR - ps.minute * 60000 - ps.second * 1000;
    const end = start + 6 * HOUR;
    if (end > now) return { peakStart: start, peakEnd: end };
  }
  const fallback = now + HOUR;
  return { peakStart: fallback, peakEnd: fallback + 6 * HOUR };
}
function antigravityForecast(events, now) {
  const sorted = (events || []).filter(e => {
    const t = timestamp(e?.announced_at);
    return t !== null && t <= now;
  }).sort((a, b) => timestamp(b.announced_at) - timestamp(a.announced_at));
  if (sorted.length < 2) return null;
  const latest = timestamp(sorted[0].announced_at);
  const cutoff = latest - 45 * DAY;
  const recent = sorted.filter(e => timestamp(e.announced_at) >= cutoff);
  const sample = recent.length >= 4 ? recent : sorted.slice(0, Math.min(6, sorted.length));
  const gaps = [];
  for (let i = 0; i < sample.length - 1; i++) {
    const diff = (timestamp(sample[i].announced_at) - timestamp(sample[i + 1].announced_at)) / DAY;
    if (diff > 0) gaps.push(diff);
  }
  if (!gaps.length) return null;
  const sortedGaps = [...gaps].sort((a, b) => a - b);
  const medianDays = quantile(sortedGaps, 0.5);
  const recentMeanDays = gaps.reduce((s, v) => s + v, 0) / gaps.length;
  const elapsedDays = Math.max(0, (now - latest) / DAY);
  const ratio = medianDays > 0 ? elapsedDays / medianDays : 0;
  const tier = ratio > 1.15 ? "overdue" : ratio >= 0.70 ? "inWindow" : "cooling";
  const { peakStart, peakEnd } = nextPeakWindow(now);
  return { tier, medianDays, recentMeanDays, elapsedDays, ratio, peakStart, peakEnd };
}
function elapsed(ms) {
  const hours = Math.max(0, Math.floor(ms / HOUR));
  return `${Math.floor(hours / 24)} 天 ${hours % 24} 小时`;
}
function model(status, history, now) {
  const d = status?.body?.data;
  const records = (history?.body?.data || []).filter(e => timestamp(e.announced_at) <= now)
    .sort((a,b) => timestamp(b.announced_at) - timestamp(a.announced_at)).slice(0,3);
  const result = {platform:"codex", phase:"unavailable", records, last:null, deadline:null, total:null, average:null,
    median:null, forecast:null, checkedAt:status?.checkedAt || null, stale:!d || Boolean(status.issue), watch:false};
  if (!d) return result;
  result.stale = result.stale || now - status.checkedAt > HOUR || now < status.checkedAt ||
    now - timestamp(status.body.meta.generated_at) > 6 * HOUR;
  const last = timestamp(d.latest_reset?.announced_at) ?? timestamp(d.stats.last_reset_at);
  result.last = last !== null && last <= now ? last : null;
  result.total = d.stats.total;
  result.average = typeof d.stats.avg_interval_days === "number" && Number.isFinite(d.stats.avg_interval_days)
    && d.stats.avg_interval_days > 0 ? d.stats.avg_interval_days : null;
  if (d.scheduled_reset?.status === "scheduled") {
    result.deadline = timestamp(d.scheduled_reset.scheduled_for);
    result.phase = result.deadline === null ? "undated" : result.deadline > now ? "scheduled" : "awaiting";
  } else {
    result.phase = result.last === null ? "unknown" : "elapsed";
    const expiry = timestamp(d.active_watch?.expires_at);
    result.watch = expiry !== null && expiry > now;
  }
  return result;
}
function antigravityModel(record, now) {
  const valid = (record?.events || []).filter(e => {
    const t = timestamp(e?.announced_at);
    return t !== null && t <= now;
  }).sort((a, b) => timestamp(b.announced_at) - timestamp(a.announced_at));
  const result = {
    platform: "antigravity",
    phase: "unavailable",
    records: valid.slice(0, 3),
    last: valid.length ? timestamp(valid[0].announced_at) : null,
    deadline: null,
    total: valid.length ? valid.length : null,
    average: null,
    median: null,
    forecast: null,
    checkedAt: record?.checkedAt || null,
    stale: !valid.length || Boolean(record?.issue),
    watch: false
  };
  if (!valid.length) return result;
  const genAt = Number.isFinite(record.generatedAt) ? record.generatedAt : result.last;
  result.stale = result.stale || !Number.isFinite(record.checkedAt) || now - record.checkedAt > HOUR ||
    now < record.checkedAt || (genAt && now - genAt > 6 * HOUR);
  const fc = antigravityForecast(valid, now);
  result.forecast = fc;
  if (fc) {
    result.average = fc.recentMeanDays;
    result.median = fc.medianDays;
    if (fc.tier === "overdue" || fc.tier === "inWindow") {
      result.phase = "forecast";
      result.watch = true;
    } else {
      result.phase = "elapsed";
    }
  } else {
    result.phase = result.last === null ? "unknown" : "elapsed";
  }
  return result;
}
const PARAM_MODIFIERS = ["url", "open", "web", "toggle", "switch", "cycle", "切换"];
function parseParamTokens(param) {
  return (typeof param === "string" ? param : "")
    .trim().toLowerCase().split(/[\s,+|;]+/).filter(Boolean);
}
function shouldSetWidgetURL(param) {
  const tokens = parseParamTokens(param);
  return tokens.includes("url") || tokens.includes("open") || tokens.includes("web");
}
function isToggleParam(param) {
  const tokens = parseParamTokens(param);
  return tokens.some(t => ["toggle", "switch", "cycle", "切换"].includes(t));
}
function resolveViewMode(param, family, settings) {
  const tokens = parseParamTokens(param).filter(t => !PARAM_MODIFIERS.includes(t));
  const raw = tokens[0] || "";
  const primary = settings?.primaryPlatform === "antigravity" ? "antigravity" : "codex";
  if (raw === "codex" || raw === "c") return { mode: "single", platform: "codex" };
  if (raw === "antigravity" || raw === "ag" || raw === "反重力") return { mode: "single", platform: "antigravity" };
  if (raw === "both" || raw === "dual" || raw === "all" || raw === "双平台") return { mode: "both", platform: primary };
  const def = settings?.defaultMode || "auto";
  if (def === "codex") return { mode: "single", platform: "codex" };
  if (def === "antigravity") return { mode: "single", platform: "antigravity" };
  if (def === "both") return { mode: "both", platform: primary };
  if (family === "medium" || family === "large" || family === "extraLarge") return { mode: "both", platform: primary };
  return { mode: "single", platform: primary };
}
function cycleSettings(settings, family) {
  const fam = ["small", "medium", "large", "extraLarge"].includes(family) ? family : (settings?.lastFamily || "small");
  const cur = resolveViewMode("", fam, settings);
  if (cur.mode === "single" && cur.platform === "codex") {
    return { ...settings, defaultMode: "antigravity", primaryPlatform: "antigravity", lastFamily: fam };
  }
  if (cur.mode === "single" && cur.platform === "antigravity") {
    return { ...settings, defaultMode: "both", primaryPlatform: "codex", lastFamily: fam };
  }
  return { ...settings, defaultMode: "codex", primaryPlatform: "codex", lastFamily: fam };
}
function crossPlatformAlert(viewingPlatform, codexM, agM) {
  if (viewingPlatform === "codex") {
    if (agM?.forecast?.tier === "overdue") return { platform: "antigravity", text: "⚡ 反重力超期高概率 · 关注重置" };
    if (agM?.forecast?.tier === "inWindow") return { platform: "antigravity", text: "⚡ 反重力进入预测窗口" };
    return null;
  }
  if (codexM?.phase === "scheduled") return { platform: "codex", text: "⚡ Codex 已公布重置计划" };
  if (codexM?.phase === "awaiting") return { platform: "codex", text: "⚡ Codex 已到点等待确认" };
  if (codexM?.phase === "undated") return { platform: "codex", text: "⚡ Codex 已有待定重置计划" };
  if (codexM?.watch) return { platform: "codex", text: "⚡ Codex 观察窗口活跃" };
  return null;
}
function resolveWidgetURL(view, codexM, agM) {
  if (view.mode === "single") return SITE_URLS[view.platform] || SITE_URLS.codex;
  const codexHot = codexM && (codexM.phase === "scheduled" || codexM.phase === "awaiting" || codexM.phase === "undated" || codexM.watch);
  const agHot = Boolean(agM?.watch);
  if (agHot && !codexHot) return SITE_URLS.antigravity;
  if (codexHot && !agHot) return SITE_URLS.codex;
  return SITE_URLS[view.platform] || SITE_URLS.codex;
}
function retryTime(header, now) {
  if (!header) return now + REFRESH_MS;
  const seconds = /^\d+$/.test(String(header)) ? Number(header) : null;
  const date = seconds !== null ? now + seconds * 1000 : Date.parse(header);
  return Number.isFinite(date) ? Math.max(now + 60000, date) : now + REFRESH_MS;
}
function nextRefresh(m, now) {
  const dates = [now + REFRESH_MS];
  if (m.phase === "scheduled" && m.deadline) dates.push(m.deadline);
  if ((m.phase === "elapsed" || m.phase === "forecast") && m.last !== null) {
    dates.push(m.last + (Math.floor((now - m.last) / HOUR) + 1) * HOUR);
  }
  return new Date(Math.max(now + 1000, Math.min(...dates)));
}
function combinedNextRefresh(view, codexM, agM, now) {
  const candidates = [];
  if (view.mode === "both" || view.platform === "codex") candidates.push(nextRefresh(codexM, now).getTime());
  if (view.mode === "both" || view.platform === "antigravity") candidates.push(nextRefresh(agM, now).getTime());
  return new Date(Math.min(...candidates));
}
// MODEL END

// UPDATE START — Only an explicit in-app confirmation may replace this script.
function newerVersion(a,b) {
  if(!/^\d+\.\d+\.\d+$/.test(a)||!/^\d+\.\d+\.\d+$/.test(b))return false;
  const x=a.split('.').map(Number),y=b.split('.').map(Number);
  for(let i=0;i<3;i++){if(x[i]!==y[i])return x[i]>y[i]}return false;
}
function sha256(value) {
  const str=unescape(encodeURIComponent(value)),bytes=[];
  for(let i=0;i<str.length;i++)bytes.push(str.charCodeAt(i));
  const bitLength=bytes.length*8;bytes.push(128);
  while(bytes.length%64!==56)bytes.push(0);
  for(let i=7;i>=0;i--)bytes.push(i>=4?0:(bitLength>>>(i*8))&255);
  const K=[0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
  const H=[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
  const ro=(x,n)=>(x>>>n)|(x<<(32-n));
  for(let offset=0;offset<bytes.length;offset+=64){
    const w=new Int32Array(64);
    for(let i=0;i<16;i++)w[i]=(bytes[offset+i*4]<<24)|(bytes[offset+i*4+1]<<16)|(bytes[offset+i*4+2]<<8)|bytes[offset+i*4+3];
    for(let i=16;i<64;i++){const a=w[i-15],b=w[i-2];w[i]=(w[i-16]+(ro(a,7)^ro(a,18)^(a>>>3))+w[i-7]+(ro(b,17)^ro(b,19)^(b>>>10)))|0}
    let [a,b,c,d,e,f,g,h]=H;
    for(let i=0;i<64;i++){const one=(h+(ro(e,6)^ro(e,11)^ro(e,25))+((e&f)^(~e&g))+K[i]+w[i])|0;const two=((ro(a,2)^ro(a,13)^ro(a,22))+((a&b)^(a&c)^(b&c)))|0;h=g;g=f;f=e;e=(d+one)|0;d=c;c=b;b=a;a=(one+two)|0}
    [a,b,c,d,e,f,g,h].forEach((n,i)=>{H[i]=(H[i]+n)|0});
  }
  return H.map(n=>(n>>>0).toString(16).padStart(8,'0')).join('');
}
function validateUpdate(info) {
  if(info?.product!=="codex-resets-scriptable" || !/^\d+\.\d+\.\d+$/.test(info.version) ||
    !/^[a-f0-9]{64}$/.test(info.sha256) || !/^https:\/\/raw\.githubusercontent\.com\/SOSO-245\/mac-desktop-widgets\/(?:v[0-9][\w.-]*|[a-f0-9]{40})\/projects\/codex-resets\/scriptable\/CodexResets\.js$/.test(info.url))
    throw Error("更新信息不符合预期，原脚本保持不变。");
  return info;
}
async function scriptUpdate() {
  async function notice(title,message){const a=new Alert();a.title=title;a.message=message;a.addAction("好");await a.presentAlert()}
  try {
    const req=new Request("https://raw.githubusercontent.com/SOSO-245/mac-desktop-widgets/main/updates/codex-resets-scriptable.json");
    req.timeoutInterval=12;const info=validateUpdate(await req.loadJSON());
    if(req.response?.statusCode!==200)throw Error("暂时无法连接更新源，请稍后重试。");
    if(!newerVersion(info.version,SCRIPT_VERSION)){await notice("已是最新版本",`当前版本 ${SCRIPT_VERSION}`);return}
    const ask=new Alert();ask.title=`更新到 ${info.version}？`;ask.message=String(info.notes||"改进和修复。").slice(0,1200)+"\n\n确认后将从本项目 GitHub 下载、校验并替换当前脚本，保留旧版备份。";
    ask.addAction("更新脚本");ask.addCancelAction("暂不更新");if(await ask.presentAlert()!==0)return;
    const download=new Request(info.url);download.timeoutInterval=20;const code=await download.loadString();
    if(download.response?.statusCode!==200||code.length>200000||sha256(code)!==info.sha256||!code.includes('// codex-resets-scriptable')||!code.includes(`const SCRIPT_VERSION = "${info.version}";`))throw Error("更新文件校验失败，原脚本保持不变。");
    const name=Script.name();if(!name||/[\/\\]/.test(name))throw Error("无法定位当前脚本，请手动替换代码。");
    const candidates=[];
    for(const isCloud of [false,true]){
      try{const manager=isCloud?FileManager.iCloud():FileManager.local();const path=manager.joinPath(manager.documentsDirectory(),name+".js");if(manager.fileExists(path)&&!candidates.some(x=>x.path===path))candidates.push({manager,path,isCloud})}catch(_){}
    }
    if(candidates.length!==1)throw Error("发现多个同名脚本或无法定位。为避免覆盖错误文件，请手动替换当前脚本代码。");
    const {manager,path,isCloud}=candidates[0];if(isCloud)await manager.downloadFileFromiCloud(path);
    const old=manager.readString(path);if(!old.includes('// codex-resets-scriptable'))throw Error("当前文件不匹配，已停止替换。");
    const backupDir=manager.joinPath(manager.documentsDirectory(),"CodexResetsScriptBackups");if(!manager.fileExists(backupDir))manager.createDirectory(backupDir,true);
    const stamp=String(Date.now()),backup=manager.joinPath(backupDir,stamp+"-"+name+".txt"),pending=manager.joinPath(backupDir,stamp+"-new.txt");
    manager.writeString(pending,code);if(sha256(manager.readString(pending))!==info.sha256)throw Error("暂存文件校验失败。");
    manager.move(path,backup);
    try{manager.move(pending,path)}catch(e){if(!manager.fileExists(path))manager.move(backup,path);throw e}
    await notice("脚本已更新","请退出当前预览后重新运行。原脚本保留在 CodexResetsScriptBackups 文件夹，组件无需重新添加。");
  }catch(e){await notice("暂未完成更新",String(e.message||e))}
}
// UPDATE END

const fm = FileManager.local();
const cacheDir = fm.joinPath(fm.documentsDirectory(), "CodexResetsMobile-v1");
try { if (!fm.fileExists(cacheDir)) fm.createDirectory(cacheDir, true); } catch (_) {}

function readSettings() {
  try {
    const raw = fm.readString(fm.joinPath(cacheDir, "settings.json"));
    const s = JSON.parse(raw);
    return {
      defaultMode: ["auto", "codex", "antigravity", "both"].includes(s?.defaultMode) ? s.defaultMode : "auto",
      primaryPlatform: s?.primaryPlatform === "antigravity" ? "antigravity" : "codex",
      lastFamily: ["small", "medium", "large", "extraLarge"].includes(s?.lastFamily) ? s.lastFamily : "small"
    };
  } catch (_) { return { defaultMode: "auto", primaryPlatform: "codex", lastFamily: "small" }; }
}
function saveSettings(s) {
  try { fm.writeString(fm.joinPath(cacheDir, "settings.json"), JSON.stringify(s)); } catch (_) {}
}
function readCache(kind) {
  try {
    const raw = fm.readString(fm.joinPath(cacheDir, kind + ".json"));
    if (raw.length > 256000) return null;
    const c = JSON.parse(raw);
    if (kind === "antigravity") {
      if (c.events && (!Array.isArray(c.events) || !Number.isFinite(c.checkedAt))) return null;
      return c;
    }
    if (c.body) validate(c.body, kind);
    if (c.body && !Number.isFinite(c.checkedAt)) return null;
    return c;
  } catch (_) { return null; }
}
function saveCache(kind, value) {
  try { fm.writeString(fm.joinPath(cacheDir, kind + ".json"), JSON.stringify(value)); } catch (_) {}
}
function header(response, name) {
  const entries = response?.headers || {};
  const key = Object.keys(entries).find(k => k.toLowerCase() === name.toLowerCase());
  return key ? entries[key] : null;
}
async function fetchData(kind, force) {
  const old = readCache(kind), now = Date.now();
  if (old?.retryAt > now) return {...old, issue:true};
  if (!force && old?.body && now >= old.checkedAt && now - old.checkedAt < REFRESH_MS) return old;
  try {
    const req = new Request(API + (kind === "status" ? "status" : "resets?limit=3&order=desc"));
    req.timeoutInterval = 8;
    req.headers = {Accept:"application/json", "Cache-Control":"no-cache"};
    if (old?.etag && old.body) req.headers["If-None-Match"] = old.etag;
    const raw = await req.loadString(), code = req.response?.statusCode;
    if (code === 429) {
      const cached = {...(old || {}), retryAt:retryTime(header(req.response,"retry-after"),now), issue:true};
      saveCache(kind,cached); return cached;
    }
    if (code === 304 && old?.body) {
      const cached = {...old,checkedAt:now,issue:false,retryAt:0};saveCache(kind,cached);return cached;
    }
    if (code !== 200 || raw.length > 256000) throw new Error("请求失败");
    const body = validate(JSON.parse(raw),kind);
    const cached = {body,checkedAt:now,etag:header(req.response,"etag"),issue:false,retryAt:0};
    saveCache(kind,cached);return cached;
  } catch (_) { return {...(old || {}),issue:true}; }
}
async function fetchAntigravity(force) {
  const old = readCache("antigravity"), now = Date.now();
  if (!force && old?.events?.length && now >= old.checkedAt && now - old.checkedAt < REFRESH_MS) return old;
  let retryAt = old?.retryAt || 0;
  let backupRetryAt = old?.backupRetryAt || 0;
  if (retryAt <= now) {
    try {
      const req = new Request(AG_WEBSITE);
      req.timeoutInterval = 8;
      req.headers = {Accept:"text/html", "Cache-Control":"no-cache"};
      if (old?.etag && old?.events?.length) req.headers["If-None-Match"] = old.etag;
      if (old?.lastModified && old?.events?.length) req.headers["If-Modified-Since"] = old.lastModified;
      const raw = await req.loadString(), code = req.response?.statusCode;
      if (code === 429) {
        retryAt = retryTime(header(req.response, "retry-after"), now);
      } else if (code === 304 && old?.events?.length) {
        const cached = {
          ...old,
          checkedAt: now,
          issue: false,
          retryAt: 0
        };
        saveCache("antigravity", cached);
        return cached;
      } else if (code === 200 && raw.length <= 512000) {
        const events = parseAntigravityHTML(raw);
        const cached = {
          events,
          generatedAt: now,
          checkedAt: now,
          etag: header(req.response, "etag") || old?.etag || null,
          lastModified: header(req.response, "last-modified") || old?.lastModified || null,
          backupEtag: old?.backupEtag || null,
          retryAt: 0,
          backupRetryAt,
          issue: false
        };
        saveCache("antigravity", cached);
        return cached;
      }
    } catch (_) {}
  }
  if (backupRetryAt <= now) {
    try {
      const req = new Request(AG_BACKUP_API);
      req.timeoutInterval = 8;
      req.headers = {Accept:"application/json", "Cache-Control":"no-cache"};
      if (old?.backupEtag && old?.events?.length) req.headers["If-None-Match"] = old.backupEtag;
      const raw = await req.loadString(), code = req.response?.statusCode;
      if (code === 429) {
        backupRetryAt = retryTime(header(req.response, "retry-after"), now);
      } else if (code === 304 && old?.events?.length) {
        const cached = {
          ...old,
          checkedAt: now,
          issue: false,
          retryAt,
          backupRetryAt: 0
        };
        saveCache("antigravity", cached);
        return cached;
      } else if (code === 200 && raw.length <= 256000) {
        const parsed = parseAntigravityBackup(JSON.parse(raw));
        const cached = {
          events: parsed.events,
          generatedAt: parsed.generatedAt,
          checkedAt: now,
          etag: old?.etag || null,
          lastModified: old?.lastModified || null,
          backupEtag: header(req.response, "etag") || old?.backupEtag || null,
          retryAt,
          backupRetryAt: 0,
          issue: false
        };
        saveCache("antigravity", cached);
        return cached;
      }
    } catch (_) {}
  }
  const failed = { ...(old || {}), retryAt, backupRetryAt, issue: true };
  if (retryAt > now || backupRetryAt > now) saveCache("antigravity", failed);
  return failed;
}

const rawParam = typeof args !== "undefined" ? args?.widgetParameter : "";
const inWidget = Boolean(config.runsInWidget);
const inApp = !inWidget && Boolean(config.runsInApp);
const autoToggle = !inWidget && (!inApp || isToggleParam(rawParam) || (typeof args !== "undefined" && args?.queryParameters?.action === "toggle"));
const forceFetch = inApp && !autoToggle;
const [statusRes, historyRes, agRes] = await Promise.all([
  fetchData("status", forceFetch),
  fetchData("history", forceFetch),
  fetchAntigravity(forceFetch)
]);
const now = Date.now();
const codexM = model(statusRes, historyRes, now);
const agM = antigravityModel(agRes, now);

const C = {
  white: new Color("F5F7FF"),
  dim: new Color("ACBED5"),
  muted: new Color("7F96B1"),
  green: new Color("60FFBC"),
  pink: new Color("FF59A3"),
  cyan: new Color("2ECCFF")
};
const font = (n, bold = false) => bold ? Font.boldSystemFont(n) : Font.mediumSystemFont(n);
function text(parent, value, size = 12, color = C.white, bold = false) {
  const t = parent.addText(String(value));
  t.font = font(size, bold);
  t.textColor = color;
  t.lineLimit = 1;
  t.minimumScaleFactor = 0.65;
  return t;
}
function row(parent, spacing = 0) { const s = parent.addStack(); s.layoutHorizontally(); s.centerAlignContent(); s.spacing = spacing; return s; }
function column(parent, spacing = 3) { const s = parent.addStack(); s.layoutVertically(); s.spacing = spacing; return s; }
function formatDate(time) {
  if (time === null || !Number.isFinite(time)) return "—";
  const d = new Date(time), p = n => String(n).padStart(2, "0");
  return `${p(d.getMonth() + 1)}/${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
}
function formatShortTime(time) {
  if (time === null || !Number.isFinite(time)) return "—";
  const d = new Date(time), p = n => String(n).padStart(2, "0");
  return `${p(d.getHours())}:${p(d.getMinutes())}`;
}
function timeLabel(time) { return time ? formatDate(time).split(" ")[1] : "待更新"; }
function rule(parent) { const s = parent.addStack(); s.size = new Size(0, 1); s.backgroundColor = new Color("FFFFFF", 0.13); }
function stat(parent, title, value, color = C.white) {
  const s = column(parent, 2); text(s, title, 10, C.dim); text(s, value, 15, color, true); return s;
}
function platformMeta(p) {
  return p === "antigravity"
    ? { name: "反重力重置", short: "反重力", accent: C.cyan, credit: "Antigravity Reset ↗" }
    : { name: "Codex 重置", short: "Codex", accent: C.pink, credit: "Codex Resets ↗" };
}
function headingText(m) {
  if (m.platform === "antigravity" && m.phase === "forecast") {
    return m.forecast?.tier === "overdue" ? "高概率预测窗口" : "进入预测窗口";
  }
  return {
    scheduled: "计划重置倒计时",
    awaiting: "已到计划时间",
    undated: "已有重置计划",
    forecast: "进入预测窗口",
    elapsed: "已重置",
    unknown: "暂无重置记录",
    unavailable: "暂时无法更新"
  }[m.phase] || "暂无重置记录";
}
function primaryTint(m) {
  if (m.stale) return C.dim;
  if (m.platform === "codex" && (m.phase === "scheduled" || m.phase === "awaiting" || m.phase === "undated" || m.watch)) return C.pink;
  if (m.platform === "antigravity" && m.watch) return C.cyan;
  return C.green;
}
function subtitleText(m) {
  if (m.platform === "codex") {
    if (m.deadline !== null) return "计划 " + formatDate(m.deadline);
    if (m.watch) return "观察中 · 尚无明确计划";
    if (m.phase === "unavailable") return "打开脚本重试";
    if (m.phase === "undated") return "等待公布具体时间";
    return "暂无重置计划";
  }
  if (m.phase === "unavailable") return "打开脚本重试";
  if (m.forecast) {
    const fc = m.forecast;
    const pct = Math.round(fc.ratio * 100);
    if (fc.tier === "overdue") return `超期 · 已达中位 ${pct}%`;
    if (fc.tier === "inWindow") return `美西高峰 ${formatDate(fc.peakStart).split(" ")[0]} ${formatShortTime(fc.peakStart)}`;
    return `冷却中 · 中位 ${fc.medianDays.toFixed(1)} 天`;
  }
  return "等待更多重置记录";
}
function addMainMetric(parent, m, size, timerSize) {
  const tint = primaryTint(m);
  if (m.phase === "scheduled" && m.deadline !== null) {
    const t = parent.addDate(new Date(m.deadline));
    t.applyTimerStyle();
    t.font = font(timerSize, true);
    t.textColor = tint;
    t.lineLimit = 1;
    t.minimumScaleFactor = 0.5;
    return;
  }
  let value = "—";
  if (m.phase === "elapsed" || m.phase === "forecast") value = m.last !== null ? elapsed(now - m.last) : "—";
  else if (m.phase === "awaiting") value = "等待确认";
  else if (m.phase === "undated") value = "时间待定";
  text(parent, value, size, tint, true);
}

let settings = readSettings();
let family = config.widgetFamily;
let quickToggled = false;
let cancelled = false;
if (inWidget) {
  if (["small", "medium", "large", "extraLarge"].includes(family) && settings.lastFamily !== family) {
    settings = { ...settings, lastFamily: family };
    saveSettings(settings);
  }
} else if (autoToggle) {
  settings = cycleSettings(settings, family);
  saveSettings(settings);
  family = ["small", "medium", "large", "extraLarge"].includes(family) ? family : (settings.lastFamily || "small");
  quickToggled = true;
} else {
  function modeDesc(s) {
    if (s.defaultMode === "both") return "全部尺寸双平台同屏";
    if (s.defaultMode === "codex") return "单平台：Codex";
    if (s.defaultMode === "antigravity") return "单平台：反重力";
    return `智能（中大号双平台 / 小号${s.primaryPlatform === "antigravity" ? "反重力" : "Codex"}）`;
  }
  function nextModeLabel(s) {
    const next = cycleSettings(s, s.lastFamily || "small");
    if (next.defaultMode === "antigravity") return "反重力重置";
    if (next.defaultMode === "both") return "双平台同屏";
    return "Codex 重置";
  }
  while (true) {
    const a = new Alert();
    a.title = "重置监测";
    a.message = `当前默认：${modeDesc(settings)}\n桌面点小组件免菜单切换：背面 When Interacting 选「Run Script」，Parameter 填 toggle。`;
    a.addAction(`一键切换 → ${nextModeLabel(settings)}`);
    a.addAction("预览小号");
    a.addAction("预览中号");
    a.addAction("预览大号");
    a.addAction("切换显示模式 / 平台");
    a.addAction(`检查脚本更新 · ${SCRIPT_VERSION}`);
    a.addCancelAction("取消");
    const choice = await a.presentSheet();
    if (choice === -1) { cancelled = true; break; }
    if (choice === 0) {
      settings = cycleSettings(settings, family);
      saveSettings(settings);
      family = ["small", "medium", "large", "extraLarge"].includes(family) ? family : (settings.lastFamily || "small");
      quickToggled = true;
      break;
    }
    if (choice === 4) {
      const m = new Alert();
      m.title = "选择默认显示模式";
      m.message = "Parameter 留空或填 toggle 时按此设置显示。";
      m.addAction("智能默认（小号单平台：Codex + 中大号双平台）");
      m.addAction("智能默认（小号单平台：反重力 + 中大号双平台）");
      m.addAction("始终单平台：Codex 重置");
      m.addAction("始终单平台：反重力重置");
      m.addAction("全部尺寸：双平台同屏");
      m.addCancelAction("返回");
      const pick = await m.presentSheet();
      const lastFamily = settings.lastFamily || "small";
      if (pick === 0) settings = { defaultMode: "auto", primaryPlatform: "codex", lastFamily };
      else if (pick === 1) settings = { defaultMode: "auto", primaryPlatform: "antigravity", lastFamily };
      else if (pick === 2) settings = { defaultMode: "codex", primaryPlatform: "codex", lastFamily };
      else if (pick === 3) settings = { defaultMode: "antigravity", primaryPlatform: "antigravity", lastFamily };
      else if (pick === 4) settings = { defaultMode: "both", primaryPlatform: settings.primaryPlatform, lastFamily };
      if (pick >= 0 && pick <= 4) saveSettings(settings);
      continue;
    }
    if (choice === 5) { await scriptUpdate(); continue; }
    family = ["small", "medium", "large"][choice - 1] || "medium";
    break;
  }
}

if (!cancelled) {
family = ["small", "medium", "large", "extraLarge"].includes(family) ? family : "small";
const small = family === "small", large = family === "large" || family === "extraLarge";
const view = resolveViewMode(rawParam, family, settings);

const w = new ListWidget(), bg = new LinearGradient();
if (view.mode === "single" && view.platform === "antigravity") {
  bg.colors = [new Color("0E344D"), new Color("091426"), new Color("162640")];
} else {
  bg.colors = [new Color("143D45"), new Color("0B1428"), new Color("292344")];
}
bg.locations = [0, 0.5, 1]; bg.startPoint = new Point(0, 0); bg.endPoint = new Point(1, 1);
w.backgroundGradient = bg;
if (shouldSetWidgetURL(rawParam)) w.url = resolveWidgetURL(view, codexM, agM);
w.refreshAfterDate = quickToggled ? new Date(now + 1000) : combinedNextRefresh(view, codexM, agM, now);
w.setPadding(small ? 10 : 12, small ? 14 : 16, small ? 10 : 12, small ? 14 : 16);
w.spacing = 0;

if (view.mode === "both") {
  if (small) {
    const head = row(w, 4);
    text(head, "⟳", 14, C.green, true);
    text(head, "双平台监测", 11, C.white, true);
    head.addSpacer();
    text(head, (codexM.stale && agM.stale) ? "缓存" : timeLabel(codexM.checkedAt || agM.checkedAt), 9, C.dim);
    w.addSpacer(4);
    for (const [idx, pm] of [codexM, agM].entries()) {
      const meta = platformMeta(pm.platform);
      const box = column(w, 1);
      const top = row(box, 4);
      text(top, "●", 8, meta.accent, true);
      text(top, meta.short, 10, C.dim, true);
      top.addSpacer();
      text(top, pm.watch ? "提醒" : (pm.phase === "scheduled" ? "计划" : "正常"), 9, primaryTint(pm), true);
      addMainMetric(box, pm, 16, 17);
      if (idx === 0) { w.addSpacer(4); rule(w); w.addSpacer(4); }
    }
    w.addSpacer();
    text(w, "Codex · 反重力 ↗", 8, C.muted);
  } else {
    const head = row(w, 6);
    text(head, "⟳", 17, C.green, true);
    text(head, "重置监测 · 双平台", 14, C.white, true);
    head.addSpacer();
    const anyStale = codexM.stale || agM.stale;
    text(head, (anyStale ? "缓存 · " : "") + timeLabel(codexM.checkedAt || agM.checkedAt), 10, C.dim);
    w.addSpacer(large ? 8 : 5);

    const cols = row(w, 10);
    for (const pm of [codexM, agM]) {
      const meta = platformMeta(pm.platform);
      const col = column(cols, 2);
      const titleRow = row(col, 4);
      text(titleRow, "●", 9, meta.accent, true);
      text(titleRow, meta.name, 11, C.white, true);
      titleRow.addSpacer();
      text(col, headingText(pm), 9, C.dim);
      addMainMetric(col, pm, 18, 19);
      text(col, subtitleText(pm), 9, C.dim);
      const summary = pm.platform === "codex"
        ? `累计 ${pm.total === null ? "—" : pm.total + " 次"} · 均值 ${pm.average === null ? "—" : pm.average.toFixed(1) + "天"}`
        : `统计 ${pm.total === null ? "—" : pm.total + " 次"} · 中位 ${pm.median === null ? "—" : pm.median.toFixed(1) + "天"}`;
      text(col, summary, 8, C.muted);
    }

    if (large) {
      w.addSpacer(8); rule(w); w.addSpacer(8);
      const recRow = row(w, 10);
      for (const pm of [codexM, agM]) {
        const meta = platformMeta(pm.platform);
        const col = column(recRow, 4);
        text(col, `${meta.short} 最近记录`, 10, meta.accent, true);
        if (!pm.records.length) {
          text(col, "暂无记录", 10, C.dim);
        } else {
          for (const e of pm.records.slice(0, 3)) {
            const line = row(col, 4);
            text(line, "•", 10, meta.accent, true);
            text(line, formatDate(timestamp(e.announced_at)), 10, C.white, true);
            line.addSpacer();
            text(line, resetTypeLabel(e.reset_type), 9, C.dim);
          }
        }
      }
    }

    w.addSpacer();
    const foot = row(w);
    foot.url = resolveWidgetURL(view, codexM, agM);
    text(foot, "Codex Resets · Antigravity ↗", 9, C.muted);
    foot.addSpacer();
    text(foot, anyStale ? "缓存 · 非个人额度" : "双源公告追踪", 9, C.muted);
  }
} else {
  const m = view.platform === "antigravity" ? agM : codexM;
  const meta = platformMeta(m.platform);
  const otherAlert = crossPlatformAlert(m.platform, codexM, agM);
  if (otherAlert) {
    const alertColor = otherAlert.platform === "antigravity" ? C.cyan : C.pink;
    text(w, otherAlert.text, small ? 9 : 10, alertColor, true);
    w.addSpacer(small ? 3 : 4);
  }
  const head = row(w, 5);
  text(head, "⟳", small ? 15 : 18, meta.accent, true);
  text(head, meta.name, small ? 12 : 15, C.white, true);
  head.addSpacer();
  if (!small) text(head, (m.stale ? "缓存 · " : "") + timeLabel(m.checkedAt), 10, C.dim);
  w.addSpacer(large ? 10 : 5);

  const main = large || small ? w : row(w, 12);
  const primary = large || small ? main : column(main, 3);
  text(primary, headingText(m), small ? 10 : 11, C.dim);
  if (large || small) primary.addSpacer(3);
  addMainMetric(primary, m, small ? 21 : large ? 30 : 25, small ? 24 : large ? 32 : 26);
  if (large || small) primary.addSpacer(4);
  text(primary, subtitleText(m), small ? 9 : 10, C.dim);

  if (!small && !large) {
    const side = column(main, 4);
    if (m.platform === "codex") {
      stat(side, "累计重置", m.total === null ? "—" : `${m.total} 次`);
      stat(side, "平均间隔", m.average === null ? "—" : `${m.average.toFixed(1)} 天`);
    } else {
      stat(side, "中位间隔", m.median === null ? "—" : `${m.median.toFixed(1)} 天`, C.cyan);
      stat(side, "平均间隔", m.average === null ? "—" : `${m.average.toFixed(1)} 天`);
    }
  }

  if (large) {
    w.addSpacer(10);
    const stats = row(w);
    stat(stats, "最近一次", formatDate(m.last));
    stats.addSpacer();
    if (m.platform === "codex") {
      stat(stats, "累计重置", m.total === null ? "—" : `${m.total} 次`);
      stats.addSpacer();
      stat(stats, "平均间隔", m.average === null ? "—" : `${m.average.toFixed(1)} 天`);
    } else {
      stat(stats, "中位间隔", m.median === null ? "—" : `${m.median.toFixed(1)} 天`, C.cyan);
      stats.addSpacer();
      stat(stats, "统计记录", m.total === null ? "—" : `${m.total} 次`);
    }
    w.addSpacer(8); rule(w); w.addSpacer(8);
    const rh = row(w);
    text(rh, "最近记录", 11, C.dim);
    rh.addSpacer();
    const historyStale = m.platform === "codex" ? historyRes.issue : agRes.issue;
    text(rh, historyStale ? "缓存记录" : "本地时间", 10, C.muted);
    w.addSpacer(6);
    if (!m.records.length) text(w, "暂无记录", 12, C.dim);
    m.records.forEach((e, i) => {
      const r = row(w, 6);
      text(r, "•", 13, meta.accent, true);
      text(r, formatDate(timestamp(e.announced_at)), 13, C.white, true);
      r.addSpacer();
      text(r, resetTypeLabel(e.reset_type), 11, C.dim);
      if (i < m.records.length - 1) w.addSpacer(6);
    });
  }

  w.addSpacer();
  if (small) {
    text(w, m.last !== null ? "上次 " + formatDate(m.last) : timeLabel(m.checkedAt), 9, C.dim);
    w.addSpacer(3);
    text(w, m.stale ? "缓存 · 点击查看来源" : "数据：" + meta.credit, 8, C.muted);
  } else {
    const foot = row(w);
    foot.url = resolveWidgetURL(view, codexM, agM);
    text(foot, "数据：" + meta.credit, 9, C.muted);
    foot.addSpacer();
    text(foot, m.stale ? "缓存 · 非个人额度" : "公告追踪 · 非个人额度", 9, C.muted);
  }
}

Script.setWidget(w);
if (!config.runsInWidget) {
  if (small) await w.presentSmall(); else if (large) await w.presentLarge(); else await w.presentMedium();
}
}
Script.complete();
