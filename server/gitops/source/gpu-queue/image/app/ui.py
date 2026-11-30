"""The management console: what a browser sees at the bare address.

A click carries no Authorization header. That is the whole reason the keyed
paths answered "Missing bearer token." when opened by hand - nothing is
embedded in the URL and nothing is lost on the way; a browser simply has no
key to send. So the key has to come from somewhere, and there are only two
places it can live:

  * baked into the page. Anyone on the tailnet who loads it can read it in
    the source, and a friend with the master key can drain the queue and
    read everyone's jobs. The page is served to exactly the people who are
    not supposed to have that power.
  * typed once into the page and kept in that tab. sessionStorage does not
    survive a new tab, a new window, or a reload of a closed one, and the
    value never leaves the browser - the fetches below are same-origin, so
    the key is sent only back to this queue.

The second is what this page does. The key is the queue's own control key -
the master key, the same one 'queue status' uses - and the page asks for it
once per tab, checks it against /queue/status before accepting it, and says
plainly when it is wrong rather than rendering an empty console.

What the console shows is what the app can answer without inventing a second
source of truth: the scheduler's own snapshot, the job table as the store
reads it, and the model list as LiteLLM reports it for that key. Nothing is
recomputed here. The panels refresh on a timer because the interesting part
- what is in flight, what the card is doing - changes between one look and
the next, and a console you have to reload manually is a console nobody
leaves open.

The page is HTML and the panels are built in the browser rather than by the
server for one reason: the fetches have to happen in the browser, since the
key lives there. Everything the page draws comes from the same JSON the CLI
reads.
"""

PAGE = """<!doctype html>
<meta charset="utf-8">
<title>gpu-queue</title>
<style>
 body { font-family: system-ui, sans-serif; max-width: 78ch; margin: 3rem auto;
        line-height: 1.45; color: #1a1a1a; background: #fbfbfa; }
 h1 { font-size: 1.2rem; } h2 { font-size: 1rem; margin: 1.6rem 0 .5rem; }
 code, .num { font-family: ui-monospace, monospace; }
 table { border-collapse: collapse; width: 100%; font-size: .85rem; }
 th, td { text-align: left; padding: .25rem .4rem; }
 th { border-bottom: 1px solid #999; } tr:nth-child(even) td { background: #f3f3f1; }
 .bad { color: #a22; } .good { color: #181; } .dim { color: #777; }
 .panel { border: 1px solid #ddd; border-radius: 6px; padding: .6rem .8rem;
          margin: .6rem 0; }
 button { font: inherit; }
</style>

<h1>gpu-queue</h1>
<p class="dim">Fair sharing in front of LiteLLM. This page reads the queue
itself; the key stays in this tab and is sent only back here.</p>
<div id="console"></div>

<script>
const REFRESH_MS = 5000;
const KEY_SLOT = "queue-key";

function esc(s) {
  return String(s).replace(/[&<>"]/g,
    c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}

async function api(path, method) {
  const r = await fetch(path, {
    method,
    headers: { Authorization: "Bearer " + sessionStorage.getItem(KEY_SLOT),
               "Content-Type": "application/json" },
  });
  const text = await r.text();
  let data;
  try { data = JSON.parse(text); } catch (e) { data = null; }
  if (!r.ok) {
    const why = data && data.detail ? data.detail : text;
    throw new Error(why);
  }
  return data === null ? text : data;
}

// ---------------------------------------------------------------- status

function statusPanel(s) {
  const g = s.gpu;
  const gpu = g.available
    ? esc(g.utilization_pct + "% busy, " + g.memory_free_mb + " MB free of "
        + g.memory_total_mb + " MB")
    : '<span class="bad">probe unavailable: ' + esc(g.reason) + "</span>";
  const rows = [];
  rows.push(["Admitting", s.draining
    ? '<span class="bad">draining - nothing new will be started</span>'
    : '<span class="good">yes</span>']);
  rows.push(["In flight",
    esc(s.inflight.heavy + " heavy, " + s.inflight.light + " light")
    + ' <span class="dim">(limits: ' + esc(s.limits.heavy) + " heavy, "
    + esc(s.limits.light_now) + " light now, floor "
    + esc(s.limits.light_floor) + " ceiling " + esc(s.limits.light_ceiling)
    + ")</span>"]);
  rows.push(["Waiting", esc(s.queued)
    + (s.queued ? ' <span class="dim">oldest ' + esc((s.oldest_wait_ms / 1000)
        | 0) + "s</span>" : "")]);
  rows.push(["Per person", esc(inflightBy(s.inflight.by_user))
    + (s.queued_by_user ? " · waiting " + esc(queuedBy(s.queued_by_user)) : "")]);
  rows.push(["GPU", gpu]);
  rows.push(["Job table", s.store === "connected"
    ? '<span class="good">connected</span>'
    : '<span class="bad">' + esc(s.store) + "</span>"]);
  rows.push(["Since start", esc(s.totals.admitted + " admitted, "
    + s.totals.rejected + " held back")]);
  return '<div class="panel"><h2>Now</h2><table>'
    + rows.map(r => "<tr><th>" + r[0] + '</th><td class="num">' + r[1]
        + "</td></tr>").join("")
    + "</table></div>";
}

function join(pairs) {
  return Object.entries(pairs).map(([k, v]) => k + " " + v).join(", ");
}
function inflightBy(by) { return join(by) || "nobody"; }
function queuedBy(by) { return join(by); }

// ------------------------------------------------------------------- jobs

function timeOf(v) {
  if (!v) return "";
  const d = new Date(v);
  return isNaN(d) ? String(v) : d.toLocaleString();
}

function jobsPanel(rows) {
  const cols = ["id", "who", "kind", "weight", "status", "model",
                "queued", "wait", "run", "error"];
  const cell = {
    id: r => esc(r.id),
    who: r => esc(r.key_alias || "(none)"),
    kind: r => esc(r.kind),
    weight: r => esc(r.weight),
    status: r => r.status === "done"
      ? '<span class="good">done</span>'
      : (["failed", "cancelled"].includes(r.status)
        ? '<span class="bad">' + esc(r.status) + "</span>"
        : esc(r.status)),
    model: r => esc(r.model),
    queued: r => esc(timeOf(r.queued_at)),
    wait: r => esc(ms(r.wait_ms)),
    run: r => esc(ms(r.duration_ms)),
    error: r => esc(r.error || ""),
  };
  const body = rows.map(r =>
    "<tr>" + cols.map(c => "<td>" + cell[c](r) + "</td>").join("") + "</tr>");
  return '<div class="panel"><h2>Jobs</h2><table><tr>'
    + cols.map(c => "<th>" + c + "</th>").join("") + "</tr>"
    + (rows.length ? body.join("")
        : '<tr><td colspan="10" class="dim">nothing in the last day</td></tr>')
    + "</table></div>";
}

function ms(v) {
  if (v === null || v === undefined) return "-";
  return v < 1000 ? v + "ms" : (v / 1000).toFixed(1) + "s";
}

// ----------------------------------------------------------------- models

function modelsPanel(m) {
  const names = (m.data || []).map(x => x.id);
  return '<div class="panel"><h2>Models this key may use</h2>'
    + (names.length
      ? "<ul>" + names.map(n => "<li><code>" + esc(n) + "</code></li>")
          .join("") + "</ul>"
      : '<p class="dim">none allowed for this key</p>')
    + "</div>";
}

// ------------------------------------------------------------ the console

async function draw() {
  const box = document.getElementById("console");
  const errors = [];
  try {
    const status = await api("/queue/status");
    let jobs = [], models = [];
    try { jobs = await api("/queue/jobs?limit=25"); } catch (e) { errors.push(e); }
    try { models = await api("/v1/models"); } catch (e) { errors.push(e); }
    box.innerHTML =
      statusPanel(status)
      + jobsPanel(jobs)
      + modelsPanel(models)
      + controls()
      + errors.map(e => '<p class="bad">' + esc(e.message) + "</p>").join("");
  } catch (e) {
    box.innerHTML = '<p class="bad">' + esc(e.message) + "</p>" + askForKey();
  }
}

function controls() {
  return '<div class="panel"><h2>Controls</h2>'
    + '<button data-act="drain">Drain</button>'
    + '<button data-act="resume">Admit again</button>'
    + '<p class="dim">Drain finishes what is in flight and starts nothing new;'
    + " the other button admits work again.</p></div>";
}

document.addEventListener("click", (ev) => {
  const b = ev.target;
  if (b.tagName !== "BUTTON" || !b.dataset.act) return;
  ev.preventDefault();
  api("/queue/" + b.dataset.act, "POST").then(draw, (e) => {
    document.getElementById("console").innerHTML =
      '<p class="bad">' + esc(e.message) + "</p>";
  });
});

function askForKey() {
  return '<div class="panel"><h2>Queue key</h2><p>'
    + '<input id="key" type="text" autocomplete="off" style="width:22rem">'
    + "</p></div>";
}

async function acceptKey() {
  const input = document.getElementById("key");
  if (!input || !input.value) return false;
  sessionStorage.setItem(KEY_SLOT, input.value);
  try { await api("/queue/status"); return true; }
  catch (e) {
    sessionStorage.removeItem(KEY_SLOT);
    document.getElementById("console").innerHTML =
      '<p class="bad">' + esc(e.message) + "</p>" + askForKey();
    return false;
  }
}

async function start() {
  if (sessionStorage.getItem(KEY_SLOT)) return;
  const box = document.getElementById("console");
  if (!document.getElementById("key")) box.innerHTML = askForKey();
  while (!await acceptKey()) {
    await new Promise(r => setTimeout(r, 1000));
  }
}

async function loop() {
  await draw();
  setTimeout(loop, REFRESH_MS);
}

(async () => {
  await start();
  await loop();
})();
</script>
"""
