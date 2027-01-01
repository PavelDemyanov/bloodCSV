"use strict";

const svgPaths = {
  grid: "M5 4h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V6q0-2 2-2ZM3 9h18M3 14h18M9 9v11M15 9v11",
  edit: "m4 20 1-5L17 3q1-1 2 0l2 2q1 1 0 2L9 19ZM14 6l4 4M14 20h7",
  files: "M9 3h7l4 4v11H9ZM15 3v5h5M6 7H4v14h12v-1",
  chart: "M3 3v18h18M6 15l4-6 4 3 6-8",
  recipe: "M5 5h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V7q0-2 2-2ZM7 3v4m10-4v4M7 11h10M7 16h6",
  spark: "m10 3 2.3 6.7L19 12l-6.7 2.3L10 21l-2.3-6.7L1 12l6.7-2.3ZM19 2v6m-3-3h6m-2 11v5m-2.5-2.5h5",
  plus: "M12 5v14M5 12h14",
  close: "m6 6 12 12M6 18 18 6",
  check: "m5 12 5 5L20 6",
  down: "m6 9 6 6 6-6",
  up: "m6 15 6-6 6 6",
  left: "m15 6-6 6 6 6",
  right: "m9 6 6 6-6 6",
  first: "m16 6-6 6 6 6M6 6v12",
  last: "m8 6 6 6-6 6M18 6v12",
  arrow: "M4 12h16m-6-6 6 6-6 6",
  filter: "M3 6h18M6 12h12m-9 6h6",
  text: "M4 7V4h16v3M12 4v16m-4 0h8",
  swap: "M4 8h16l-4-4M20 16H4l4 4",
  percent: "M5 19 19 5M9 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0M20 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0",
  math: "M4 7h6M7 4v6m7-3h6M5 15l5 5m0-5-5 5m9-5h6m-6 4h6",
  date: "M3 6h18v15H3ZM7 3v5m10-5v5M3 11h18M7 15h2m4 0h2",
  magic: "M4 20 16 8l-3-3L1 17ZM10 8l3 3M5 2v4M3 4h4m12 7v7m-3.5-3.5h7M19 2v4m-2-2h4",
  align: "M4 5h16M4 10h10M4 15h15M4 20h8",
  stack: "m3 8 9-5 9 5-9 5ZM3 13l9 5 9-5M3 17l9 5 9-5",
  bin: "M4 6h16M9 6V3h6v3m-9 0 1 15h10l1-15m-8 4v7m4-7v7",
  audit: "M11 3a8 8 0 1 1-1 0ZM16 16l5 5M7 11l2 2 5-5",
  export: "M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5",
  folder: "M3 7V5h7l2 2h9v13H3ZM3 10h18",
  save: "M3 3h14l4 4v14H3ZM8 3v6h8V3M7 21v-8h10v8",
  clock: "M12 3a9 9 0 1 0 .1 0ZM12 7v5l4 2",
  location: "M12 22S4 14 4 9a8 8 0 1 1 16 0c0 5-8 13-8 13ZM15 9a3 3 0 1 1-6 0 3 3 0 0 1 6 0",
  more: "M5 12h.2M12 12h.2M19 12h.2",
  reset: "M4 10a8 8 0 1 1 2 8M4 4v6h6",
  minus: "M5 12h14",
  fit: "M3 9V3h6m6 0h6v6m0 6v6h-6m-6 0H3v-6",
  warning: "M12 3 2 20h20ZM12 9v5m0 3v.2",
  split: "M5 5h14v14H5ZM12 2v20",
  back: "M4 12h16M4 12l6-6m-6 6 6 6",
  list: "M4 6h1m4 0h11M4 12h1m4 0h11M4 18h1m4 0h11",
  eye: "M2 12Q12 -3 22 12 12 27 2 12ZM15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0",
  undo: "M4 5v6h6M4 11q3-5 8-5a8 8 0 1 1-5 14",
  play: "M7 4v16l13-8Z",
};
const icon = (name) =>
  `<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${name === "more" ? 3.5 : 1.75}" stroke-linecap="round" stroke-linejoin="round"><path d="${svgPaths[name] || svgPaths.grid}"/></svg>`;
const opGroups = [
  [
    uiText("Основные"),
    [
      [
        "clean",
        "Убрать лишние пробелы",
        "magic",
        uiText("Удаляет невидимые символы, пробелы по краям и заменяет серии пробелов одним."),
      ],
      [
        "set",
        "Задать одно значение",
        "edit",
        uiText("Одинаковое значение для всех выбранных ячеек. Пустое поле очистит их."),
      ],
      [
        "substitute",
        "Найти и заменить",
        "swap",
        uiText("По тексту или регулярному выражению. Для групп используйте $1, $2."),
      ],
      [
        "filter",
        "Отобрать строки",
        "filter",
        uiText("Задайте условия, чтобы показать или экспортировать подходящие строки."),
      ],
      ["fill", "Заполнить пустые ячейки", "grid", uiText("Оставляет заполненные ячейки без изменений.")],
      ["dict", "Заменить по словарю", "list", uiText("Каждое исходное значение заменяется только один раз.")],
      [
        "example",
        "Изменить по примеру",
        "spark",
        uiText("Покажите два или больше примеров. Редактор найдёт общее правило и отметит исключения."),
      ],
    ],
  ],
  [
    uiText("Числа"),
    [
      [
        "percent",
        "Изменить на процент",
        "percent",
        uiText("Положительный процент увеличивает числа, отрицательный уменьшает."),
      ],
      ["add", "Прибавить", "plus"],
      ["subtract", "Вычесть", "minus"],
      ["multiply", "Умножить", "math"],
      ["divide", "Разделить", "math"],
      ["round", "Округлить", "math"],
      [
        "decimal",
        "Числовой формат",
        "math",
        uiText("Ведущие нули сохранятся. Для тысяч выберите разделитель дробной части."),
      ],
      ["unit", "Перевести единицы", "swap"],
      [
        "formula",
        "Вычислить по формуле",
        "math",
        uiText("Используйте буквы или заголовки в скобках. Доступны + − * / % ^, abs, round, min, max и sqrt."),
      ],
    ],
  ],
  [
    uiText("Текст"),
    [
      ["trim", "Обрезать пробелы по краям", "align"],
      ["upper", "ВЕРХНИЙ РЕГИСТР", "text"],
      ["lower", "нижний регистр", "text"],
      ["title", "С Заглавных Букв", "text"],
      ["capitalize", "С заглавной буквы", "text"],
      ["html", "Убрать HTML-теги", "text"],
      [
        "phone",
        "Привести телефоны к +7…",
        "text",
        uiText("Код страны задаётся без плюса. Для России распознаются номера через 8 и десятизначные."),
      ],
      ["prefix", "Добавить начало или конец", "align"],
      ["domain", "Извлечь домен e-mail", "text"],
      [
        "between",
        "Извлечь фрагмент",
        "text",
        uiText("Оставьте одну границу пустой, чтобы взять всё до или после другой."),
      ],
      [
        "split",
        "Разделить на столбцы",
        "split",
        uiText("Исходный текст сохранится. Каждая часть попадёт в новый столбец."),
      ],
      [
        "template",
        "Соединить по шаблону",
        "stack",
        uiText("Укажите названия в фигурных скобках. Например, {Фамилия} {Имя} или {#A} — {#B}."),
      ],
    ],
  ],
  [
    uiText("Даты и ряды данных"),
    [
      ["date", "Изменить формат даты", "date"],
      ["shift", "Сдвинуть время", "clock", uiText("Задайте смещение в секундах. Знак минус сдвигает время назад.")],
      ["forward", "Заполнить предыдущим", "down"],
      ["backward", "Заполнить следующим", "up"],
      ["interpolate", "Заполнить между точками", "chart", uiText("Линейная интерполяция по номеру строки или времени.")],
      [
        "spikes",
        "Найти скачки",
        "chart",
        uiText("Отмечает локальные максимумы и минимумы, отличающиеся от обоих соседей на заданный порог."),
      ],
    ],
  ],
  [
    uiText("Структура и проверка"),
    [
      [
        "dedup",
        "Убрать дубликаты",
        "stack",
        uiText("Совпасть должны все ключевые поля. Выберите строку, которую следует оставить."),
      ],
      [
        "validate",
        "Проверить данные",
        "audit",
        uiText("Проблемные строки можно открыть в таблице или сохранить отдельно."),
      ],
      ["sequence", "Пронумеровать строки", "list"],
      ["uuid", "Создать уникальные ID", "grid", uiText("Каждой подходящей строке присваивается случайный UUID.")],
      [
        "dropEmptyRows",
        "Удалить пустые строки",
        "bin",
        uiText("Проверяются все поля строки, включая скрытые от просмотра."),
      ],
      ["dropEmptyCols", "Удалить пустые столбцы", "bin", uiText("Проверяется вся таблица, включая скрытые строки.")],
      ["dropColumns", "Удалить столбцы", "bin"],
      ["removeRows", "Удалить по условию", "bin"],
      [
        "keepRows",
        "Оставить по условию",
        "filter",
        uiText("В выбранной области будут удалены строки, которые не подходят под условия."),
      ],
    ],
  ],
];
const specialOps = [
  [
    "compare",
    "Сравнить и обновить",
    "swap",
    uiText("Сопоставьте ключи и выберите, какие поля переносить из второй таблицы."),
  ],
  [
    "sync",
    "Совместить по времени",
    "clock",
    uiText("Ближайшая запись второго журнала в пределах допуска. Можно также указать ключ группы."),
  ],
  [
    "merge",
    "Объединить файлы",
    "stack",
    uiText("Допишите строки из нескольких файлов к текущей таблице. Поля будут сопоставлены по заголовкам, а если их нет, по позиции."),
  ],
  [
    "splitFiles",
    "Разделить на файлы",
    "split",
    uiText("Выберите размер части или столбец группировки. Каждая часть сохранит заголовок."),
  ],
  ["chart", "График", "chart"],
  ["map", "Маршрут", "location"],
  ["recipe", "Рецепты", "recipe"],
  ["output", "Формат сохранения", "export", uiText("Настройте кодировку и разделитель для результата рецепта.")],
];
// Keep the source key for the native Undo menu across language changes.
const operation = ([id, labelKey, glyph, hint]) => ({ id, labelKey, label: uiText(labelKey), glyph, hint });
const operations = opGroups.flatMap(([group, items]) =>
  items.map((entry) => ({ ...operation(entry), group })),
);
const ops = Object.fromEntries(
  [...operations, ...specialOps.map(operation)].map((o) => [
    o.id,
    o,
  ]),
);
const tabs = [
  ["edit", uiText("Правка"), "edit"],
  ["files", uiText("Файлы"), "files"],
  ["chart", uiText("Графики"), "chart"],
  ["recipe", uiText("Рецепты"), "recipe"],
];
const conditions = [
  ["contains", uiText("Содержит")],
  ["excludes", uiText("Не содержит")],
  ["eq", uiText("Точно равно")],
  ["ne", uiText("Не равно")],
  ["starts", uiText("Начинается с")],
  ["ends", uiText("Заканчивается на")],
  ["empty", uiText("Пусто")],
  ["full", uiText("Заполнено")],
  ["gt", uiText("> Больше")],
  ["gte", uiText("≥ Не меньше")],
  ["lt", uiText("< Меньше")],
  ["lte", uiText("≤ Не больше")],
  ["numeric", uiText("= Число")],
  ["number", uiText("Это число")],
  ["badNumber", uiText("Не число")],
  ["date", uiText("Это дата")],
  ["badDate", uiText("Ошибка даты")],
  ["before", uiText("Раньше")],
  ["after", uiText("Позже")],
  ["regex", uiText("По шаблону RegExp")],
  ["notRegex", uiText("Вне RegExp")],
];
const units = [
  ["ms-kmh", uiText("м/с → км/ч")],
  ["kmh-ms", uiText("км/ч → м/с")],
  ["mph-kmh", uiText("мили/ч → км/ч")],
  ["kmh-mph", uiText("км/ч → мили/ч")],
  ["km-mi", uiText("км → мили")],
  ["mi-km", uiText("мили → км")],
  ["m-km", uiText("м → км")],
  ["km-m", uiText("км → м")],
  ["ft-m", uiText("футы → м")],
  ["m-ft", uiText("м → футы")],
  ["g-kg", uiText("г → кг")],
  ["kg-g", uiText("кг → г")],
  ["ms-s", uiText("мс → с")],
  ["s-ms", uiText("с → мс")],
  ["s-min", uiText("с → мин")],
  ["min-s", uiText("мин → с")],
  ["c-f", "°C → °F"],
  ["f-c", "°F → °C"],
];
const kinds = {
  change: uiText("Изменения"),
  error: uiText("Проверить"),
  remove: uiText("Удалить"),
  keep: uiText("Оставить"),
  missing: uiText("Нет во втором"),
  extra: uiText("Новые"),
  conflict: uiText("Конфликты"),
  same: uiText("Совпали"),
  column: uiText("Столбцы"),
};
const mathOps = ["percent", "add", "subtract", "multiply", "divide", "round", "formula", "unit"];
const oneCol = ["interpolate", "spikes", "split", "example", "dict", "domain", "between"];
const noCol = ["filter", "dropEmptyCols", "dropEmptyRows", "keepRows", "removeRows", "output", "dedup"];
const computed = ["template", "formula", "sequence", "uuid"];
const canAdd = [
  ...computed,
  ...mathOps,
  "interpolate",
  "spikes",
  "between",
  "domain",
  "shift",
  "date",
  "prefix",
  "upper",
  "lower",
  "title",
  "capitalize",
  "html",
  "example",
  "phone",
  "clean",
  "trim",
  "decimal",
  "substitute",
  "dict",
  "fill",
];
const documents = ["compare", "sync", "merge", "splitFiles"];
const isReport = (op) => ["filter", "validate"].includes(op);
const isWhole = (op) => ["merge", "splitFiles", "dropEmptyCols", "dropColumns", "output", "recipe"].includes(op);
const isDestructive = (op) =>
  ["dropEmptyCols", "dropEmptyRows", "dropColumns", "removeRows", "keepRows", "dedup"].includes(op);
