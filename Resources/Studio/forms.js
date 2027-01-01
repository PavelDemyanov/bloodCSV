"use strict";

const needsCondition = (o) => !["empty", "full", "number", "badNumber", "date", "badDate"].includes(o);
const pair = (a, b) => '<div class="pair">' + a + b + "</div>";
function colPick(action, id, file = doc, none = "Выбрать") {
  const c = col(id, file);
  return `<button class="picker" data-act="${action}" title="${esc(c ? colFull(id, file) : none)}">${c ? `<span class="letter">${esc(c.letter)}</span>` : ""}<span class="ellipsis">${esc(c ? c.title || "Без названия" : none)}</span>${icon("down")}</button>`;
}
function multiCol(key, ids, title, many = true) {
  if (ids.length <= 1)
    return field(title, colPick("columns:" + key, ids[0]), many ? "Можно выбрать несколько столбцов" : "");
  const tags = ids
    .slice(0, 30)
    .map(
      (c) =>
        `<button class="toned" data-act="removeCol:${key}:${c}" title="Убрать ${esc(colFull(c))}"><span class="ellipsis">${esc(colTitle(c))}</span>${icon("close")}</button>`,
    )
    .join("");
  return field(
    title,
    `<div class="taglist">${tags}${ids.length > 30 ? `<small>Ещё ${ids.length - 30}</small>` : ""}${btn("columns:" + key, "Изменить", "plus", "link")}</div>`,
  );
}
function opButton() {
  const o = ops[rule.op];
  return `<button class="picker op" data-act="chooseOp" title="Выбрать действие">${icon(o.glyph)}<span class="ellipsis">${esc(o.label)}</span>${icon("down")}</button>`;
}
function optionButton(action, items, current, title) {
  const found = items.find(([id]) => id === current);
  const caption = found?.[1] || title;
  return (
    '<button class="picker" data-act="' +
    esc(action) +
    '" aria-label="' +
    esc(title + " · " + caption) +
    '" title="' +
    esc(caption) +
    '"><span class="ellipsis">' +
    esc(caption) +
    "</span>" +
    icon("down") +
    "</button>"
  );
}
function scopeForm() {
  const choice = [["all", "Все", "Все строки файла"]];
  if (doc.filtered) choice.push(["visible", "Видимые", "После фильтра"]);
  if (doc.selection.size > 0) choice.push(["selection", "Выделение", "Выделенные в таблице строки"]);
  const n = scope === "selection" ? doc.selection.size : scope === "visible" ? doc.visible : doc.height;
  let html =
    `<div class="head"><h2>Строки</h2><small>${fmt(n)} из ${fmt(doc.height)}</small></div>` +
    segment("scope", choice, scope);
  if (rule.conditions.length) {
    html += `<div class="head">${
      rule.conditions.length > 1
        ? segment(
            "any",
            [
              ["all", "И"],
              ["any", "ИЛИ"],
            ],
            rule.any ? "any" : "all",
          )
        : "<h3>Условие</h3>"
    }
      <div class="row gap0">${mini("saveFilter", "save", "Сохранить набор условий")}${mini("clearConditions", "bin", "Убрать все условия")}</div></div>`;
    html += rule.conditions
      .map((c, i) => {
        const test = (pickerKey) => `condition:${i}:${pickerKey}`;
        const text = !["gt", "gte", "lt", "lte", "before", "after", "numeric"].includes(c.op);
        const op = optionButton("comparison:" + i, conditions, c.op, "Сравнение");
        return `<div class="rule"><div class="row">${colPick("condition:" + i, c.col)}${mini("delCondition:" + i, "close", "Удалить условие")}</div>
        ${needsCondition(c.op) ? pair(op, input(test("value"), c.value, text ? "Значение" : "Число или дата", 'aria-label="Значение условия"')) : op}
        ${text && needsCondition(c.op) ? check(test("sensitive"), "Учитывать регистр", c.sensitive) : ""}</div>`;
      })
      .join("");
  }
  html += `<div class="spread">${btn("addCondition", "Условие", "plus", "link")}${library.filters.length ? btn("filters", "Сохранённые", "folder", "ghost") : ""}</div>`;
  if (doc.filtered && scope === "all") html += '<p class="alert">В обработку войдут и скрытые строки.</p>';
  return section(html);
}
function fieldInput(name, key, ph = "", attrs = "") {
  return field(name, input("param:" + key, rule.params[key], ph, attrs));
}
const flagInput = (key, label) => check("param:" + key, label, key === "newColumn" ? adding : !!rule.params[key]);
const setting = (title, key, items) => field(title, select("param:" + key, items, rule.params[key]));
const decimals = () =>
  setting("Разделитель", "decimal", [
    ["auto", "Исходный"],
    ["dot", "Точка"],
    ["comma", "Запятая"],
  ]);
const digitsField = () => fieldInput("После запятой", "precision", "Авто", 'inputmode="numeric"');
function valuesForm() {
  const o = rule.op,
    p = rule.params,
    example = o === "example";
  let html = "";
  if (!example)
    html += segment(
      "dictmode",
      [
        ["inline", "Свои пары"],
        ["file", "Из файла"],
      ],
      p.fromRef ? "file" : "inline",
    );
  if (!example && p.fromRef) {
    html += referenceForm();
    if (ref)
      html += pair(
        field("Было", colPick("dictRight:0", rule.rightColumns[0], ref)),
        field("Стало", colPick("dictRight:1", rule.rightColumns[1], ref)),
      );
  } else {
    const key = example ? "examples" : "mapping";
    const pairs = rule[key];
    if (!example) html += flagInput("common", "Одно значение для всех вариантов");
    if (!example && p.common)
      html +=
        fieldInput("Заменить на", "target", "Общее написание") +
        (p.target === "" ? '<p class="alert">Пустое значение очистит выбранные ячейки.</p>' : "");
    html += `<div class="head"><h3>${example ? "Примеры" : "Значения"}</h3>${btn("values", "Взять из таблицы", "list", "link")}</div>`;
    if (!example && p.common) {
      html +=
        '<div class="taglist">' +
        pairs
          .map(
            ([v], i) =>
              '<button class="toned" data-act="dropPair:' +
              i +
              '"><span class="ellipsis">' +
              esc(v || "(пусто)") +
              "</span>" +
              icon("close") +
              "</button>",
          )
          .join("") +
        "</div>";
    } else
      html +=
        `<div class="stack">${pairs.map(([a, b], i) => `<div class="dictrow">${input(key + ":" + i + ":0", a, "Было")}${icon("arrow")}${input(key + ":" + i + ":1", b, "Стало")}${mini("dropPair:" + i, "close", "Убрать пару")}</div>`).join("")}</div>` +
        btn("addPair", example ? "Добавить пример" : "Добавить пару", "plus", "ghost");
  }
  if (!example)
    html += flagInput("ignoreCase", "Не учитывать регистр") + flagInput("ignoreSpace", "Не учитывать пробелы");
  return html;
}
function ruleForm() {
  const o = rule.op,
    p = rule.params;
  let html = "";
  if (o === "output") {
    return (
      setting("Кодировка", "style", [
        ["keep", "Сохранить исходную"],
        ["utf8", "UTF-8"],
        ["bom", "UTF-8 с BOM"],
        ["1251", "Windows-1251"],
        ["utf16", "UTF-16 LE"],
      ]) +
      setting("Разделитель", "value", [
        ["keep", "Исходный"],
        [",", "Запятая"],
        [";", "Точка с запятой"],
        ["tab", "Табуляция"],
        ["|", "Вертикальная черта"],
      ]) +
      setting("Концы строк", "extra", [
        ["keep", "Исходные"],
        ["lf", "LF"],
        ["crlf", "CRLF"],
      ]) +
      flagInput("quotes", "Заключать сложные поля в кавычки")
    );
  }
  if (o === "dedup") {
    html += multiCol("keys", rule.keys, "Ключевые столбцы");
    html += setting("Какую строку оставить", "style", [
      ["first", "Первую"],
      ["last", "Последнюю"],
      ["complete", "Самую заполненную"],
      ["latest", "Последнюю по дате"],
    ]);
    if (p.style === "latest") html += field("Столбец с датой", colPick("dateOrder", rule.order));
    if (rule.preferred?.length) html += btn("autoKeep", "Снять ручной выбор", "reset", "link");
    html +=
      flagInput("ignoreCase", "Не учитывать регистр") +
      flagInput("ignoreSpace", "Не учитывать пробелы") +
      flagInput("includeBlank", "Сравнивать пустые ключи");
    html += flagInput("merge", "Дополнить из остальных строк");
    if (p.merge)
      html +=
        flagInput("combine", "Соединять разные значения") +
        (p.combine ? fieldInput("Разделитель", "extra", " / ") : "");
    return html;
  }
  if (o === "validate")
    html += setting("Что проверить", "style", [
      ["structure", "Число полей и кавычки"],
      ["empty", "Пустые поля"],
      ["date", "Даты"],
      ["time", "Повторы и разрывы времени"],
      ["number", "Числа"],
      ["email", "Адреса e-mail"],
      ["regex", "Соответствие RegExp"],
    ]);
  if (!noCol.includes(o) && !(o === "validate" && p.style === "structure") && !(computed.includes(o) && adding)) {
    const many = !oneCol.includes(o) && !computed.includes(o) && p.style !== "time";
    html += multiCol("columns", rule.columns, many ? "Столбцы" : "Столбец", many);
  }
  if (o === "dict" || o === "example") html += valuesForm();
  if (o === "set" || o === "fill")
    html += field(
      "Значение",
      `<textarea data-key="param:value" placeholder="${o === "set" ? "Пусто — очистить ячейки" : "Новый текст"}" spellcheck="false">${esc(p.value)}</textarea>`,
    );
  if (o === "substitute") {
    html +=
      fieldInput("Найти", "value", "Текст или выражение") +
      fieldInput("Заменить на", "extra", "Оставьте пустым для удаления");
    html +=
      flagInput("ignoreCase", "Не учитывать регистр") +
      flagInput("whole", "Ячейка целиком") +
      flagInput("regex", "Регулярное выражение");
  }
  if (o === "phone") html += fieldInput("Код страны", "country", "Авто");
  if (o === "prefix") html += pair(fieldInput("В начале", "value"), fieldInput("В конце", "extra"));
  if (o === "between")
    html += pair(fieldInput("После", "value", "Например, ["), fieldInput("До", "extra", "Например, ]"));
  if (o === "split")
    html +=
      setting("Разделять", "style", [
        ["words", "По словам"],
        ["separator", "По разделителю"],
      ]) +
      (p.style === "words" ? "" : fieldInput("Разделитель", "value", "Например, ; или \\t")) +
      fieldInput("Названия новых столбцов", "new", "Часть");
  if (o === "formula" || o === "template") {
    html += `<div class="field"><div class="head"><h3>${o === "formula" ? "Формула" : "Шаблон"}</h3>${btn("insertRef", "Столбец", "plus", "link")}</div><textarea class="mono" data-key="param:value" spellcheck="false" id="expression">${esc(p.value)}</textarea></div>`;
  }
  if (o === "sequence")
    html +=
      pair(fieldInput("Начать с", "value", "1"), fieldInput("Шаг", "increment", "1")) +
      fieldInput("Префикс", "extra", "Например, SKU-");
  if (["percent", "add", "subtract", "multiply", "divide", "shift"].includes(o)) {
    const label = {
      percent: "Изменение, %",
      add: "Прибавить",
      subtract: "Вычесть",
      multiply: "Множитель",
      divide: "Делитель",
      shift: "Смещение, с",
    }[o];
    html += fieldInput(label, "value", o === "percent" ? "Например, −12,5" : "Число", 'inputmode="decimal"');
  }
  if (o === "date")
    html += setting("Новый формат", "style", [
      ["iso", "2026-12-31"],
      ["dmy", "31.12.2026"],
      ["us", "12/31/2026"],
      ["iso-time", "Дата и время"],
      ["epoch", "Unix · секунды"],
      ["millis", "Unix · миллисекунды"],
    ]);
  if (o === "date" || o === "shift" || (o === "validate" && p.style === "date"))
    html += flagInput("monthFirst", "Во входных датах месяц перед днём");
  if (o === "unit") html += field("Из каких единиц и в какие", optionButton("units", units, p.style, "Единицы"));
  if (o === "decimal")
    html +=
      setting("Дробная часть", "decimal", [
        ["dot", "Через точку"],
        ["comma", "Через запятую"],
      ]) +
      setting("Разряды", "style", [
        ["plain", "Без разделителя тысяч"],
        ["thousands", "Убрать разделитель тысяч"],
      ]);
  if (mathOps.includes(o)) {
    html += pair(digitsField(), decimals());
    const step = fieldInput("Округлять до кратного", "step", "Например, 0,05 или 10");
    if (o === "round") html += step;
    const advanced =
      (o === "percent" ? step : "") +
      flagInput("fixed", "Дополнять нулями") +
      flagInput("nonnegative", "Пропустить отрицательный результат");
    const open =
      p.fixed || p.nonnegative || (o === "percent" && p.step) || $("#numberOptions[open]")?.dataset.op === o;
    html +=
      '<details id="numberOptions" data-op="' +
      esc(o) +
      '"' +
      (open ? " open" : "") +
      '><summary>Дополнительно</summary><div class="stack">' +
      advanced +
      "</div></details>";
  }
  if (o === "validate" && p.style === "time")
    html += fieldInput("Порог разрыва, с", "value", "0 — не проверять разрывы");
  if (o === "validate" && p.style === "regex")
    html +=
      fieldInput("Шаблон для всей ячейки", "value", "Например, [A-Z]{2}-[0-9]+") +
      flagInput("ignoreCase", "Не учитывать регистр");
  if (o === "interpolate") {
    html += field("Ось интерполяции", colPick("axis", rule.keys[0], doc, "По номерам строк"));
    html += fieldInput("Максимум пустых строк подряд", "limit", "0 — без ограничения") + digitsField();
  }
  if (o === "spikes") {
    html +=
      fieldInput("Порог отклонения", "value", "Число") +
      setting("Что сделать", "style", [
        ["report", "Только отметить"],
        ["replace", "Заменить средним соседей"],
      ]);
    if (p.style === "replace") html += digitsField();
  }
  if (canAdd.includes(o) && (o !== "spikes" || p.style === "replace")) {
    const multiple = rule.columns.length > 1;
    html += flagInput("newColumn", multiple ? "Записать в новые столбцы" : "Записать в новый столбец");
    if (adding) {
      html += fieldInput(multiple ? "Начало заголовков" : "Заголовок", "new", "Название нового столбца");
      if (multiple) html += note("Для каждого выбранного столбца справа появится отдельный результат.");
    }
  }
  if (
    (mathOps.includes(o) && o !== "formula") ||
    ["date", "decimal", "prefix", "between", "domain", "shift", "example"].includes(o) ||
    (o === "validate" && !["empty", "structure"].includes(p.style))
  )
    html += flagInput("skipEmpty", "Пропускать пустые ячейки");
  return html;
}
function referenceForm() {
  let html = btn("reference", ref ? "Выбрать другой файл" : "Открыть второй CSV…", "folder", "toned");
  if (ref)
    html += `<div class="stack"><b class="ellipsis" title="${esc(ref.name)}">${esc(ref.name)}</b><small>${fmt(ref.height)} строк · ${fmt(ref.width)} столбцов</small>${check("refHeader", "Первая строка — заголовок", ref.header)}</div>`;
  return html;
}
function autoMatch(r) {
  if (!ref) return;
  if (r.op === "dict") {
    r.rightColumns = [0, Math.min(ref.width - 1, 1)];
    return;
  }
  const other = (id) => ref.columns.find((c) => c.title && fold(c.title) === fold(col(id)?.title))?.id;
  const time = ref.columns.find((c) => c.type === "date")?.id;
  r.rightKeys = r.keys.map(
    (id, i) => other(id) ?? (r.op === "sync" && !i ? time : undefined) ?? (id < ref.width ? id : 0),
  );
  r.columns = [];
  r.rightColumns = [];
  if (r.op === "compare") {
    for (const c of doc.columns) {
      const o = other(c.id) ?? (!doc.header && !ref.header && c.id < ref.width ? c.id : undefined);
      if (o !== undefined && !r.keys.includes(c.id) && !r.rightKeys.includes(o)) {
        r.columns.push(c.id);
        r.rightColumns.push(o);
      }
    }
  }
  if (!r.columns.length && ref.width > 1) {
    const src =
      ref.columns.find((c) => !r.rightKeys.includes(c.id) && c.type === "number") ||
      ref.columns.find((c) => !r.rightKeys.includes(c.id));
    if (src) {
      r.columns = [-1];
      r.rightColumns = [src.id];
    }
  }
}
function mappingPair(key, i) {
  const k = key === "keys" ? "rightKeys" : "rightColumns";
  const canRemove = key === "columns" || i > 0;
  return `<div class="dictrow">${colPick("join:" + k + ":" + i, rule[k][i], ref)}${icon("arrow")}${colPick("join:" + key + ":" + i, rule[key][i], doc, "+ Новый")}${canRemove ? mini("dropJoin:" + key + ":" + i, "close", "Удалить пару") : ""}</div>`;
}
function filesForm() {
  const o = rule.op,
    p = rule.params;
  let html = section(opButton() + note(ops[o].hint));
  if (o === "merge")
    return (
      html +
      section(
        flagInput("origin", "Добавить имя исходного файла") + btn("merge", "Выбрать файлы…", "plus", "toned"),
      )
    );
  if (o === "splitFiles")
    return (
      html +
      section(
        segment(
          "splitBy",
          [
            ["rows", "По строкам"],
            ["column", "По значению"],
          ],
          p.style,
        ) +
          (p.style === "rows"
            ? fieldInput("Строк в каждой части", "value", "10000")
            : colPick("columns:columns", rule.columns[0])) +
          note("Все части сохранятся в отдельной новой папке."),
      )
    );
  html += section(referenceForm());
  if (!ref) return html;
  const sync = o === "sync";
  html += section(
    `<h2>${sync ? "Время и ключи" : "Сопоставить ключи"}</h2><small>Из второго файла → в текущий</small>` +
      rule.keys.map((c, i) => mappingPair("keys", i)).join("") +
      btn("addJoin:keys", "Ещё ключ", "plus", "link") +
      (sync
        ? pair(fieldInput("Допуск, мс", "tolerance", "250"), fieldInput("Сдвиг второго, с", "offset", "0"))
        : flagInput("ignoreCase", "Не учитывать регистр") + flagInput("ignoreSpace", "Не учитывать пробелы")),
  );
  html += section(
    `<div class="spread"><h2>Обновить поля</h2>${btn("match", "По заголовкам", "swap", "link")}</div>` +
      (rule.columns.length
        ? rule.columns.map((c, i) => mappingPair("columns", i)).join("")
        : note("Без полей обновления сравниваются только ключи.")) +
      btn("addJoin:columns", "Добавить поле", "plus", "link") +
      (sync
        ? ""
        : setting("Повтор ключа во втором файле", "conflicts", [
            ["skip", "Отметить конфликт"],
            ["first", "Взять первую строку"],
            ["last", "Взять последнюю строку"],
          ])) +
      flagInput("onlyBlank", "Заполнять только пустые") +
      flagInput("skipEmpty", "Не переносить пустые значения"),
  );
  return html + scopeForm();
}
function graphForm() {
  const gps = rule.op === "map";
  let html = section(
    segment(
      "op",
      [
        ["chart", "График"],
        ["map", "Маршрут"],
      ],
      rule.op,
    ),
  );
  html += section(
    gps
      ? field("Широта", colPick("columns:columns", rule.columns[0])) +
          field("Долгота", colPick("axis", rule.keys[0])) +
          note("Координаты в десятичных градусах. Маршрут и географическая подложка обрабатываются на этом Mac.")
      : multiCol("columns", rule.columns, "Показатели · до 6") +
          field("Горизонтальная ось", colPick("axis", rule.keys[0], doc, "Номер строки")) +
          flagInput("normalize", "Общая шкала от 0 до 100%") +
          note(
            "При общей шкале каждая линия показана от своего минимума до максимума. При наведении видны исходные значения.",
          ),
  );
  html += scopeForm();
  if (!gps)
    html += section(
      "<h3>Обработка ряда</h3>" +
        btn("tool:interpolate", "Заполнить пропуски", "chart", "ghost") +
        btn("tool:spikes", "Найти скачки", "audit", "ghost") +
        btn("tool:sync", "Совместить журналы", "clock", "ghost"),
    );
  return html;
}
function recipeForm() {
  let html = section(
    `<div class="head"><h2>${esc(savedName || "Шаги рецепта")}</h2>${btn("load", "Открыть", "folder", "link")}</div>` +
      (steps.length
        ? steps
            .map(
              (
                s,
                i,
              ) => `<div class="step"><button data-act="editStep:${i}" title="Изменить шаг"><b class="num">${i + 1}</b><span>${esc(s.name)}</span></button>
      ${mini("up:" + i, "up", "Поднять", i === 0 ? "disabled" : "")}${mini("down:" + i, "down", "Опустить", i === steps.length - 1 ? "disabled" : "")}${mini("dropStep:" + i, "close", "Удалить шаг")}</div>`,
            )
            .join("")
        : note("Настройте действие в «Правке» и нажмите «В рецепт» или выберите первый шаг здесь.")) +
      btn("newStep", "Добавить шаг", "plus", "toned") +
      btn("outputStep", "Формат сохранения", "export", "ghost"),
  );
  if (steps.some((s) => s.rule.op === "compare" || s.rule.op === "sync" || s.rule.params?.fromRef)) {
    html += section(
      "<h2>Файл для сверки</h2>" +
        referenceForm() +
        note("Все шаги сверки используют один выбранный файл. Его путь не записывается в рецепт."),
    );
  }
  const off = steps.length ? "" : "disabled";
  html += section(
    pair(btn("saveSteps", "Сохранить", "save", "", off), btn("saveRecipe", "В JSON", "export", "", off)) +
      btn("loadRecipe", "Открыть рецепт из JSON…", "folder", "ghost") +
      btn("newRecipe", "Новый рецепт", "plus", "ghost", off),
  );
  html += section(
    "<h2>Обработка папки</h2>" +
      note("Рецепт применяется ко всем строкам каждого файла с учётом условий шагов. Сначала проверьте отчёт.") +
      btn("batch", "Проверить папку…", "folder", "", off),
  );
  return html;
}
function renderControls(reset = false) {
  const old = reset ? 0 : $("#controls").scrollTop;
  const o = rule.op;
  let html = "";
  if (tab === "files") html = filesForm();
  else if (tab === "chart") html = graphForm();
  else if (tab === "recipe") html = recipeForm();
  else {
    let labels = `<div class="head"><h2>${editingStep >= 0 ? "Шаг " + (editingStep + 1) : "Действие"}</h2>${editingStep >= 0 ? btn("stopStep", "К рецепту", "back", "link") : ""}</div>`;
    html = section(labels + opButton() + (ops[o].hint ? note(ops[o].hint) : ""));
    const form = ruleForm();
    if (!isWhole(o)) html += scopeForm();
    if (form) html += section(form);
  }
  $("#controls").innerHTML = html;
  $("#controls").scrollTop = old;
  $$("#controls input,#controls select,#controls textarea").forEach((el) => {
    if (!el.hasAttribute("aria-label")) {
      const caption = el.closest(".field")?.querySelector("span")?.textContent;
      if (caption || el.placeholder) el.setAttribute("aria-label", caption || el.placeholder);
    }
  });
  const saveable = (tab === "edit" && o !== "filter") || (["compare", "sync"].includes(o) && ref);
  $("#sideActions").innerHTML = saveable
    ? btn("toRecipe", editingStep >= 0 ? "Сохранить шаг" : "В рецепт", editingStep >= 0 ? "save" : "plus", "link")
    : tab === "edit" && rule.conditions.length
      ? btn("saveFilter", "Сохранить условия", "save", "link")
      : "";
}

function changeField(el, redraw) {
  const [kind, key, index] = (el.dataset.key || "").split(":");
  const value = el.type === "checkbox" ? el.checked : el.value;
  if (kind === "param") {
    if (key === "newColumn") {
      adding = value;
      if (value) rule.params.new = "Результат";
      else delete rule.params.new;
      if (!rule.columns.length) rule.columns = [doc.selection.col];
    } else if (key === "style" && rule.op === "validate") {
      rule.params.style = value;
      rule.params.value = "";
      if (value === "time")
        rule.columns = [doc.columns.find((c) => c.type === "date")?.id ?? rule.columns[0] ?? doc.selection.col];
      if (!rule.columns.length) rule.columns = [doc.selection.col];
    } else if (key === "style" && rule.op === "spikes") {
      rule.params.style = value;
      if (value === "report") {
        adding = false;
        delete rule.params.new;
      }
    } else if (key === "normalize" && latest) {
      rule.params.normalize = value;
      renderView();
      return;
    } else if (key === "common") {
      rule.params.common = value;
      if (value && rule.params.target == null) rule.params.target = rule.mapping[0]?.[0] ?? "";
      if (!value) rule.mapping = rule.mapping.map(([a, b]) => [a, b || rule.params.target || ""]);
    } else rule.params[key] = value;
  }
  if (kind === "condition") rule.conditions[+key][index] = value;
  if (kind === "mapping" || kind === "examples") rule[kind][+key][+index] = value;
  if (kind === "refHeader") {
    guard(openRef)("refHeader", { header: value });
    return;
  }
  if (kind) update(redraw);
  if (key === "newColumn" && adding) {
    const name = $('[data-key="param:new"]');
    name?.scrollIntoView({ block: "nearest" });
    name?.select();
  }
}
function packedRule() {
  const r = clone(rule),
    o = r.op;
  if (adding && !r.params.new?.trim()) throw new Error("Укажите заголовок нового столбца.");
  if (adding && computed.includes(o)) r.columns = [];
  if (o === "dedup" && r.params.style !== "latest") delete r.order;
  if (o === "dict") {
    r.mapping = r.params.fromRef
      ? []
      : r.params.common
        ? r.mapping.map(([a]) => [a, r.params.target ?? ""])
        : r.mapping.filter(([before, after]) => before || after);
    if (!r.params.fromRef && !r.mapping.length) throw new Error("Укажите хотя бы одну пару замен.");
  }
  if (o === "example") r.examples = r.examples.filter((pair) => pair[0] || pair[1]);
  if (o === "validate" && r.params.style === "structure") r.columns = [];
  if (o === "validate" && r.params.style === "empty") r.params.skipEmpty = false;
  if (["removeRows", "keepRows"].includes(o) && !r.conditions.length)
    throw new Error("Сначала задайте условие для строк.");
  const numberKeys = ["value", "precision", "step", "increment", "limit", "offset", "tolerance"];
  if ([...mathOps, "shift", "sequence", "spikes", "interpolate", "sync"].includes(o) && o !== "formula") {
    for (const k of numberKeys)
      if (typeof r.params[k] === "string") r.params[k] = r.params[k].replaceAll("−", "-").trim();
  }
  return r;
}
function makeStep(withRule = packedRule()) {
  const used = new Set([
    ...withRule.columns,
    ...withRule.keys,
    ...(withRule.order !== undefined ? [withRule.order] : []),
    ...withRule.conditions.map((c) => c.col),
  ]);
  const right = new Set([...withRule.rightKeys, ...withRule.rightColumns]);
  return {
    header: doc.header,
    name: ops[withRule.op].label,
    rule: withRule,
    referenceHeader: !!ref?.header,
    refBindings: ref?.header ? [...right].filter((i) => i >= 0).map((i) => [i, col(i, ref)?.title || ""]) : [],
    bindings: doc.header ? [...used].filter((i) => i >= 0).map((i) => [i, col(i)?.title || ""]) : [],
  };
}
function loadStep(step) {
  if (!step || !ops[step.rule?.op]) throw new Error("Неизвестный шаг рецепта.");
  if (step.header !== doc.header)
    throw new Error("Для этого шага нужен такой же режим заголовков, как в исходном файле.");
  const r = clone(step.rule);
  const links = new Map(step.bindings || []);
  const remap = (id) => {
    if (id === -1) return id;
    const title = links.get(id);
    if (!title) {
      if (!col(id)) throw new Error("Не найден столбец.");
      return id;
    }
    const candidates = doc.columns.filter((c) => fold(c.title) === fold(title));
    if (candidates.length !== 1) throw new Error("Не удалось однозначно определить столбец «" + title + "».");
    return candidates[0].id;
  };
  r.columns = r.columns.map(remap);
  r.keys = r.keys.map(remap);
  if (r.op === "dedup")
    r.order =
      r.params.style === "latest"
        ? remap(r.order)
        : (doc.columns.find((c) => c.type === "date")?.id ?? r.keys[0]);
  for (const c of r.conditions) c.col = remap(c.col);
  if (["compare", "sync"].includes(r.op) || r.params.fromRef) {
    if (!ref || !!step.referenceHeader !== ref.header)
      throw new Error("Укажите общий второй файл и проверьте наличие заголовков.");
    const links = new Map(step.refBindings || []);
    const mapped = (id) => {
      if (!links.get(id)) {
        if (!col(id, ref)) throw new Error("Проверьте поля второго файла.");
        return id;
      }
      const matches = ref.columns.filter((c) => fold(c.title) === fold(links.get(id)));
      if (matches.length !== 1) throw new Error("Проверьте поле «" + links.get(id) + "» во втором файле.");
      return matches[0].id;
    };
    r.rightColumns = r.rightColumns.map(mapped);
    r.rightKeys = r.rightKeys.map(mapped);
  }
  return r;
}
async function openRef(cmd = "reference", args = {}) {
  const file = await request(cmd, args, "Открываем файл…");
  if (!file) {
    renderControls();
    return;
  }
  ref = file;
  if (tab !== "recipe") autoMatch(rule);
  update(true);
}
function saveFilter() {
  if (!rule.conditions.length) throw new Error("Добавьте хотя бы одно условие.");
  const tmp = newRule("filter", []);
  tmp.conditions = clone(rule.conditions);
  tmp.any = rule.any;
  const step = makeStep(tmp);
  nameDialog(
    "Сохранить условия",
    colTitle(tmp.conditions[0].col) + " · " + tmp.conditions.length,
    async (name) => {
      library.filters.unshift({ ...step, name });
      await persist();
      renderControls();
    },
  );
}
function libraryList(kind) {
  const filters = kind === "filters",
    source = library[kind];
  if (!source.length) throw new Error("Сохранённых рецептов пока нет. Можно открыть файл JSON.");
  const body = source
    .map(
      (s, i) =>
        `<div class="row"><button class="grow picker" data-act="load:${i}"><span class="ellipsis">${esc(s.name)}</span><small>${filters ? s.rule.conditions.length : s.steps.length}</small></button>${mini("delete:" + i, "bin", "Удалить")}</div>`,
    )
    .join("");
  popup(
    null,
    `<div class="content"><div class="head"><h2>${filters ? "Сохранённые условия" : "Рецепты на этом Mac"}</h2>${mini("close", "close", "Закрыть")}</div>${body}</div>`,
    390,
    476,
  );
  popClick = guard(async (el) => {
    const [act, i] = splitAction(el);
    if (!act) return;
    dismissPop();
    if (act === "delete") {
      confirmDialog(
        "Удалить «" + source[i].name + "»?",
        "Исходные таблицы останутся нетронутыми.",
        "Удалить",
        async () => {
          source.splice(+i, 1);
          await persist();
          renderControls();
        },
      );
      return;
    }
    if (act === "load") {
      if (filters) {
        const r = loadStep(source[i]);
        rule.conditions = r.conditions;
        rule.any = r.any;
        update(true);
      } else openRecipe(source[i]);
    }
  });
}
function openRecipe(recipe) {
  if (!Array.isArray(recipe?.steps) || !recipe.steps.length) throw new Error("Рецепт пуст.");
  if (
    recipe.steps.some(
      (s) =>
        !s?.rule ||
        (!operations.some((o) => o.id === s.rule.op) && !["compare", "sync", "output"].includes(s.rule.op)),
    )
  )
    throw new Error("Этот рецепт содержит неизвестную операцию.");
  const take = () => {
    savedName = String(recipe.name || "Рецепт");
    steps = clone(recipe.steps);
    editingStep = -1;
    invalidate();
    renderAll(true);
  };
  if (steps.length) confirmDialog("Загрузить рецепт?", "Текущий набор шагов будет заменён.", "Загрузить", take);
  else take();
}
function toRecipe() {
  if (rule.params.fromRef && !ref) throw new Error("Сначала выберите второй файл.");
  if (rule.preferred?.length) throw new Error("Снимите ручной выбор. Номера отдельных строк зависят от файла.");
  const step = makeStep();
  if (steps.length >= 100 && editingStep < 0) throw new Error("В одном рецепте не больше 100 шагов.");
  const commit = () => {
    if (editingStep >= 0) steps[editingStep] = step;
    else steps.push(step);
    editingStep = -1;
    switchTab("recipe");
  };
  if (!isWhole(step.rule.op) && scope !== "all")
    confirmDialog(
      "Добавить действие в рецепт?",
      "Рецепт запоминает условия. На другом файле он рассматривает все строки без текущего выделения и фильтра таблицы.",
      "Добавить",
      commit,
    );
  else commit();
}
function chooseValues(anchor) {
  const o = rule.op,
    key = o === "example" ? "examples" : "mapping",
    c = rule.columns[0];
  return request("values", { scope, column: c, query: pickedValues }, "Считаем значения…").then((data) => {
    if (!data) return;
    const items = data.values
      .filter((e) => o !== "example" || e[0])
      .map(([v, n]) => ({ id: v, label: v || "(пусто)", sub: fmt(n) }));
    const add = (values) => {
      const pairs = rule[key].filter(([a, b]) => a || b);
      for (const value of values) if (!pairs.some(([a]) => a === value)) pairs.push([value, ""]);
      while (pairs.length < (o === "example" ? 2 : 1)) pairs.push(["", ""]);
      rule[key] = pairs;
      if (o === "dict" && pairs.length > 1 && !rule.params.target) {
        rule.params.common = true;
        rule.params.target = pairs[0][0];
      }
      update(true);
    };
    picker(anchor, items, add, { many: true, label: "Найти среди значений", width: 360, max: 100 });
    const search = $("#pop input");
    if (data.omitted || data.count > data.values.length || pickedValues) {
      search.value = pickedValues;
      $("#pop .search").insertAdjacentHTML(
        "beforeend",
        `<div class="head"><small>В списке ${fmt(data.values.length)} из ${fmt(data.count)}</small>${btn("look", "Найти во всех", "", "link")}</div>`,
      );
      const old = popClick;
      popClick = (el) => {
        if (splitAction(el)[0] === "look") {
          pickedValues = search.value;
          dismissPop();
          return chooseValues(anchor);
        }
        return old(el);
      };
    }
  });
}
function chooseOperation(anchor, forRecipe = false) {
  const items = forRecipe
    ? operations.filter((op) => op.id !== "filter")
    : tab === "files"
      ? documents.map((id) => ops[id])
      : operations;
  picker(
    anchor,
    items,
    (id) => {
      if (forRecipe) {
        switchOp(id);
        scope = "all";
        renderControls(true);
      } else if (editingStep >= 0) {
        const step = editingStep;
        switchOp(id, true);
        editingStep = step;
        renderControls();
      } else switchOp(id, tab === "edit");
    },
    { label: "Найти действие", selected: [rule.op], width: 343, search: items.length > 8 },
  );
}
async function handleControl(el, act, arg, index) {
  const i = +arg,
    p = rule.params,
    o = rule.op;
  if (act === "chooseOp") return chooseOperation(el);
  if (act === "comparison" || act === "units") {
    const isUnit = act === "units";
    const current = isUnit ? p.style : rule.conditions[i].op;
    const items = (isUnit ? units : conditions).map(([id, label], j) => ({
      id,
      label,
      group: isUnit
        ? j < 4
          ? "Скорость"
          : j < 10
            ? "Длина"
            : j < 12
              ? "Масса"
              : j < 16
                ? "Время"
                : "Температура"
        : j < 8
          ? "Значение"
          : j < 13
            ? "Сравнение чисел"
            : j < 17
              ? "Тип данных"
              : j < 19
                ? "Дата"
                : "Шаблон",
    }));
    const target = isUnit ? null : col(rule.conditions[i].col);
    const preferred = target?.type === "number" ? "Сравнение чисел" : target?.type === "date" ? "Дата" : "";
    if (preferred) items.sort((a, b) => Number(b.group === preferred) - Number(a.group === preferred));
    return picker(
      el,
      items,
      (id) => {
        if (isUnit) p.style = id;
        else rule.conditions[i].op = id;
        update(true);
        if (!isUnit) document.querySelector('[data-key="condition:' + i + ':value"]')?.select();
      },
      { width: 274, label: isUnit ? "Найти единицы" : "Найти условие", selected: [current] },
    );
  }
  if (act === "scope") {
    scope = arg;
    update(true);
    return;
  }
  if (act === "any") {
    rule.any = arg === "any";
    update(true);
    return;
  }
  if (act === "tool") return switchOp(arg, true);
  if (act === "columns") {
    const multi =
      arg === "keys" ||
      o === "chart" ||
      !(
        oneCol.includes(o) ||
        computed.includes(o) ||
        ["map", "splitFiles"].includes(o) ||
        rule.params.style === "time"
      );
    return chooseColumn(
      el,
      rule[arg],
      (ids) => {
        rule[arg] = Array.isArray(ids) ? ids : [ids];
        pickedValues = "";
        if (o === "dict" || o === "example") {
          rule.mapping = [["", ""]];
          rule.examples = [
            ["", ""],
            ["", ""],
          ];
        }
        update(true);
      },
      { many: multi, max: o === "chart" ? 6 : 4096 },
    );
  }
  if (act === "removeCol") {
    rule[arg] = rule[arg].filter((id) => id !== +index);
    update(true);
    return;
  }
  if (act === "addCondition") {
    rule.conditions.push({
      col: rule.columns[0] >= 0 ? rule.columns[0] : doc.selection.col,
      op: "contains",
      value: "",
      sensitive: false,
    });
    update(true);
    const group = $$("#controls .rule").at(-1);
    group?.scrollIntoView({ block: "nearest" });
    group?.querySelector("input")?.focus({ preventScroll: true });
    return;
  }
  if (act === "condition")
    return chooseColumn(el, rule.conditions[i].col, (c) => {
      rule.conditions[i].col = c;
      update(true);
    });
  if (act === "delCondition") {
    rule.conditions.splice(i, 1);
    update(true);
    return;
  }
  if (act === "clearConditions") {
    rule.conditions = [];
    update(true);
    return;
  }
  if (act === "saveFilter") return saveFilter();
  if (act === "filters") return libraryList("filters");
  if (act === "dropPair" || act === "addPair") {
    const pairs = o === "example" ? rule.examples : rule.mapping;
    if (act === "addPair") pairs.push(["", ""]);
    else pairs.splice(i, 1);
    update(true);
    return;
  }
  if (act === "values") return chooseValues(el);
  if (act === "dictmode") {
    p.fromRef = arg === "file";
    if (p.fromRef && ref) autoMatch(rule);
    update(true);
    return;
  }
  if (act === "dateOrder")
    return chooseColumn(el, rule.order, (c) => {
      rule.order = c;
      rule.preferred = [];
      update(true);
    });
  if (act === "autoKeep") {
    rule.preferred = [];
    update(true);
    return;
  }
  if (act === "dictRight")
    return chooseColumn(
      el,
      rule.rightColumns[i],
      (id) => {
        rule.rightColumns[i] = id;
        update(true);
      },
      { file: ref },
    );
  if (act === "insertRef") {
    const box = $("#expression");
    const start = box.selectionStart,
      end = box.selectionEnd;
    return chooseColumn(el, null, (id) => {
      box.setRangeText(o === "formula" ? formulaRef(id) : "{#" + col(id).letter + "}", start, end, "end");
      p.value = box.value;
      box.focus();
      update();
    });
  }
  if (act === "reference") return openRef();
  if (act === "merge") return preview();
  if (act === "splitBy") {
    p.style = arg;
    update(true);
    return;
  }
  if (act === "axis")
    return chooseColumn(
      el,
      rule.keys[0],
      (id) => {
        rule.keys = [id];
        update(true);
      },
      { extra: o === "map" ? null : "Номер строки", glyph: "list" },
    );
  if (act === "match") {
    autoMatch(rule);
    update(true);
    return;
  }
  if (act === "join")
    return chooseColumn(
      el,
      rule[arg][+index],
      (id) => {
        rule[arg][+index] = id;
        update(true);
      },
      { file: arg.startsWith("right") ? ref : doc, extra: arg === "columns" ? "Новый столбец" : null },
    );
  if (act === "addJoin" || act === "dropJoin") {
    const from = arg === "columns" ? "rightColumns" : "rightKeys";
    if (act === "addJoin") {
      const next = ref.columns.find((c) => !rule[from].includes(c.id));
      if (!next) throw new Error("Все доступные столбцы уже выбраны.");
      rule[from].push(next.id);
      rule[arg].push(arg === "columns" ? -1 : (doc.columns.find((c) => !rule.keys.includes(c.id))?.id ?? 0));
    } else {
      rule[from].splice(+index, 1);
      rule[arg].splice(+index, 1);
    }
    update(true);
    return;
  }
  if (act === "toRecipe") return toRecipe();
  if (act === "newStep") return chooseOperation(el, true);
  if (act === "outputStep") {
    switchOp("output");
    return;
  }
  if (act === "editStep") {
    const r = loadStep(steps[i]);
    switchTab(pageFor(r.op));
    rule = r;
    adding = !!r.params.new && r.op !== "split";
    scope = "all";
    editingStep = i;
    invalidate();
    renderAll(true);
    return;
  }
  if (act === "stopStep") {
    switchTab("recipe");
    return;
  }
  if (act === "up" || act === "down" || act === "dropStep") {
    const [item] = steps.splice(i, 1);
    if (act !== "dropStep") steps.splice(i + (act === "up" ? -1 : 1), 0, item);
    update(true);
    return;
  }
  if (act === "saveSteps")
    return nameDialog("Сохранить рецепт", savedName || "Рецепт " + (library.recipes.length + 1), async (name) => {
      const write = async () => {
        savedName = name;
        library.recipes = library.recipes.filter((r) => r.name !== name);
        library.recipes.unshift({ name, steps: clone(steps) });
        await persist();
        renderControls();
      };
      if (library.recipes.some((r) => r.name === name))
        confirmDialog("Обновить рецепт?", "Предыдущие шаги будут заменены.", "Обновить", write);
      else await write();
    });
  if (act === "load") return libraryList("recipes");
  if (act === "saveRecipe") {
    const reply = await request(
      "saveRecipe",
      { recipe: { version: 1, name: savedName || "Рецепт", steps } },
      "Сохраняем рецепт…",
    );
    if (reply) notice("Рецепт сохранён", "success");
    return;
  }
  if (act === "loadRecipe") {
    const recipe = await request("loadRecipe", {}, "Открываем рецепт…");
    if (recipe) openRecipe(recipe);
    return;
  }
  if (act === "newRecipe")
    return confirmDialog("Создать новый рецепт?", "Текущий набор шагов будет очищен.", "Создать", () => {
      steps = [];
      savedName = "";
      update(true);
    });
  if (act === "batch") return runReport("batch");
}
