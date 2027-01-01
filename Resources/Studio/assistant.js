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
        throw new Error(uiText("Название встречается дважды. Укажите букву нужного столбца."));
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
    /^(.+?)\s*(>=|<=|!=|≠|≥|≤|>|<|=|\s(?:не меньше|не больше|больше|меньше|равно|равен|равна|содержит|не содержит|не пуст\w*|пуст[а-я]*|заполнен[а-я]*|at least|at most|greater than|more than|less than|equals?|is not empty|is empty|is blank|does not contain|contains|is not|is)(?=\s|$))\s*(.*?)$/iu,
  );
  if (!match) throw new Error(uiText("Для условия используйте «где Столбец = значение»."));
  const found = columnMatches(match[1]);
  if (found.length !== 1) throw new Error(uiText("Уточните столбец в условии «") + match[1] + uiText("»."));
  const op = fold(match[2]);
  const symbol =
    {
      "at least": "gte",
      "at most": "lte",
      "greater than": "gt",
      "more than": "gt",
      "less than": "lt",
      "is not": "ne",
      contains: "contains",
      "does not contain": "excludes",
      "is not empty": "full",
      "is empty": "empty",
      "is blank": "empty",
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
  if (needsCondition(symbol) && !match[3]) throw new Error(uiText("Допишите значение для условия."));
  return { col: found[0], op: symbol, value: unquote(match[3]), sensitive: false };
}
// An English or Russian conjunction inside a quoted value is data.
function splitClause(s, separators) {
  const starts = [];
  let end = 0;
  for (const token of s.matchAll(separators)) {
    if (/^[«"“]/u.test(token[0])) continue;
    starts.push(s.slice(end, token.index));
    end = token.index + token[0].length;
  }
  starts.push(s.slice(end));
  return starts;
}
function parseCommand(message) {
  const phrase = message.trim().replace(/−/g, "-").replace(/[.!]$/, "");
  const parts = splitClause(phrase, /[«"“][^»"”]*[»"”]|\s*,?\s+(?:где|если|при условии|когда|where|when|if)\s+/giu);
  if (!phrase || parts.length > 2) throw new Error(uiText("Напишите одно действие и его условия."));
  const raw = parts[0],
    action = raw.replace(/[«"“].*?[»"”]/g, ""),
    cmd = fold(action);
  const fields = columnMatches(action);
  const value =
    action.match(/[-+]?\d+(?:[.,]\d+)?(?=\s*%)/)?.[0] ||
    action.match(/(?:\sна\s+|\s)([-+]?\d+(?:[.,]\d+)?)(?:\s|$)/i)?.[1];
  const quoted = Array.from(raw.matchAll(/[«"“]([^»"”]*)[»"”]/gu), (v) => v[1]);
  let op = "",
    params = {};
  if (/\b(dedup(?:licate)?|duplicates?)\b|дублик|дубл|убер.*повтор/.test(cmd)) op = "dedup";
  else if (/(удал|убер).*пуст.*столб|(delete|remove|drop).*(blank|empty).*columns/.test(cmd)) op = "dropEmptyCols";
  else if (/(удал|убер).*пуст.*строк|(delete|remove|drop).*(blank|empty).*rows/.test(cmd)) op = "dropEmptyRows";
  else if (/удал.*строк|(delete|remove|drop).*rows/.test(cmd) && parts[1]) op = "removeRows";
  else if (/остав.*строк|keep.*rows/.test(cmd) && parts[1]) op = "keepRows";
  else if (/(удал|убер|очист|почист|исправ).*пробел|обреж.*пробел|(clean|remove|trim|strip).*spaces|trim.*whitespace/.test(cmd)) op = "clean";
  else if (/регист|заглавн|прописн|строчн|(upper|lower|title) ?case/.test(cmd))
    op = /нижн|строчн|lower/.test(cmd) ? "lower" : /кажд.*слов|title/.test(cmd) ? "title" : "upper";
  else if (/(удал|убер|очист|remove|strip).*html/.test(cmd)) op = "html";
  else if (/домен|domain/.test(cmd)) op = "domain";
  else if (/заполн|интерпол|fill|interpolat/.test(cmd)) {
    if (/предыдущ|сверху|previous|forward|from above/.test(cmd)) op = "forward";
    else if (/следующ|снизу|next|backward|from below/.test(cmd)) op = "backward";
    else if (/интерпол|между|interpolat|between/.test(cmd)) op = "interpolate";
    else {
      op = "fill";
      params.value = quoted.at(-1) ?? value ?? raw.split(/\s+на\s+/iu)[1];
      if (!params.value) throw new Error(uiText("Укажите значение в кавычках."));
    }
  } else if (/(сдвин|смест|shift)/.test(cmd) && value) {
    op = "shift";
    let factor = /миллисек|\sмс|millisecond|\sms\b/.test(cmd)
      ? 0.001
      : /минут|minute/.test(cmd)
        ? 60
        : /час|hour/.test(cmd)
          ? 3600
          : /дн|сут|day/.test(cmd)
            ? 86400
            : 1;
    params.value = String(Number(value.replace(",", ".")) * factor * (/назад|back/.test(cmd) ? -1 : 1));
  } else if (/уменьш|увелич|подним|повыс|сниз|прибав|вычти|добав|умнож|раздели|increase|raise|decrease|reduce|lower by|add|subtract|multiply|divide/.test(cmd) && value) {
    const negative = /уменьш|сниз|вычти|decrease|reduce|subtract|lower by/.test(cmd);
    op = /%|процент|percent/.test(cmd)
      ? "percent"
      : /умнож|multiply/.test(cmd)
        ? "multiply"
        : /раздели|divide/.test(cmd)
          ? "divide"
          : negative
            ? "subtract"
            : "add";
    params.value = op === "percent" && negative && !value.startsWith("-") ? "-" + value.replace("+", "") : value;
  } else if (/округл|\bround\b/.test(cmd)) {
    op = "round";
    params.precision = raw.match(/(?:до|to)\s+(\d+)/iu)?.[1] || "0";
  } else if (/в км\/ч|в м\/с|to (km\/h|m\/s)/.test(cmd)) {
    op = "unit";
    params.style = /в км\/ч|to km\/h/.test(cmd) ? "ms-kmh" : "kmh-ms";
  } else if (/замен|replace/.test(cmd) && quoted.length === 2) {
    op = "substitute";
    params.value = quoted[0];
    params.extra = quoted[1];
  } else if (/(проверь|найди|покажи|find|show|check|validate).*(пропуск|пуст|дат|нечисл|ошиб|empty|missing|blank|invalid date|non-?numeric|error)/.test(cmd)) {
    op = "validate";
    params.style = /пропуск|пуст|empty|missing|blank/.test(cmd)
      ? "empty"
      : /дат|invalid date/.test(cmd)
        ? "date"
        : /числ|numeric/.test(cmd)
          ? "number"
          : "structure";
  } else if (/скачк|выброс|spikes?|outliers?/.test(cmd)) {
    op = "spikes";
    if (value) params.value = value;
  } else if (/график|chart|plot|graph/.test(cmd)) op = "chart";
  else if (/покажи|найди|отбер|отфильтр|show|find|filter/.test(cmd) && parts[1]) op = "filter";
  else if (/маршрут|карт[ау]|map|route/.test(cmd)) op = "map";
  else if (/номер|нумер|number rows|sequence/.test(cmd)) op = "sequence";
  if (!op) throw new Error(uiText("Не удалось подобрать действие. Выберите пример и уточните столбец или число."));
  const where = parts[1] || "";
  const either = splitClause(where, /[«"“][^»"”]*[»"”]|\s+(?:или|or)\s+/giu);
  const both = splitClause(where, /[«"“][^»"”]*[»"”]|\s+(?:и|and)\s+/giu);
  const any = either.length > 1;
  if (any && both.length > 1) throw new Error(uiText("В одной команде используйте либо «и», либо «или»."));
  const filters = where ? (any ? either : both).map(conditionFrom) : [];
  if (
    !fields.length &&
    !noCol.includes(op) &&
    !["map", "sequence", "chart"].includes(op) &&
    !/выбран|текущ|выделен|selected|current|selection/.test(cmd)
  )
    throw new Error(uiText("Укажите точное имя столбца, его букву или напишите «в выбранном столбце»."));
  if (op === "dedup" && !fields.length && !/выбран|текущ|selected|current/.test(cmd)) throw new Error(uiText("Укажите ключи после «по»."));
  if (op === "dedup" && /последн|last/.test(cmd)) params.style = "last";
  if (/округл|\bround\b/.test(cmd) && op !== "round") params.precision = cmd.match(/(?:до|to)\s+(\d+)\s+(?:знак|decimal|place)/)?.[1] || "0";
  return {
    op,
    fields,
    params,
    conditions: filters,
    any,
    scope: /выделен|selection/.test(cmd) ? "selection" : /видим|visible/.test(cmd) && doc.filtered ? "visible" : scope,
  };
}
function commandDialog() {
  const c =
    doc.columns.find((c) => c.id === doc.selection.col && c.type === "number") ||
    doc.columns.find((c) => c.type === "number");
  const t = doc.columns.find((c) => c.type === "text") || doc.columns[0];
  const field = c?.letter || t.letter;
  const samples = [
    c ? `${uiText("Увеличь")} ${field} ${uiText("на 10%, где")} ${field} > 0` : `${uiText("Замени «СПб» на «Санкт-Петербург» в")} ${field}`,
    `${uiText("Убери лишние пробелы в")} ${t.letter}`,
    `${uiText("Найди дубликаты по")} ${doc.columns[0].letter}`,
    `${uiText("Найди пустые ячейки в")} ${field}`,
    `${uiText("Заполни пустые в")} ${field} ${uiText("значением «")}${c ? "0" : uiText("нет")}${uiText("»")}`,
  ];
  popup(
    null,
    `<div class="content">
    <div class="spread"><div class="row">${icon("spark")}<h2>${uiText("Помощник")}</h2></div>${mini("close", "close", uiText("Закрыть"))}</div>
    <p class="note">${uiText("Опишите одно действие. Команда разбирается локально. Перед применением вы сможете проверить и изменить параметры.")}</p>
    <textarea id="command" rows="3" placeholder="${esc(samples[0])}" spellcheck="false"></textarea>
    <div class="alert" id="cmdError" hidden></div>
    <h3>${uiText("Примеры для этой таблицы")}</h3>
    <div class="stack">${samples.map((s, i) => btn("sample:" + i, s, "", "cmdexample")).join("")}</div>
    <div class="spread"><small>${uiText("⌘↩ &nbsp; Подготовить действие")}</small>${btn("parse", uiText("Подготовить"), "spark", "primary")}</div>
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
      notice(uiText("Проверьте параметры · ") + ops[rule.op].label);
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
