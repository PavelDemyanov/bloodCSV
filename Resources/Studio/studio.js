"use strict";

const $ = (sel) => document.querySelector(sel);
const $$ = (sel) => Array.from(document.querySelectorAll(sel));
const esc = (v) =>
  String(v ?? "").replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c],
  );
const fmt = (v) => Number(v || 0).toLocaleString(uiLocale, { maximumFractionDigits: 4 });
const val = (v) => (v == null ? "" : String(v));
const btn = (action, title, glyph = "", cls = "", more = "") =>
  `<button data-act="${esc(action)}" class="${cls}" ${more}>${glyph ? icon(glyph) : ""}${esc(title)}</button>`;
const mini = (action, glyph, title, extra = "") =>
  btn(action, "", glyph, "ghost icon", `aria-label="${esc(title)}" title="${esc(title)}" ${extra}`);
const splitAction = (el) => (el.closest("[data-act]")?.dataset.act || "").split(":");
const send = (cmd, args = {}) => window.webkit.messageHandlers.blood.postMessage({ cmd, ...args });
const clone = (x) => JSON.parse(JSON.stringify(x));
const fold = (s) =>
  String(s ?? "")
    .toLocaleLowerCase()
    .replaceAll("ё", "е")
    .trim();
const locate = (needle, list = doc.columns) => list.find((c) => needle.test(fold(c.title)))?.id;
const col = (id, file = doc) => file?.columns.find((c) => c.id === id);
const colTitle = (id, file = doc) => {
  const c = col(id, file);
  return c?.title || c?.letter || uiText("Столбец");
};
const colFull = (id, file = doc) => {
  const c = col(id, file);
  return c?.title ? c.letter + "  " + c.title : c?.letter || uiText("Выбрать");
};
const field = (label, inside, note = "") =>
  `<div class="field"><span>${esc(label)}</span>${inside}${note ? `<span class="note">${esc(note)}</span>` : ""}</div>`;
const section = (html, cls = "") => `<section class="${cls}">${html}</section>`;
const segment = (key, values, selected) =>
  `<div class="segment" role="tablist">${values.map(([id, label, tip]) => btn(key + ":" + id, label, "", "", `role="tab" aria-selected="${id === selected}" title="${esc(tip || label)}"`)).join("")}</div>`;
const input = (key, value, ph = "", attrs = "") =>
  `<input type="text" data-key="${esc(key)}" value="${esc(value)}" placeholder="${esc(ph)}" autocomplete="off" spellcheck="false" ${attrs}>`;
const check = (key, label, value) =>
  `<label class="check"><input type="checkbox" data-key="${esc(key)}" ${value ? "checked" : ""}>${esc(label)}</label>`;
const select = (key, items, value, attrs = "") =>
  `<select data-key="${esc(key)}" ${attrs}>${items.map(([id, title]) => `<option value="${esc(id)}" ${val(id) === val(value) ? "selected" : ""}>${esc(title)}</option>`).join("")}</select>`;
const note = (t) => `<p class="note">${esc(t)}</p>`;
let doc,
  ref = null,
  tab = "edit",
  rule,
  scope = "all",
  adding = false,
  latest = null,
  category = "all",
  excluded = new Map();
let revision = 0,
  task = false,
  autoTimer,
  noticeTimer,
  busyTimer,
  popKey,
  popClick,
  popReturn,
  editingStep = -1;
let library = { recipes: [], filters: [] },
  steps = [],
  savedName = "",
  pickedValues = "",
  presetOp = "";
let lastEdits = {},
  loading = false,
  autoPending = false,
  background = null;
const large = () => doc.height > 180000 || doc.height * doc.width > 4800000;
const newRule = (op, columns) => ({
  op,
  columns,
  params: {},
  conditions: [],
  any: false,
  keys: [],
  rightKeys: [],
  rightColumns: [],
  mapping: [],
  examples: [],
});
function createRule(op, keepConditions = false) {
  const selection = doc.selection;
  const prior = rule;
  const first = keepConditions && prior?.columns[0] >= 0 ? prior.columns[0] : selection.col;
  let columns = [first];
  if (!oneCol.includes(op) && !computed.includes(op)) {
    if (keepConditions && prior?.columns.length) columns = prior.columns.slice();
    else if (!keepConditions && selection.right > selection.left && selection.right - selection.left < 4096)
      columns = doc.columns.filter((c) => c.id >= selection.left && c.id <= selection.right).map((c) => c.id);
  }
  if (noCol.includes(op)) columns = [];
  const r = newRule(op, columns);
  if (keepConditions && prior) {
    r.conditions = clone(prior.conditions);
    r.any = prior.any;
  }
  if (["filter", "keepRows", "removeRows"].includes(op) && !r.conditions.length)
    r.conditions = [{ col: first, op: "full", value: "", sensitive: false }];
  const p = r.params;
  if (mathOps.includes(op) || ["interpolate", "shift"].includes(op))
    Object.assign(p, {
      precision: op === "round" ? "0" : op === "interpolate" ? "3" : "2",
      decimal: "auto",
      skipEmpty: op !== "formula",
    });
  if (["date", "decimal", "phone", "unit", "domain", "between", "example"].includes(op)) p.skipEmpty = true;
  const number = doc.columns.find((c) => c.type === "number")?.id ?? first;
  const time = doc.columns.find((c) => c.type === "date")?.id ?? locate(/^(дата|время|timestamp|date|time)( |$)/);
  if (op === "chart") {
    const numeric = columns.filter((i) => col(i)?.type === "number");
    r.columns = (numeric.length ? numeric : [number]).slice(0, 6);
    r.keys = [time === undefined || r.columns.includes(time) ? -1 : time];
  }
  if (op === "map") {
    r.columns = [locate(/широта|latitude|gps.?lat|^lat$/) ?? number];
    r.keys = [
      locate(/долгота|longitude|gps.?lon|^lon$|^lng$/) ??
        doc.columns.find((c) => c.id !== r.columns[0] && c.type === "number")?.id ??
        first,
    ];
  }
  if (op === "interpolate") {
    r.keys = [time ?? -1];
    p.limit = "0";
  }
  if (op === "percent") p.value = "10";
  if (op === "round") p.step = "";
  if (op === "sequence") {
    p.value = "1";
    p.increment = "1";
  }
  if (op === "formula") {
    const a = locate(/цена|^price$/),
      b = locate(/количество|^qty$|quantity/);
    p.value =
      a !== undefined && b !== undefined ? formulaRef(a) + " * " + formulaRef(b) : formulaRef(number) + " * 2";
  }
  if (op === "template")
    p.value = "{#" + col(first).letter + "}" + (doc.width > 1 ? " {#" + col(first ? 0 : 1).letter + "}" : "");
  if (op === "example")
    r.examples = [
      ["", ""],
      ["", ""],
    ];
  if (op === "dict") r.mapping = [["", ""]];
  if (op === "dedup") {
    r.keys = [first];
    r.order = time ?? first;
    p.style = "first";
    p.ignoreCase = true;
    p.ignoreSpace = true;
  }
  if (op === "split") {
    p.style = "words";
    p.new = uiText("Часть");
  }
  if (op === "spikes") {
    p.style = "report";
    p.value = "10";
    p.precision = "3";
  }
  if (op === "date") p.style = "iso";
  if (op === "decimal") {
    p.style = "plain";
    p.decimal = "dot";
  }
  if (op === "phone") p.country = "7";
  if (op === "validate") p.style = "structure";
  if (op === "unit") p.style = "ms-kmh";
  if (op === "output") {
    p.style = "bom";
    p.value = ";";
    p.extra = "crlf";
    p.quotes = true;
  }
  if (op === "splitFiles") {
    p.style = "rows";
    p.value = "10000";
  }
  if (op === "merge") p.origin = true;
  if (op === "compare" || op === "sync") {
    r.keys = [op === "sync" ? (time ?? first) : (locate(/^(id|код|артикул|sku|ключ)$/) ?? first)];
    r.columns = [];
    p.conflicts = "skip";
    p.tolerance = "250";
    p.offset = "0";
    p.skipEmpty = true;
    if (ref) autoMatch(r);
  }
  adding = [...computed, "between", "domain", "example"].includes(op);
  if (adding)
    p.new = {
      formula: uiText("Результат"),
      template: uiText("Объединено"),
      sequence: "№",
      uuid: "ID",
      between: uiText("Фрагмент"),
      domain: uiText("Домен"),
      example: uiText("Результат"),
    }[op];
  rule = r;
}
function formulaRef(id) {
  const c = col(id);
  return c?.title && !c.title.includes("]") ? "[" + c.title + "]" : c?.letter || "A";
}
function pageFor(op) {
  return documents.includes(op)
    ? "files"
    : ["chart", "map"].includes(op)
      ? "chart"
      : op === "recipe"
        ? "recipe"
        : "edit";
}
function switchOp(op, keep = false) {
  if (!ops[op]) return;
  const dest = pageFor(op);
  if (rule) lastEdits[tab] = { rule: clone(rule), adding, scope };
  tab = dest;
  editingStep = -1;
  createRule(op, keep);
  invalidate();
  renderAll(true);
}
function switchTab(dest) {
  if (tab === dest) return;
  lastEdits[tab] = { rule: clone(rule), adding, scope };
  tab = dest;
  editingStep = -1;
  if (lastEdits[tab]) ({ rule, adding, scope } = clone(lastEdits[tab]));
  else createRule({ edit: presetOp, files: "compare", chart: "chart", recipe: "recipe" }[tab]);
  invalidate();
  renderAll(true);
}
function invalidate() {
  if (background) send("cancel").catch(() => {});
  revision++;
  latest = null;
  excluded.clear();
  category = "all";
  clearTimeout(autoTimer);
  autoPending = false;
  hideNotice();
}
function renderHeader() {
  $("#file").innerHTML =
    `<div class="fileMark">${icon("grid")}</div><div class="grow"><b class="ellipsis" title="${esc(doc.name)}">${esc(doc.name)}</b><small class="ellipsis">${fmt(doc.height)} ${uiText("строк ·")} ${fmt(doc.width)} ${uiText("столбцов ·")} ${esc(doc.encoding)}</small></div>`;
  // Keep a way back to a graph only in a sheet where it was explicitly opened.
  $("#tabs").innerHTML = tabs
    .filter(([id]) => id !== "chart" || tab === "chart" || lastEdits.chart)
    .map(([id, label, glyph]) => btn("tab:" + id, label, glyph, "", `role="tab" aria-selected="${tab === id}"`))
    .join("");
  $("#assistant").innerHTML = icon("spark") + `<span>${uiText("Помощник")}</span>`;
}
function renderAll(reset = false) {
  renderHeader();
  renderControls(reset);
  renderView();
  if (!latest) schedule();
}
function update(fields = false) {
  invalidate();
  if (fields) renderControls();
  renderView();
  schedule();
}
function eligible() {
  const o = rule.op,
    p = rule.params;
  if (tab === "recipe" || ["merge", "splitFiles", "output"].includes(o)) return false;
  if (documents.includes(o) && (!ref || !rule.rightKeys.length)) return false;
  if (rule.conditions.some((c) => needsCondition(c.op) && !c.value)) return false;
  if (["set", "fill", "removeRows", "dropColumns", "keepRows", "dropEmptyCols", "dropEmptyRows"].includes(o))
    return false;
  if (o === "dict" && !p.fromRef && !rule.mapping.some((pair) => pair[0])) return false;
  if (o === "example" && rule.examples.filter((pair) => pair[0] && pair[1]).length < 2) return false;
  if (
    ["substitute", "formula", "template", "add", "subtract", "percent", "divide", "multiply", "shift"].includes(
      o,
    ) &&
    !p.value
  )
    return false;
  if (["prefix", "between"].includes(o) && !p.value && !p.extra) return false;
  if (o === "validate" && p.style === "regex" && !p.value) return false;
  if (adding && !p.new) return false;
  if (rule.op === "map" && rule.keys[0] === rule.columns[0]) return false;
  return true;
}
function schedule() {
  clearTimeout(autoTimer);
  if (!eligible() || (large() && tab !== "chart" && scope !== "selection")) return;
  autoTimer = setTimeout(() => {
    if (task) {
      autoPending = true;
      return;
    }
    preview(true);
  }, 250);
}
function hideNotice() {
  clearTimeout(noticeTimer);
  $("#message").hidden = true;
}
function notice(text, mode = "", reveal = false) {
  hideNotice();
  const box = $("#message");
  box.className = mode;
  box.hidden = false;
  box.innerHTML =
    icon(mode === "error" ? "warning" : "check") +
    `<span>${esc(text)}</span>` +
    (reveal ? btn("reveal", uiText("В Finder"), "", "link") : "") +
    mini("hide", "close", uiText("Закрыть"));
  if (mode !== "error") noticeTimer = setTimeout(hideNotice, reveal ? 12000 : 4600);
}
function handleError(e) {
  const message = e?.message || String(e);
  if (loading) $("#view").textContent = message;
  else notice(message, "error");
}
function guard(fn) {
  return (...args) => {
    try {
      const result = fn(...args);
      if (result?.then) result.catch(handleError);
    } catch (e) {
      handleError(e);
    }
  };
}
async function request(cmd, args = {}, label = uiText("Расчёт…"), automatic = false) {
  if (task) return null;
  clearTimeout(autoTimer);
  autoPending = false;
  task = true;
  hideNotice();
  // A background preview must leave the field editor, caret and IME intact.
  let finish;
  if (automatic) background = new Promise((resolve) => (finish = resolve));
  else for (const key of ["header", "#controls", "#sideActions"]) $(key).inert = true;
  $("#activity").textContent = label;
  $("#cancel").disabled = false;
  busyTimer = setTimeout(() => {
    if (automatic) {
      $("#status").innerHTML = btn("stopAuto", uiText("Отменить расчёт"), "", "link");
      $("#status button").onclick = cancelTask;
    } else $("#busy").hidden = false;
  }, 180);
  try {
    const reply = await send(cmd, args);
    return reply?.cancelled ? null : reply;
  } finally {
    task = false;
    clearTimeout(busyTimer);
    $("#busy").hidden = true;
    if (automatic) {
      background = null;
      finish();
      if ($('#status [data-act="stopAuto"]')) $("#status").replaceChildren();
    } else for (const key of ["header", "#controls", "#sideActions"]) $(key).inert = false;
    if (autoPending) {
      autoPending = false;
      schedule();
    }
  }
}
window.progress = (n, total) => ($("#activity").textContent = `${uiText("Обработано")} ${fmt(n)} ${uiText("из")} ${fmt(total)}`);
function dismissPop() {
  $("#veil").hidden = true;
  $("#veil").className = "";
  $("#pop").replaceChildren();
  popClick = null;
  popKey = null;
  if (popReturn?.isConnected) popReturn.focus({ preventScroll: true });
  popReturn = null;
}
function popup(anchor, html, width = 340, height = 380) {
  const veil = $("#veil"),
    node = $("#pop");
  if (veil.hidden) popReturn = document.activeElement;
  veil.hidden = false;
  veil.className = anchor ? "" : "modal";
  node.innerHTML = html;
  node.style.cssText = "width:" + width + "px;max-height:" + Math.min(height, innerHeight - 30) + "px";
  if (anchor) {
    const r = anchor.getBoundingClientRect();
    const h = node.offsetHeight;
    node.style.left = Math.max(9, Math.min(innerWidth - node.offsetWidth - 9, r.left)) + "px";
    const below = r.bottom + 5;
    node.style.top =
      Math.max(
        9,
        Math.min(
          innerHeight - h - 10,
          below + h <= innerHeight - 10 ? below : r.top - h - 5 >= 9 ? r.top - h - 5 : below,
        ),
      ) + "px";
  }
  node.querySelector("input:not([type=checkbox]),textarea,button:not(:disabled)")?.focus({ preventScroll: true });
}
function picker(
  anchor,
  items,
  onSelect,
  {
    query = "",
    many = false,
    selected = [],
    label = uiText("Поиск"),
    width = 330,
    search = true,
    max = Infinity,
    allowEmpty = false,
  } = {},
) {
  const chosen = new Set(selected);
  let filtered = [],
    cursor = -1;
  const searchBar = search
    ? `<div class="search"><input type="search" class="filterInput" placeholder="${esc(label)}" aria-label="${esc(label)}" value="${esc(query)}" autocomplete="off"></div>`
    : "";
  const footer = many
    ? `<div class="popFoot spread">${btn("none", uiText("Снять все"), "", "link")}<span class="small" id="amount"></span>${btn("done", uiText("Готово"), "", "primary")}</div>`
    : "";
  popup(anchor, searchBar + `<div class="choices"></div>` + footer, width, search ? 408 : 372);
  const choices = $("#pop .choices");
  function paint() {
    const q = fold($("#pop input")?.value || "");
    filtered = items.filter(
      (o) => !q || fold([o.label, o.sub, o.group, o.letter, o.search].join(" ")).includes(q),
    );
    if (cursor >= filtered.length) cursor = -1;
    let group = "";
    const limit = 400;
    choices.innerHTML =
      filtered
        .slice(0, limit)
        .map((o, i) => {
          const head = o.group && o.group !== group ? `<div class="category">${esc(o.group)}</div>` : "";
          group = o.group;
          return (
            head +
            `<button data-choice="${i}" class="${chosen.has(o.id) ? "active" : ""} ${cursor === i ? "cursor" : ""}" title="${esc(o.tip || o.label)}">
        ${o.glyph ? icon(o.glyph) : ""}${o.letter ? `<span class="letter">${esc(o.letter)}</span>` : ""}<span class="ellipsis">${esc(o.label)}</span>
        ${o.sub ? `<small class="ellipsis">${esc(o.sub)}</small>` : ""}${chosen.has(o.id) ? icon("check") : ""}</button>`
          );
        })
        .join("") || `<p class="note">${uiText("Совпадений нет")}</p>`;
    if (filtered.length > limit)
      choices.insertAdjacentHTML(
        "beforeend",
        `<p class="note">${uiText("Уточните запрос, чтобы увидеть остальные варианты.")}</p>`,
      );
    if (many) {
      $("#amount").textContent = uiText("Выбрано ") + fmt(chosen.size);
      $('#pop [data-act="done"]').disabled = !allowEmpty && !chosen.size;
    }
  }
  function pick(i) {
    const item = filtered[i];
    if (!item) return;
    if (many) {
      if (chosen.has(item.id)) chosen.delete(item.id);
      else if (chosen.size < max) chosen.add(item.id);
      else {
        $("#amount").textContent = uiText("Не более ") + max;
        return;
      }
      const top = choices.scrollTop;
      paint();
      choices.scrollTop = top;
    } else {
      dismissPop();
      onSelect(item.id);
    }
  }
  function done() {
    if (!chosen.size && !allowEmpty) return;
    dismissPop();
    onSelect(Array.from(chosen));
  }
  paint();
  // Position with the final list height. Keep the search field fixed while typing.
  if (anchor) {
    const box = $("#pop"),
      r = anchor.getBoundingClientRect();
    const h = Math.min(box.offsetHeight, innerHeight - 18);
    box.style.top =
      Math.max(
        9,
        Math.min(
          innerHeight - h - 9,
          r.bottom + 6 + h <= innerHeight - 9 ? r.bottom + 6 : r.top - h - 6 >= 9 ? r.top - h - 6 : r.bottom + 6,
        ),
      ) + "px";
  }
  if (search)
    $("#pop input").oninput = () => {
      cursor = -1;
      paint();
      choices.scrollTop = 0;
    };
  else choices.querySelector("button")?.focus({ preventScroll: true });
  popClick = (el) => {
    const row = el.closest("[data-choice]");
    if (row) return pick(+row.dataset.choice);
    const [act] = splitAction(el);
    if (act === "none") {
      chosen.clear();
      paint();
    }
    if (act === "done") done();
  };
  popKey = (e) => {
    if (["ArrowDown", "ArrowUp"].includes(e.key)) {
      e.preventDefault();
      cursor = Math.max(0, Math.min(399, filtered.length - 1, cursor + (e.key === "ArrowDown" ? 1 : -1)));
      paint();
      choices.querySelector(".cursor")?.scrollIntoView({ block: "nearest" });
    }
    if (e.key === "Enter" && !e.isComposing) {
      e.preventDefault();
      if (many && e.metaKey) done();
      else pick(cursor >= 0 ? cursor : (e.target.closest("[data-choice]")?.dataset.choice ?? 0));
    }
  };
}
async function chooseColumn(anchor, selected, onSelect, options = {}) {
  const file = options.file || doc;
  if (file === doc && doc.width > doc.columns.length && doc.width <= 32768) {
    for (let start = 4096; start < doc.width; start += 4096) {
      const page = await request("describe", { start }, uiText("Загружаем заголовки…"));
      if (!page) return;
      const seen = new Set(doc.columns.map((c) => c.id));
      doc.columns.push(...page.columns.filter((c) => !seen.has(c.id)));
    }
    doc.columns.sort((a, b) => a.id - b.id);
  }
  const items = file.columns.map((c) => ({
    id: c.id,
    letter: c.letter,
    label: c.title || uiText("Без названия"),
    sub: c.sample,
    tip: colFull(c.id, file),
  }));
  if (options.extra) items.unshift({ id: -1, label: options.extra, glyph: options.glyph || "plus" });
  picker(anchor, items, onSelect, {
    label: uiText("Название или буква столбца"),
    selected: Array.isArray(selected) ? selected : [selected],
    many: !!options.many,
    max: options.max ?? Infinity,
    width: 348,
  });
}
function confirmDialog(title, message, ok, onConfirm) {
  popup(
    null,
    `<div class="content"><h2>${esc(title)}</h2><p>${esc(message)}</p><div class="row" style="justify-content:flex-end">${btn("cancel", uiText("Отмена"))}${btn("yes", ok, "", "primary")}</div></div>`,
    400,
    480,
  );
  popClick = (el) => {
    const [act] = splitAction(el);
    if (!act) return;
    dismissPop();
    if (act === "yes") return onConfirm();
  };
}
function nameDialog(title, defaultText, onSave) {
  popup(
    null,
    `<div class="content"><h2>${esc(title)}</h2><input placeholder="${uiText("Название")}" maxlength="96" value="${esc(defaultText)}"><div class="row" style="justify-content:flex-end">${btn("cancel", uiText("Отмена"))}${btn("ok", uiText("Сохранить"), "", "primary")}</div></div>`,
    375,
    250,
  );
  const save = () => {
    const v = $("#pop input").value.trim();
    if (!v) return;
    dismissPop();
    return onSave(v);
  };
  $("#pop input").select();
  popClick = (el) => {
    const [act] = splitAction(el);
    if (act === "cancel") dismissPop();
    if (act === "ok") return save();
  };
  popKey = (e) => {
    if (e.key === "Enter" && !e.isComposing) {
      e.preventDefault();
      return save();
    }
  };
}
async function persist() {
  const data = await send("library", { library });
  if (data) notice(uiText("Сохранено на этом Mac"), "success");
}
document.addEventListener(
  "keydown",
  guard((e) => {
    if (e.isComposing) return;
    if (task) {
      if (e.key === "Escape") {
        e.preventDefault();
        return cancelTask();
      }
      return;
    }
    if (!$("#veil").hidden) {
      if (e.key === "Escape") {
        e.preventDefault();
        dismissPop();
        return;
      }
      if (e.key === "Tab") {
        const focusable = $$("#pop input,#pop select,#pop textarea,#pop button:not(:disabled)");
        if (e.shiftKey && e.target === focusable[0]) {
          e.preventDefault();
          focusable.at(-1)?.focus();
        } else if (!e.shiftKey && e.target === focusable.at(-1)) {
          e.preventDefault();
          focusable[0]?.focus();
        }
      }
      if (popKey) return popKey(e);
      return;
    }
    if (e.key === "Escape") {
      e.preventDefault();
      if (!$("#message").hidden) hideNotice();
      else return send("close");
    }
    if (e.metaKey && e.key === "Enter") {
      e.preventDefault();
      if (latest) $("#actions .primary:not(:disabled)")?.click();
      else return preview();
    }
    if (e.key === "Enter" && e.target.matches("input[data-key]")) {
      e.preventDefault();
      return preview();
    }
    if (e.key === "Enter" && e.target.id === "pageIndex") {
      e.preventDefault();
      return goToPage(+e.target.value - 1);
    }
    if (e.metaKey && e.key === "k") {
      e.preventDefault();
      return commandDialog();
    }
  }),
);
async function cancelTask() {
  if (!task) return;
  $("#cancel").disabled = true;
  $("#activity").textContent = uiText("Отмена…");
  await send("cancel");
}
document.addEventListener(
  "click",
  guard(async (e) => {
    if (e.target.closest("#cancel")) return cancelTask();
    if (e.target.closest('#stopPreview,[data-act="stopAuto"]')) return;
    if (task && background && e.target.closest("button")) {
      const finished = background;
      await cancelTask();
      await finished;
      if (!e.target.isConnected) return;
    }
    if (task) return;
    if (!$("#veil").hidden) {
      if (e.target === $("#veil")) {
        dismissPop();
        return;
      }
      if (popClick) return popClick(e.target);
      return;
    }
    const button = e.target.closest("button");
    if (!button || button.disabled) return;
    if (button.id === "close") return send("close");
    if (button.id === "assistant") return commandDialog();
    const [act, index, extra] = splitAction(button);
    if (act === "tab") return switchTab(index);
    if (act === "hide") return hideNotice();
    if (act === "reveal") return send("reveal");
    if (act === "preview") return preview();
    if (act === "refresh") return preview();
    if (act === "op") return switchOp(index);
    if (button.closest("#controls") || button.closest("#sideActions"))
      return handleControl(button, act, index, extra);
    return handlePreview(button, act, index, extra);
  }),
);
$("#controls").addEventListener(
  "input",
  guard((e) => {
    if (e.target.matches("input:not([type=checkbox]),textarea")) changeField(e.target, false);
  }),
);
$("#controls").addEventListener(
  "change",
  guard((e) => {
    if (e.target.matches("select,input[type=checkbox]")) changeField(e.target, true);
  }),
);
$("#view").addEventListener(
  "change",
  guard((e) => handlePreviewChange(e.target)),
);
window.addEventListener("unhandledrejection", (e) => handleError(e.reason));
window.addEventListener("error", (e) => handleError(e.error || e.message));
document.addEventListener(
  "DOMContentLoaded",
  guard(async () => {
    loading = true;
    doc = await send("init");
    library = { recipes: doc.library?.recipes || [], filters: doc.library?.filters || [] };
    const sel = doc.selection;
    scope = sel.size > 1 && sel.size < doc.visible ? "selection" : doc.filtered ? "visible" : "all";
    presetOp = col(sel.col)?.type === "number" ? "percent" : "clean";
    let op = doc.tool === "edit" || doc.tool === "assistant" ? presetOp : doc.tool;
    if (!ops[op]) op = presetOp;
    tab = pageFor(op);
    createRule(op);
    if (op === "dict" && doc.variants?.length) {
      rule.mapping = doc.variants.map((s) => [s, ""]);
      rule.params.common = true;
      rule.params.target = doc.variants[0];
    }
    loading = false;
    renderAll(true);
    if (doc.tool === "assistant") commandDialog();
    document.body.dataset.ready = "1";
  }),
);
