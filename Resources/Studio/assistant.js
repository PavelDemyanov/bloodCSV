"use strict";

// The helper recognizes local commands and returns an editable rule. It has
// no access to the filesystem, network or apply command.
function columnMatches(phrase) {
  const source = " " + fold(phrase).replace(/[«»"“”\[\]()]/gu, " ") + " ";
  const candidates = [];
  function consider(c, variant) {
    const target = fold(variant);
    if (!target) return;
    const escaped = target.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const re = new RegExp("(^|[^\\p{L}\\p{N}_])(" + escaped + ")(?=\\P{L}|$)", "iu");
    const hit = source.match(re);
    if (hit)
      candidates.push({
        id: c.id,
        start: hit.index + hit[1].length,
        end: hit.index + hit[0].length,
        size: target.length,
      });
  }
  for (const c of doc.columns) {
    if (c.title) {
      consider(c, c.title);
      const t = fold(c.title);
      if (/^[а-я]{3,}а$/u.test(t))
        for (const suffix of ["у", "е", "ы", "ой"]) consider(c, t.slice(0, -1) + suffix);
      if (/^[а-я]{3,}[бвгджзклмнпрстфхцчшщ]$/u.test(t))
        for (const suffix of ["а", "у", "е", "ом"]) consider(c, t + suffix);
      if (t === "количество") consider(c, "количества");
    }
    if (!c.title || new RegExp("(^|\\s|\\[)" + c.letter + "(?=\\s|$|\\]|[=<>])").test(phrase))
      consider(c, c.letter);
  }
  const picked = [];
  for (const c of candidates.sort((a, b) => b.size - a.size)) {
    const overlap = picked.find((item) => c.start < item.end && c.end > item.start);
    if (overlap) {
      if (c.start === overlap.start && c.end === overlap.end && c.id !== overlap.id)
        throw new Error("Название встречается дважды. Укажите букву нужного столбца.");
      continue;
    }
    picked.push(c);
  }
  return [...new Set(picked.sort((a, b) => a.start - b.start).map((x) => x.id))];
}
const unquote = (s) => s.trim().replace(/^[«"“']|[»"”']$/g, "");
function conditionFrom(phrase) {
  const expr = phrase.trim();
  const match = expr.match(
    /^(.+?)\s*(>=|<=|!=|≠|≥|≤|>|<|=|\s(?:не меньше|не больше|больше|меньше|равно|равен|равна|содержит|не содержит|не пуст\w*|пуст[а-я]*|заполнен[а-я]*)(?=\s|$))\s*(.*?)$/iu,
  );
  if (!match) throw new Error("Для условия используйте «где Столбец = значение».");
  const found = columnMatches(match[1]);
  if (found.length !== 1) throw new Error("Уточните столбец в условии «" + match[1] + "».");
  const op = fold(match[2]);
  const symbol =
    {
      ">=": "gte",
      "≥": "gte",
      "не меньше": "gte",
      "<=": "lte",
      "≤": "lte",
      "не больше": "lte",
      "<": "lt",
      меньше: "lt",
      ">": "gt",
      больше: "gt",
      "!=": "ne",
      "≠": "ne",
      содержит: "contains",
      "не содержит": "excludes",
    }[op] || (op.startsWith("пуст") ? "empty" : /заполнен|не пуст/.test(op) ? "full" : "eq");
  if (needsCondition(symbol) && !match[3]) throw new Error("Допишите значение для условия.");
  return { col: found[0], op: symbol, value: unquote(match[3]), sensitive: false };
}
function parseCommand(message) {
  const phrase = message.trim().replace(/−/g, "-").replace(/[.!]$/, "");
  const parts = phrase.split(/\s*,?\s+(?:где|если|при условии|когда)\s+/iu);
  if (!phrase || parts.length > 2) throw new Error("Напишите одно действие и его условия.");
  const raw = parts[0],
    cmd = fold(raw);
  const fields = columnMatches(raw.replace(/[«"“].*?[»"”]/g, ""));
  const value =
    raw.match(/[-+]?\d+(?:[.,]\d+)?(?=\s*%)/)?.[0] ||
    raw.match(/(?:\sна\s+|\s)([-+]?\d+(?:[.,]\d+)?)(?:\s|$)/i)?.[1];
  const quoted = Array.from(raw.matchAll(/[«"“]([^»"”]*)[»"”]/gu), (v) => v[1]);
  let op = "",
    params = {};
  if (/дублик|дубл|убер.*повтор/.test(cmd)) op = "dedup";
  else if (/(удал|убер).*пуст.*столб/.test(cmd)) op = "dropEmptyCols";
  else if (/(удал|убер).*пуст.*строк/.test(cmd)) op = "dropEmptyRows";
  else if (/удал.*строк/.test(cmd) && parts[1]) op = "removeRows";
  else if (/остав.*строк/.test(cmd) && parts[1]) op = "keepRows";
  else if (/(удал|убер|очист|почист|исправ).*пробел|обреж.*пробел/.test(cmd)) op = "clean";
  else if (/регист|заглавн|прописн|строчн/.test(cmd))
    op = /нижн|строчн/.test(cmd) ? "lower" : /кажд.*слов/.test(cmd) ? "title" : "upper";
  else if (/(удал|убер|очист).*html/.test(cmd)) op = "html";
  else if (/домен/.test(cmd)) op = "domain";
  else if (/заполн|интерпол/.test(cmd)) {
    if (/предыдущ|сверху/.test(cmd)) op = "forward";
    else if (/следующ|снизу/.test(cmd)) op = "backward";
    else if (/интерпол|между/.test(cmd)) op = "interpolate";
    else {
      op = "fill";
      params.value = quoted.at(-1) ?? value ?? raw.split(/\s+на\s+/iu)[1];
      if (!params.value) throw new Error("Укажите значение в кавычках.");
    }
  } else if (/(сдвин|смест)/.test(cmd) && value) {
    op = "shift";
    let factor = /миллисек|\sмс/.test(cmd)
      ? 0.001
      : /минут/.test(cmd)
        ? 60
        : /час/.test(cmd)
          ? 3600
          : /дн|сут/.test(cmd)
            ? 86400
            : 1;
    params.value = String(Number(value.replace(",", ".")) * factor * (/назад/.test(cmd) ? -1 : 1));
  } else if (/уменьш|увелич|подним|повыс|сниз|прибав|вычти|добав|умнож|раздели/.test(cmd) && value) {
    const negative = /уменьш|сниз|вычти/.test(cmd);
    op = /%|процент/.test(cmd)
      ? "percent"
      : /умнож/.test(cmd)
        ? "multiply"
        : /раздели/.test(cmd)
          ? "divide"
          : negative
            ? "subtract"
            : "add";
    params.value = op === "percent" && negative && !value.startsWith("-") ? "-" + value.replace("+", "") : value;
  } else if (/округл/.test(cmd)) {
    op = "round";
    params.precision = raw.match(/до\s+(\d+)/iu)?.[1] || "0";
  } else if (/в км\/ч|в м\/с/.test(cmd)) {
    op = "unit";
    params.style = /в км\/ч/.test(cmd) ? "ms-kmh" : "kmh-ms";
  } else if (/замен/.test(cmd) && quoted.length === 2) {
    op = "substitute";
    params.value = quoted[0];
    params.extra = quoted[1];
  } else if (/(проверь|найди|покажи).*(пропуск|пуст|дат|нечисл|ошиб)/.test(cmd)) {
    op = "validate";
    params.style = /пропуск|пуст/.test(cmd)
      ? "empty"
      : /дат/.test(cmd)
        ? "date"
        : /числ/.test(cmd)
          ? "number"
          : "structure";
  } else if (/скачк|выброс/.test(cmd)) {
    op = "spikes";
    if (value) params.value = value;
  } else if (/график/.test(cmd)) op = "chart";
  else if (/покажи|найди|отбер|отфильтр/.test(cmd) && parts[1]) op = "filter";
  else if (/маршрут|карт[ау]/.test(cmd)) op = "map";
  else if (/номер|нумер/.test(cmd)) op = "sequence";
  if (!op) throw new Error("Не удалось подобрать действие. Выберите пример и уточните столбец или число.");
  const where = parts[1] || "";
  const any = /\sили\s/iu.test(where);
  if (any && /\sи\s/iu.test(where)) throw new Error("В одной команде используйте либо «и», либо «или».");
  const filters = where ? where.split(/\s+(?:и|или)\s+/iu).map(conditionFrom) : [];
  if (
    !fields.length &&
    !noCol.includes(op) &&
    !["map", "sequence", "chart"].includes(op) &&
    !/выбран|текущ|выделен/.test(cmd)
  )
    throw new Error("Укажите точное имя столбца, его букву или напишите «в выбранном столбце».");
  if (op === "dedup" && !fields.length && !/выбран|текущ/.test(cmd)) throw new Error("Укажите ключи после «по».");
  if (op === "dedup" && /последн/.test(cmd)) params.style = "last";
  if (/округл/.test(cmd) && op !== "round") params.precision = cmd.match(/до\s+(\d+)\s+знак/)?.[1] || "0";
  return {
    op,
    fields,
    params,
    conditions: filters,
    any,
    scope: /выделен/.test(cmd) ? "selection" : /видим/.test(cmd) && doc.filtered ? "visible" : scope,
  };
}
function commandDialog() {
  const c =
    doc.columns.find((c) => c.id === doc.selection.col && c.type === "number") ||
    doc.columns.find((c) => c.type === "number");
  const t = doc.columns.find((c) => c.type === "text") || doc.columns[0];
  const field = c?.letter || t.letter;
  const samples = [
    c ? `Увеличь ${field} на 10%, где ${field} > 0` : `Замени «СПб» на «Санкт-Петербург» в ${field}`,
    `Убери лишние пробелы в ${t.letter}`,
    `Найди дубликаты по ${doc.columns[0].letter}`,
    `Найди пустые ячейки в ${field}`,
    c ? `Построй график ${field}` : `Заполни пустые в ${field} значением «нет»`,
  ];
  popup(
    null,
    `<div class="content">
    <div class="spread"><div class="row">${icon("spark")}<h2>Помощник</h2></div>${mini("close", "close", "Закрыть")}</div>
    <p class="note">Опишите одно действие. Команда разбирается локально. Перед применением вы сможете проверить и изменить параметры.</p>
    <textarea id="command" rows="3" placeholder="${esc(samples[0])}" spellcheck="false"></textarea>
    <div class="alert" id="cmdError" hidden></div>
    <h3>Примеры для этой таблицы</h3>
    <div class="stack">${samples.map((s, i) => btn("sample:" + i, s, "", "cmdexample")).join("")}</div>
    <div class="spread"><small>⌘↩ &nbsp; Подготовить действие</small>${btn("parse", "Подготовить", "spark", "primary")}</div>
    </div>`,
    462,
    640,
  );
  const box = $("#command");
  box.focus();
  function parse() {
    try {
      const data = parseCommand(box.value);
      dismissPop();
      switchOp(data.op);
      scope = data.scope;
      if (data.fields.length) {
        if (data.op === "dedup") rule.keys = data.fields;
        else if (data.op !== "map" && !noCol.includes(data.op))
          rule.columns = oneCol.includes(data.op)
            ? data.fields.slice(0, 1)
            : data.fields.slice(0, data.op === "chart" ? 6 : 4096);
      }
      Object.assign(rule.params, data.params);
      rule.conditions = data.conditions;
      rule.any = data.any;
      invalidate();
      renderAll(true);
      notice("Проверьте параметры · " + ops[rule.op].label);
    } catch (error) {
      const label = $("#cmdError");
      if (!label) throw error;
      label.hidden = false;
      label.textContent = error.message;
    }
  }
  popClick = (el) => {
    const [act, i] = splitAction(el);
    if (act === "sample") {
      box.value = samples[+i];
      box.focus();
      $("#cmdError").hidden = true;
    }
    if (act === "parse") parse();
    if (act === "close") dismissPop();
  };
  popKey = (e) => {
    if (e.metaKey && e.key === "Enter") {
      e.preventDefault();
      parse();
    }
  };
}
