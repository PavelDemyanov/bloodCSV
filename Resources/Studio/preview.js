"use strict";

const emptyBox = (glyph, title, explanation, action = "") =>
  `<div class="empty"><div class="empty-symbol">${icon(glyph)}</div><h2>${esc(title)}</h2><p>${esc(explanation)}</p>${action}</div>`;
const titleLine = (title, subtitle = "", actions = "") =>
  `<div class="viewTitle spread"><div class="grow"><h1 class="ellipsis">${esc(title)}</h1>${subtitle ? `<p class="note">${esc(subtitle)}</p>` : ""}</div>${actions}</div>`;
const metrics = (items) =>
  `<div class="metrics">${items.map(([label, count, cls]) => `<div title="${esc(fmt(count))}"><small class="ellipsis">${esc(label)}</small><b class="ellipsis ${cls || ""}">${fmt(count)}</b></div>`).join("")}</div>`;
const exportButton = () => btn("export", "Экспорт", "export", "ghost");
const currentVersion = () => ({ version: latest?.version, excluded: [...excluded.keys()] });
let currentPage = null,
  reportPage = 0;
function displayName(o) {
  return ops[o]?.label || "Массовая правка";
}
function previewRecipeTitle() {
  return `<div class="stack" style="padding:0 var(--pad) 14px"><p class="note">Каждый шаг получает результат предыдущего. После проверки рецепт можно применить целиком или сохранить копию.</p></div>`;
}
function noResult() {
  const o = rule.op;
  if (o === "recipe") {
    if (!steps.length)
      return emptyBox(
        "recipe",
        "Соберите рецепт",
        "Добавьте действия в нужном порядке. Их можно повторить на другой таблице или целой папке.",
        btn("firstStep", "Добавить шаг", "plus", "toned"),
      );
    return (
      titleLine(savedName || "Рецепт", fmt(steps.length) + " шагов") +
      previewRecipeTitle() +
      emptyBox(
        "play",
        "Проверьте последовательность",
        "Исходный файл останется на диске без изменений до сохранения.",
        btn("preview", "Проверить рецепт", "play", "toned"),
      )
    );
  }
  if (o === "output")
    return emptyBox(
      "export",
      "Настройка результата",
      "Добавьте этот шаг в рецепт. Он определяет, как будет сохранена преобразованная таблица.",
    );
  if (o === "merge")
    return emptyBox(
      "stack",
      "Объединение таблиц",
      "Текущая таблица идёт первой. Выберите дополнительные файлы и проверьте результат перед применением.",
      btn("preview", "Выбрать файлы…", "folder", "toned"),
    );
  if (["compare", "sync"].includes(o) && !ref)
    return emptyBox(
      ops[o].glyph,
      o === "sync" ? "Два журнала на одной шкале" : "Сравнение двух таблиц",
      "Откройте второй файл. После выбора ключей здесь появятся совпадения и расхождения.",
      btn("pickRef", "Открыть файл…", "folder", "toned"),
    );
  if (o === "dict" && rule.params.fromRef && !ref)
    return emptyBox(
      "list",
      "Откройте файл словаря",
      "Выберите в нём столбцы исходного и нового значения.",
      btn("pickRef", "Открыть файл…", "folder", "toned"),
    );
  const action = tab === "chart" ? "Построить" : o === "splitFiles" ? "Проверить разбиение" : "Предпросмотр";
  const text =
    o === "example"
      ? "Например, MR-1201 → 1201 и MR-1340 → 1340. Проверьте найденное правило перед применением."
      : o === "dict"
        ? "Добавьте пары «было» и «стало» или выберите значения из текущей таблицы."
        : o === "set" && !rule.params.value
          ? "Поле значения пустое. Если оставить его таким, содержимое выбранных ячеек будет удалено."
          : o === "filter"
            ? "Добавьте условия и проверьте результат. Отбор строк не меняет содержимое файла."
            : tab === "chart"
              ? "Выберите столбцы и диапазон строк."
              : large()
                ? "Большая таблица. Когда параметры будут готовы, запустите расчёт."
                : "Настройте действие слева. Предпросмотр покажет точное число изменений и строки, которые стоит проверить.";
  return emptyBox(
    ops[o].glyph,
    o === "example" ? "Покажите пару примеров" : o === "dict" ? "Что заменить?" : displayName(o),
    text,
    btn("preview", action, "eye", "toned"),
  );
}
let pendingPreview = null;
window.partialPreview = (info) => {
  if (!task || pendingPreview !== revision) return;
  clearTimeout(busyTimer);
  $("#busy").hidden = true;
  const previous = currentPage;
  currentPage = info.page;
  $("#view").innerHTML =
    titleLine("Первые примеры", "Предварительные данные по началу таблицы") +
    '<div class="row hint"><i class="spinner"></i>Считаем все строки. Применение станет доступно после проверки.</div>' +
    planGrid(info, false);
  currentPage = previous;
  $("#view").inert = true;
  $("#actions").innerHTML = btn("cancelPreview", "Отменить расчёт", "", "", 'id="stopPreview"');
  $("#stopPreview").onclick = cancelTask;
  $("#status").textContent = "Предварительный результат";
};
async function preview(automatic = false) {
  if (task) return;
  clearTimeout(autoTimer);
  const local = revision,
    o = rule.op;
  if (tab === "recipe") return runReport("recipe");
  if (o === "merge") return runReport("merge");
  try {
    if (["compare", "sync"].includes(o) && !ref) {
      if (!automatic) await openRef();
      return;
    }
    const r = packedRule();
    const cmd = o === "splitFiles" ? "split" : tab === "chart" ? "plot" : "preview";
    const args = { scope, rule: r, label: displayName(o), gps: o === "map" };
    if (cmd === "split") {
      args.size = r.params.style === "rows" ? Number(r.params.value) : 0;
      args.column = r.params.style === "rows" ? -1 : r.columns[0];
      if (r.params.style === "rows" && (!Number.isInteger(args.size) || args.size < 1 || args.size > 1e9))
        throw new Error("Укажите положительное целое число строк.");
    }
    if (cmd === "preview") pendingPreview = local;
    const a = await request(cmd, args, cmd === "plot" ? "Готовим точки…" : "Проверяем строки…", automatic);
    if (revision !== local) return;
    if (!a) {
      latest = null;
      renderView();
      return;
    }
    latest = a;
    currentPage = a.page || null;
    reportPage = 0;
    category = "all";
    excluded.clear();
    renderView();
  } catch (e) {
    if (revision !== local) return;
    latest = null;
    renderView();
    if (automatic) $("#view").innerHTML = emptyBox("warning", "Проверьте параметры", e.message);
    else handleError(e);
  } finally {
    pendingPreview = null;
    $("#view").inert = false;
  }
}
async function runReport(cmd) {
  const before = revision;
  const args = cmd === "merge" ? { origin: !!rule.params.origin } : { steps };
  const data = await request(
    cmd,
    args,
    cmd === "batch" ? "Проверяем папку…" : cmd === "merge" ? "Сопоставляем заголовки…" : "Выполняем шаги…",
  );
  if (!data || before !== revision) return;
  latest = data;
  reportPage = 0;
  excluded.clear();
  renderView();
}
function renderView() {
  hideNotice();
  if (typeof resetPlot === "function") resetPlot();
  const view = $("#view"),
    actions = $("#actions"),
    status = $("#status");
  const o = rule.op;
  status.textContent = "";
  if (!latest) {
    view.innerHTML = noResult();
    const disabled = (o === "recipe" && !steps.length) || (["sync", "compare"].includes(o) && !ref);
    const label =
      tab === "recipe"
        ? "Проверить рецепт"
        : tab === "chart"
          ? "Построить"
          : o === "merge"
            ? "Выбрать файлы…"
            : o === "splitFiles"
              ? "Проверить разбиение"
              : "Предпросмотр";
    actions.innerHTML =
      o === "output"
        ? ""
        : btn("preview", label, tab === "chart" ? "chart" : "eye", "primary", disabled ? "disabled" : "");
    if (doc.filtered && scope === "visible" && !isWhole(o)) status.textContent = "Только видимые строки";
    return;
  }
  if (["charts", "map"].includes(latest.type)) {
    actions.innerHTML = btn("preview", "Обновить", "reset", "ghost");
    renderPlot();
    return;
  }
  if (latest.type === "plan") {
    view.innerHTML = planHead() + planGrid();
    updateActions();
    return;
  }
  if (latest.type === "merge") {
    const d = latest.data;
    view.innerHTML =
      titleLine(
        "Объединение файлов",
        "Поля исходных файлов сопоставлены по " + (doc.header ? "заголовкам" : "позициям"),
        exportButton(),
      ) +
      metrics([
        ["Файлов", latest.files],
        ["Добавится строк", latest.added, "good"],
        ["Итого строк", d.height],
        ["Столбцов", d.width],
      ]) +
      '<p class="hint">Первые строки результата</p>' +
      sampleGrid(latest.sample, doc.header);
    actions.innerHTML =
      btn("preview", "Выбрать заново", "folder", "ghost") + btn("apply", "Объединить", "stack", "primary");
    return;
  }
  const split = latest.type === "split",
    batch = latest.type === "batch",
    r = latest.rows;
  const n = batch ? latest.valid : split ? r.length : latest.changed;
  view.innerHTML =
    titleLine(
      split ? "Разбиение" : batch ? "Проверка папки" : "Проверка рецепта",
      split || batch
        ? "Оригиналы останутся на месте. Результат сохранится в новой папке."
        : "Файл на диске не изменится до сохранения.",
      split || batch ? "" : exportButton(),
    ) +
    metrics(
      split
        ? [
            ["Частей", n],
            ["Строк", doc.height],
            ["Столбцов", doc.width],
          ]
        : batch
          ? [
              ["Всего файлов", r.length],
              ["Готовы", n, "good"],
              ["Пропустить", r.length - n, r.length === n ? "" : "warn"],
            ]
          : [
              ["Шагов", r.length],
              ["Изменений", n, "good"],
              ["Предупреждений", latest.issues, latest.issues ? "warn" : ""],
            ],
    ) +
    reportGrid();
  actions.innerHTML =
    (split || batch ? "" : btn("preview", "Проверить снова", "reset", "ghost")) +
    btn(
      split ? "writeParts" : batch ? "writeBatch" : "apply",
      split || batch ? "Сохранить в папку…" : "Применить рецепт",
      split || batch ? "folder" : "check",
      "primary",
      n ? "" : "disabled",
    );
  if (batch) status.textContent = "Отчёт будет рядом с результатами";
}
function sampleGrid(rows, header) {
  const cols = rows[0] || [];
  const cells = (values) => values.map((v) => `<td title="${esc(v)}">${esc(v)}</td>`).join("");
  return `<div class="gridTable"><table style="min-width:${cols.length * 135}px"><thead><tr>${cols.map((v, i) => `<th>${esc(header ? v : i + 1)}</th>`).join("")}</tr></thead><tbody>${rows
    .slice(header ? 1 : 0)
    .map((row) => "<tr>" + cells(row) + "</tr>")
    .join("")}</tbody></table></div>`;
}
function reportGrid() {
  const rows = latest.rows,
    split = latest.type === "split",
    recipe = latest.type === "recipe";
  const page = rows.slice(reportPage * 60, reportPage * 60 + 60);
  const header = `<tr><th>${recipe ? "Шаг" : "Файл"}</th><th class="n" width="100">${recipe ? "Подходят" : "Строк"}</th>${split ? "" : '<th class="n" width="105">Изменения</th><th width="36%">Проверка</th>'}</tr>`;
  const body = page
    .map((r, j) => {
      const example =
        recipe && r.after ? `<div class="before">${esc(r.before || "∅")} → ${esc(r.after)}</div>` : "";
      let msg = r.note || (r.issues ? fmt(r.issues) + " предупреждений" : "Готово");
      return `<tr><td title="${esc(r.title)}">${recipe ? j + 1 + reportPage * 60 + ". " : ""}${esc(r.title)}</td><td class="n">${fmt(r.matched)}</td>${split ? "" : `<td class="n">${fmt(r.changed)}</td><td title="${esc(msg)}" class="${r.note || r.issues ? "warn" : "good"}">${esc(msg)}${example}</td>`}</tr>`;
    })
    .join("");
  return (
    `<div class="gridTable"><table><thead>${header}</thead><tbody>${body}</tbody></table></div>` +
    pager(reportPage, Math.ceil(rows.length / 60), rows.length)
  );
}
function effectiveCounts() {
  const p = { ...latest, counts: { ...latest.counts } };
  for (const entry of excluded.values()) {
    p.changed--;
    p.counts[entry.kind]--;
    p.difference -= entry.difference;
    p.writes -= entry.count;
  }
  if (!p.changed) p.difference = 0;
  return p;
}
function toggleEntry(row, on) {
  if (!row?.canChange) return;
  if (on) excluded.delete(row.id);
  else excluded.set(row.id, { kind: row.kind, count: row.count, difference: row.difference });
}
function planMetrics() {
  const o = rule.op,
    p = effectiveCounts();
  const trouble = p.issues;
  const summary =
    o === "filter"
      ? [
          ["Подходят", p.matched, "good"],
          ["Всего", doc.height],
        ]
      : o === "dedup"
        ? [
            ["Проверено", p.matched],
            ["Группы", p.groups],
            ["Повторы", p.counts.remove, "warn"],
            ["Сохранить", p.counts.keep + p.counts.change],
          ]
        : o === "validate" || (o === "spikes" && rule.params.style === "report")
          ? [
              ["Проверено", p.matched],
              ["Проблемы", trouble, trouble ? "warn" : "good"],
            ]
          : o === "compare" || o === "sync"
            ? [
                ["Обновить", p.changed, "good"],
                ["Нет пары", p.counts.missing],
                ["Новые", p.counts.extra],
                ["Проверить", trouble, trouble ? "warn" : ""],
              ]
            : o === "dropColumns" || o === "dropEmptyCols"
              ? [
                  ["Столбцов", doc.width],
                  ["Удалить", p.changed, "warn"],
                  ["Останется", doc.width - p.changed],
                ]
              : [
                  ["По условию", p.matched],
                  [isDestructive(o) ? "Удалить" : "Изменить", p.changed, isDestructive(o) ? "warn" : "good"],
                  ...(p.writes > p.changed
                    ? [["Ячеек", p.writes]]
                    : p.numeric
                      ? [["Разница суммы", p.difference, "good"]]
                      : []),
                  ["Проверить", trouble, trouble ? "warn" : ""],
                ];
  return metrics(summary);
}
function planHead() {
  const o = rule.op,
    p = latest;
  const found = Object.values(p.counts).reduce((a, b) => a + b, 0);
  const groups = Object.entries(kinds).filter(([id]) => p.counts[id]);
  let tabs = "";
  if (groups.length > 1) {
    tabs =
      '<div class="groups">' +
      [["all", "Все"], ...groups]
        .map(
          ([id, label]) =>
            `<button data-act="category:${id}" class="${id === category ? "active" : ""}">${esc(label)} <small>${fmt(id === "all" ? found : p.counts[id])}</small></button>`,
        )
        .join("") +
      "</div>";
  }
  const active = o === "compare" || o === "sync" ? "Сравнение" : isReport(o) ? "Результаты" : "Предпросмотр";
  const sub = p.added.length
    ? "Новые столбцы · " + p.added.slice(0, 5).join(", ") + (p.added.length > 5 ? "…" : "")
    : "";
  const hint = [
    p.hint,
    p.empty
      ? "Пропущено пустых значений · " + fmt(p.empty)
      : p.emptyInputs
        ? "Включены пустые значения · " + fmt(p.emptyInputs)
        : "",
  ]
    .filter(Boolean)
    .join("  ");
  return (
    titleLine(
      active,
      sub,
      `<div class="row gap0">${mini("refresh", "reset", "Пересчитать")}${exportButton()}</div>`,
    ) +
    planMetrics() +
    (hint ? `<p class="hint">${esc(hint)}</p>` : "") +
    tabs
  );
}
function planGrid(data = latest, interactive = true) {
  if (!currentPage?.rows?.length) {
    const why = !latest.matched
      ? "Измените диапазон или условия."
      : latest.issues
        ? "Проверьте предупреждения."
        : rule.op === "validate"
          ? "Проверенные строки соответствуют условиям."
          : "Значения уже соответствуют правилу.";
    return emptyBox(
      "check",
      !latest.matched ? "Нет подходящих строк" : rule.op === "validate" ? "Проблем не найдено" : "Нет изменений",
      why,
    );
  }
  const can = interactive && data.exclude && data.changed > 0;
  const contents = currentPage.rows;
  const write = contents.some((r) => r.edits.length > 0);
  const marked = contents.filter((r) => r.canChange);
  const all = marked.length && marked.every((r) => !excluded.has(r.id));
  const some = marked.some((r) => !excluded.has(r.id));
  const checked = can
    ? `<th style="width:39px">${marked.length ? `<input type="checkbox" id="togglePage" title="Включить или исключить эту страницу" aria-label="Текущая страница" ${all ? "checked" : ""} data-mixed="${some && !all}">` : ""}</th>`
    : "";
  const header = `<tr>${checked}<th style="width:${can ? 76 : 87}px">Строка</th>${write ? '<th style="width:20%">Столбец</th><th>Было</th><th class="arrow" style="width:17px"></th><th>Стало</th>' : '<th style="width:24%">Статус</th><th>Значения и примечания</th>'}<th class="inspectColumn" aria-label="Подробнее"></th></tr>`;
  const cell = (value, label) => `<div title="${esc(label || value)}">${esc(value || "∅")}</div>`;
  const body = contents
    .map((r) => {
      const checked = can
        ? `<td>${r.canChange ? `<input type="checkbox" aria-label="Включить строку ${r.row}" data-exclude="${r.id}" ${excluded.has(r.id) ? "" : "checked"}>` : ""}</td>`
        : "";
      const pos =
        r.row > 0
          ? btn(
              "jump:" +
                r.row +
                ":" +
                (r.edits[0]?.[5] >= 0 ? r.edits[0][5] : (rule.columns[0] ?? doc.selection.col)),
              fmt(r.row),
              "",
              "jump",
              'title="Перейти к строке без применения"',
            )
          : r.column >= 0
            ? esc(col(r.column)?.letter)
            : "—";
      let body;
      if (r.edits.length) {
        const names = r.edits.map(([c]) => {
          const title = c < doc.width ? colTitle(c) : data.added[c - doc.width];
          return cell(title, title);
        });
        const before = r.edits.map(([, v, , cut]) => cell(v + (cut ? "…" : "")));
        const after = r.edits.map(([, , v, , cut]) => cell(v + (cut ? "…" : "")));
        if (r.count > r.edits.length)
          names.push(btn("detail:" + r.id, "Ещё " + fmt(r.count - r.edits.length), "", "jump"));
        body = `<td>${names.join("")}</td><td class="before">${before.join("")}</td><td class="arrow">${icon("arrow")}</td><td class="after">${after.join("")}${r.note ? `<div class="small">${esc(r.note)}</div>` : ""}</td>`;
      } else {
        const label =
          rule.op === "filter"
            ? "Подходит"
            : r.kind === "same"
              ? r.note
                ? "Пропуск"
                : "Без правок"
              : kinds[r.kind];
        const other =
          r.other >= 0
            ? (rule.op === "dedup"
                ? "Основная № "
                : rule.op === "validate"
                  ? "Связана со строкой № "
                  : "Строка 2-го файла № ") + fmt(r.other)
            : "";
        const prefer =
          rule.op === "dedup" && ["remove", "conflict"].includes(r.kind)
            ? btn("prefer:" + r.row, "Оставить", "", "link", 'title="Сделать эту строку основной в группе"')
            : "";
        const what = [r.note, other, r.column >= 0 ? colTitle(r.column) : r.context].filter(Boolean).join(" · ");
        body = `<td><span class="badge ${r.kind}">${esc(label)}</span></td><td colspan="${write ? 3 : 1}" title="${esc(what)}">${prefer}${esc(what)}</td>`;
      }
      const details =
        interactive && r.column < 0 && (r.row > 0 || r.other > 0)
          ? mini("detail:" + r.id, "more", "Подробно о строке " + fmt(r.row > 0 ? r.row : r.other))
          : "";
      return `<tr class="${excluded.has(r.id) ? "skipped" : ""}">${checked}<td>${pos}</td>${body}<td class="inspectColumn">${details}</td></tr>`;
    })
    .join("");
  return (
    `<div class="gridTable"><table><thead>${header}</thead><tbody>${body}</tbody></table></div>` +
    pager(currentPage.page, currentPage.pages, currentPage.total)
  );
}
function pager(page, pages, total) {
  if (pages < 2) return "";
  return `<div class="pager"><span>${fmt(page * 60 + 1)}–${fmt(Math.min((page + 1) * 60, total))} из ${fmt(total)}</span>
    <div class="row gap0">${mini("page:0", "first", "В начало", page ? "" : "disabled")}${mini("page:" + (page - 1), "left", "Назад", page ? "" : "disabled")}</div>
    <input id="pageIndex" aria-label="Номер страницы" value="${page + 1}"> / ${fmt(pages)}
    <div class="row gap0">${mini("page:" + (page + 1), "right", "Далее", page + 1 >= pages ? "disabled" : "")}${mini("page:" + (pages - 1), "last", "В конец", page + 1 >= pages ? "disabled" : "")}</div></div>`;
}
function canShow() {
  return (
    category !== "extra" &&
    category !== "column" &&
    currentPage?.total > 0 &&
    !["dropColumns", "dropEmptyCols"].includes(rule.op)
  );
}
function updateActions() {
  const o = rule.op,
    n = latest.changed - excluded.size;
  const hint = $("#status");
  hint.textContent = excluded.size
    ? "Исключено · " + fmt(excluded.size)
    : latest.changed
      ? "Одна отмена  ⌘Z"
      : "Исходные значения сохранятся";
  const show = canShow()
    ? btn(
        "show",
        "Показать строки",
        "eye",
        latest.changed ? "ghost" : "primary",
        'title="Открыть эти строки в таблице без применения правок"',
      )
    : "";
  const verb = isDestructive(o) ? "Удалить" : o === "compare" || o === "sync" ? "Обновить" : "Применить";
  const noColumns = ["dropColumns", "dropEmptyCols"].includes(o) && n >= doc.width;
  const apply = latest.changed
    ? btn("apply", verb + " · " + fmt(n), "check", "primary", !n || noColumns ? "disabled" : "")
    : "";
  $("#actions").innerHTML = (excluded.size ? mini("all", "reset", "Снять исключения") : "") + show + apply;
  if (noColumns) hint.textContent = "Оставьте хотя бы один столбец";
  const all = $("#togglePage");
  if (all) all.indeterminate = all.dataset.mixed === "true";
}
async function goToPage(index, kind = category) {
  if (!Number.isInteger(index) || index < 0 || !latest) return;
  if (latest.type !== "plan") {
    reportPage = Math.min(Math.max(0, Math.ceil(latest.rows.length / 60) - 1), index);
    renderView();
    return;
  }
  const rev = revision;
  if (kind === category && currentPage.pages) index = Math.min(currentPage.pages - 1, index);
  const result = await request(
    "page",
    { page: index, category: kind, version: latest.version },
    "Готовим страницу…",
  );
  if (result && rev === revision) {
    category = kind;
    currentPage = result;
    renderView();
  }
}
function handlePreviewChange(el) {
  if (!latest) return;
  if (el.dataset.exclude !== undefined) {
    const i = +el.dataset.exclude;
    toggleEntry(
      currentPage.rows.find((row) => row.id === i),
      el.checked,
    );
    $(".metrics").outerHTML = planMetrics();
    el.closest("tr").classList.toggle("skipped", !el.checked);
    const all = $("#togglePage");
    if (all) {
      const rows = currentPage.rows.filter((r) => r.canChange);
      all.checked = rows.every((r) => !excluded.has(r.id));
      all.dataset.mixed = String(!all.checked && rows.some((r) => !excluded.has(r.id)));
    }
    updateActions();
  }
  if (el.id === "togglePage") {
    const grid = $(".gridTable");
    const top = grid.scrollTop;
    for (const r of currentPage.rows) toggleEntry(r, el.checked);
    renderView();
    $(".gridTable").scrollTop = top;
  }
}
function confirmUpdate(action, then) {
  if (
    latest.type !== "plan" ||
    !["sync", "compare"].includes(rule.op) ||
    (!latest.emptyInputs && !latest.repeated)
  )
    return then();
  const messages = [];
  if (latest.repeated) {
    const conflict = {
      first: "Берём первую строку.",
      last: "Берём последнюю строку.",
      skip: "Строки с этими ключами пропускаем.",
    };
    messages.push(
      "Повторов ключа во втором файле — " + fmt(latest.repeated) + ". " + conflict[rule.params.conflicts],
    );
  }
  if (latest.emptyInputs)
    messages.push(
      "Пустых значений — " +
        fmt(latest.emptyInputs) +
        ". " +
        (rule.params.skipEmpty
          ? "Оставляем исходные значения."
          : "Переносим пустые значения. Это может очистить заполненные ячейки."),
    );
  confirmDialog(
    "Проверить правила обновления",
    messages.join(" ") + " Параметры можно поменять в разделе «Обновить поля».",
    action,
    then,
  );
}
function exportMenu(anchor) {
  const options = [];
  if (latest.type === "plan") {
    if (latest.changed) options.push({ id: "result", label: "Таблица после правки", glyph: "grid" });
    if (canShow() && category !== "all")
      options.push({ id: category, label: "Текущая группа строк", glyph: "filter" });
    if (rule.op === "dedup") {
      options.push(
        { id: "duplicates", label: "Все строки с повторами", glyph: "stack" },
        { id: "remove", label: "Удаляемые повторы", glyph: "bin" },
      );
    }
    if (latest.issues) options.push({ id: "issues", label: "Строки с проблемами", glyph: "warning" });
    if (latest.counts.extra) options.push({ id: "extra", label: "Новые строки второго файла", glyph: "plus" });
    if (latest.counts.missing) options.push({ id: "missing", label: "Строки без пары", glyph: "list" });
    if (latest.counts.change) options.push({ id: "changes", label: "Исходные строки изменений", glyph: "edit" });
    if (latest.matched) options.push({ id: "scope", label: "Все подходящие строки", glyph: "filter" });
    options.push({ id: "audit", label: "Отчёт с причинами", glyph: "audit" });
  } else options.push({ id: "result", label: "Сохранить результат…", glyph: "export" });
  picker(
    anchor,
    options,
    guard(async (id) => {
      const write = async () => {
        const data = await request(
          "export",
          { ...currentVersion(), category: id === "audit" ? category : id, audit: id === "audit" },
          "Экспортируем…",
        );
        if (data) notice("Сохранено · " + data.path, "success", true);
      };
      return id === "result" ? confirmUpdate("Экспортировать", write) : write();
    }),
    { search: false, width: 282 },
  );
}
async function performApply() {
  if (!latest) return;
  const result = await request("apply", currentVersion(), "Применяем…");
  if (!result && !task) notice("Операция отменена");
}
async function handlePreview(el, act, arg, index) {
  if (act === "pickRef") return openRef();
  if (act === "firstStep") return chooseOperation(el, true);
  if (!latest) return;
  if (act === "all") {
    excluded.clear();
    renderView();
    return;
  }
  if (act === "category") return goToPage(0, arg);
  if (act === "page") return goToPage(+arg);
  if (act === "detail") return inspectEntry(+arg);
  if (act === "jump") {
    const column = +index >= 0 && +index < doc.width ? +index : doc.selection.col;
    return send("jump", { row: +arg, column });
  }
  if (act === "prefer") {
    rule.preferred ??= [];
    rule.preferred.push(+arg - (doc.header ? 0 : 1));
    const page = currentPage.page,
      kind = category;
    update(true);
    await preview();
    if (latest && kind !== "all" && latest.counts[kind]) await goToPage(0, kind);
    if (latest && page > 0) await goToPage(page);
    return;
  }
  if (act === "export") return exportMenu(el);
  if (act === "show")
    return request(
      "show",
      { ...currentVersion(), category: rule.op === "filter" ? "scope" : category },
      "Показываем строки…",
    );
  if (act === "apply") {
    const clears = (r) =>
      (r.op === "set" && !r.params.value) ||
      (r.op === "dict" &&
        ((r.params.common && !r.params.target) ||
          (!r.params.fromRef && !r.params.common && r.mapping.some(([a, b]) => a && !b))));
    if (
      isDestructive(rule.op) ||
      clears(rule) ||
      (latest.type === "recipe" && steps.some((s) => isDestructive(s.rule.op) || clears(s.rule)))
    )
      return confirmDialog(
        "Применить изменения?",
        "Изменения затронут текущую таблицу. До сохранения оригинал на диске останется прежним. Отмена всей операции — ⌘Z.",
        "Применить",
        performApply,
      );
    return confirmUpdate("Обновить", performApply);
  }
  if (act === "writeBatch" || act === "writeParts") {
    const result = await request(act, { version: latest.version }, "Сохраняем файлы…");
    if (result) notice("Готово · " + result.path, "success", true);
    return;
  }
  if (typeof plotAction === "function") return plotAction(el, act, arg);
}

// The normal preview is intentionally short. Fetch one bounded section only
// when a reader wants to check the full text or a very wide change.
async function inspectEntry(index, page = 0, part = 0) {
  const item = currentPage?.rows.find((r) => r.id === index);
  if (!item || task) return;
  const detail = await request("inspect", { index, page, part, version: latest.version }, "Открываем строку…");
  if (!detail) return;
  const stepper = (key, pos, total, label) =>
    total <= 1
      ? ""
      : `<div class="row gap0">
    ${mini(key + ":" + (pos - 1), "left", "Назад", pos ? "" : "disabled")}
    <small>${esc(label)} · ${fmt(pos + 1)} / ${fmt(total)}</small>
    ${mini(key + ":" + (pos + 1), "right", "Вперёд", pos + 1 < total ? "" : "disabled")}
    </div>`;
  const title = (item.row > 0 ? "Строка " : "Строка второго файла ") + fmt(item.row > 0 ? item.row : item.other);
  const fields =
    "Столбцы " +
    fmt(detail.from) +
    "–" +
    fmt(detail.from + detail.cells.length - 1) +
    " из " +
    fmt(detail.fields);
  const value = (s, size) => (s ? esc(s) : `<span class="note">${size ? "Конец значения" : "Пусто"}</span>`);
  const cells = detail.cells
    .map(
      (c) => `<div class="inspected">
      <h3>${esc(c.name)}</h3>
      <div class="${item.count ? "comparison" : "singleCell"}">
        <pre>${value(c.old, c.oldSize)}</pre>
        ${item.count ? `<pre class="after">${value(c.next, c.newSize)}</pre>` : ""}
      </div>
    </div>`,
    )
    .join("");
  const heading = item.count ? '<div class="comparison"><small>Было</small><small>Стало</small></div>' : "";
  const nav =
    stepper("fields", page, detail.pages, "Страница") + stepper("part", part, detail.parts, "Фрагмент текста");
  const checkButton = item.canChange
    ? btn(
        "include",
        excluded.has(index) ? "Вернуть в правку" : "Исключить из правки",
        excluded.has(index) ? "check" : "minus",
        "link",
      )
    : "";
  popup(
    null,
    `<div class="detailHeading stack">
    <div class="spread"><h2>${esc(title)}</h2>${mini("dismiss", "close", "Закрыть")}</div>
    ${item.note ? note(item.note) : ""}
    ${heading}</div><div class="detailBody">${cells}</div>
    ${nav ? `<div class="popFoot spread">${nav}</div>` : ""}
    <div class="popFoot spread"><small>${esc(fields)}</small><div class="row">${checkButton}${btn("dismiss", "Готово", "", "primary")}</div></div>`,
    752,
    Math.min(innerHeight - 40, 696),
  );
  popClick = (el) => {
    const [key, arg] = splitAction(el);
    if (key === "dismiss") dismissPop();
    if (key === "fields") return inspectEntry(index, +arg);
    if (key === "part") return inspectEntry(index, page, +arg);
    if (key === "include") {
      dismissPop();
      const box = $('[data-exclude="' + index + '"]');
      if (box) box.click();
    }
  };
}
