"use strict";

let plotting = null,
  mapData = null;
const clamp = (v, lo, hi) => Math.max(lo, Math.min(v, hi));
const chartColors = () =>
  matchMedia("(prefers-color-scheme: dark)").matches
    ? ["#65afff", "#42d7ad", "#ffb65c", "#c9a1ff", "#ff7b96", "#6bdceb"]
    : ["#1265db", "#008467", "#c96300", "#884ad8", "#ce335d", "#078ca8"];
const theme = (k) =>
  getComputedStyle(document.documentElement)
    .getPropertyValue("--" + k)
    .trim();
const nice = (v) => {
  const power = Math.pow(10, Math.floor(Math.log10(v || 1)));
  const f = v / power;
  return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10) * power;
};
function num(v, d = 4) {
  const n = Number(v);
  return (n && Math.abs(n) < 0.0001) || Math.abs(n) > 1e8
    ? n.toExponential(3)
    : n.toLocaleString(uiLocale, { maximumFractionDigits: d });
}
function labelX(x, time, span, detail = false) {
  if (!time) return num(x, 5);
  const d = new Date(x * 1000);
  if (!Number.isFinite(d.getTime())) return "";
  return d.toLocaleString(uiLocale, {
    timeZone: "UTC",
    ...((detail && x > 86400) || span >= 86400
      ? { day: "2-digit", month: "2-digit", year: detail ? "numeric" : undefined }
      : {}),
    ...(span < 31 * 86400 || detail
      ? {
          hour: "2-digit",
          minute: "2-digit",
          second: span < 7200 || detail ? "2-digit" : undefined,
          fractionalSecondDigits: span < 30 || detail ? 3 : undefined,
        }
      : {}),
  });
}
function resetPlot() {
  if (!plotting) return;
  plotting.observer?.disconnect();
  if (plotting.animation) cancelAnimationFrame(plotting.animation);
  plotting = null;
}
function renderPlot() {
  const data = latest,
    gps = data.type === "map";
  const graphs = data.graphs,
    good = graphs.filter((g) => g.valid);
  const workspace = $("#view");
  if (!good.length) {
    workspace.innerHTML = emptyBox(
      gps ? "location" : "chart",
      uiText("Нет подходящих точек"),
      gps
        ? uiText("Проверьте широту и долготу в десятичных градусах. Пустые и нулевые пары пропускаются.")
        : uiText("Выберите числовой столбец и проверьте горизонтальную ось."),
    );
    return;
  }
  const colors = chartColors();
  const axis = rule.keys[0] === -1 ? uiText("Номер строки") : colTitle(rule.keys[0]);
  const legend = gps
    ? ""
    : `<div class="legend">${graphs.map((g, i) => `<button data-act="legend:${i}" aria-pressed="true" ${g.valid ? "" : "disabled"} title="${esc(colTitle(g.column))} · ${fmt(g.valid)} ${uiText("точек, пропусков")} ${fmt(g.bad)}"><i class="dot" style="--line-color:${colors[i]}"></i><span class="ellipsis">${esc(colTitle(g.column))}</span></button>`).join("")}</div>`;
  const first = good[0];
  const info = gps
    ? `${fmt(first.valid)} ${uiText("координат · пропущено")} ${fmt(first.bad)}`
    : `${axis} · ${fmt(data.matched)} ${uiText("строк")}${rule.params.normalize ? uiText(" · шкала 0–100%") : ""}`;
  const stats =
    !gps && graphs.length === 1
      ? `<div class="stats">
      <div><small>${uiText("Минимум")}</small><strong class="ellipsis">${num(first.y0)}</strong></div>
      <div><small>${uiText("Максимум")}</small><strong class="ellipsis">${num(first.y1)}</strong></div>
      <div><small>${uiText("Измерений")}</small><strong>${fmt(first.valid)}</strong></div>
      <div><small>${uiText("Пропущено")}</small><strong>${fmt(first.bad)}</strong></div>
    </div>`
      : "";
  workspace.innerHTML = `<div class="plotHeader">
    <div class="titleInfo"><h1 class="ellipsis">${gps ? uiText("Маршрут") : graphs.length === 1 ? esc(colTitle(first.column)) : uiText("Динамика показателей")}</h1>
    <small class="ellipsis">${esc(info)}</small></div>
    <div class="row gap0">${mini("zoom:out", "minus", uiText("Отдалить"))}${mini("zoom:in", "plus", uiText("Приблизить"))}${mini("zoom:fit", "fit", uiText("Показать весь диапазон"))}</div></div>
    ${legend}
    <div class="plotFrame ${gps ? "map" : ""}"><canvas tabindex="0" role="img" aria-label="${esc(info)}"></canvas><div class="plotTip" hidden></div>
    ${gps ? `<div class="mapSource">${uiText("Natural Earth · 1:50m · офлайн")}</div>` : ""}</div>
    <div class="plotFoot"></div>${stats}`;
  const plot = (plotting = {
    gps,
    graphs,
    colors,
    canvas: $("canvas"),
    tip: $(".plotTip"),
    selection: null,
    pinned: null,
    hover: null,
    drag: null,
    hidden: new Set(),
    zoom: 1,
    x0: Math.min(...good.map((g) => g.x0)),
    x1: Math.max(...good.map((g) => g.x1)),
    time: good.some((g) => g.time),
    animation: 0,
  });
  if (plot.x0 === plot.x1) {
    plot.x0 -= 0.5;
    plot.x1 += 0.5;
  }
  plot.home = [plot.x0, plot.x1];
  plot.observer = new ResizeObserver(() => drawPlot(plot));
  plot.observer.observe(plot.canvas);
  plot.canvas.onpointermove = (e) => pointerMove(plot, e);
  plot.canvas.onpointerdown = (e) => {
    if (e.button !== 0) return;
    const pos = position(plot, e);
    plot.drag = { ...pos, x1: pos.x, y1: pos.y, center: plot.center?.slice(), candidate: plot.hover };
    plot.canvas.setPointerCapture(e.pointerId);
    plot.tip.hidden = true;
  };
  plot.canvas.onpointerup = (e) => pointerUp(plot, e);
  plot.canvas.onlostpointercapture = () => {
    plot.drag = null;
  };
  plot.canvas.onpointerleave = () => {
    plot.hover = null;
    plot.tip.hidden = true;
    if (!plot.drag) queueDraw(plot);
  };
  plot.canvas.ondblclick = guard(() => {
    if (plot.pinned) return jumpPlot(plot.pinned);
  });
  plot.canvas.onwheel = (e) => {
    e.preventDefault();
    const pos = position(plot, e);
    if (plot.gps && !e.ctrlKey && !e.metaKey && Math.abs(e.deltaX) > 3) {
      plot.center = [plot.center[0] + e.deltaX / plot.scale, plot.center[1] - e.deltaY / plot.scale];
      queueDraw(plot);
      return;
    }
    zoomPlot(plot, e.deltaY < 0 ? 1.18 : 1 / 1.18, pos);
  };
  plot.canvas.onkeydown = guard((e) => {
    if (e.key === "Enter" && plot.pinned) return jumpPlot(plot.pinned);
    if (e.key === "+" || e.key === "=" || e.key === "-") zoomPlot(plot, e.key === "-" ? 0.7 : 1.4);
    if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      const points = first.points;
      const i = plot.pinned ? points.findIndex((p) => p[0] === plot.pinned.point[0]) : -1;
      const k = clamp(i + (e.key === "ArrowLeft" ? -1 : 1), 0, points.length - 1);
      plot.pinned = { point: points[k], series: graphs.indexOf(first) };
      plot.selection = null;
      updatePlotFoot(plot);
      queueDraw(plot);
    }
  });
  updatePlotFoot(plot);
  drawPlot(plot);
  if (gps && !mapData)
    send("earth")
      .then((source) => {
        mapData = JSON.parse(source);
        if (plotting === plot) {
          plot.baseMap = null;
          drawPlot(plot);
        }
      })
      .catch(handleError);
}
function position(p, e) {
  const r = p.canvas.getBoundingClientRect();
  return { x: e.clientX - r.left, y: e.clientY - r.top };
}
function queueDraw(p) {
  if (!p.animation)
    p.animation = requestAnimationFrame(() => {
      p.animation = 0;
      drawPlot(p);
    });
}
function hoverPoint(p, x, y) {
  let nearest = null,
    distance = p.gps ? 32 * 32 : Infinity;
  p.graphs.forEach((g, i) => {
    if (p.hidden.has(i)) return;
    for (const point of g.points) {
      const xy = p.project(point, g);
      if (xy[0] < p.left || xy[0] > p.right) continue;
      const score = (xy[0] - x) ** 2 + (xy[1] - y) ** 2 * (p.gps ? 1 : 0.005);
      if (score < distance) {
        distance = score;
        nearest = { point, series: i };
      }
    }
  });
  return nearest;
}
function pointerMove(p, e) {
  if (!p.project) return;
  const { x, y } = position(p, e);
  if (p.drag) {
    p.drag.x1 = x;
    p.drag.y1 = y;
    if (p.gps && p.drag.center) {
      p.center = [p.drag.center[0] - (x - p.drag.x) / p.scale, p.drag.center[1] + (y - p.drag.y) / p.scale];
    }
    queueDraw(p);
    return;
  }
  p.hover = hoverPoint(p, x, y);
  if (p.hover) {
    const { point, series } = p.hover;
    const lines = p.gps
      ? `<div>${num(point[2], 6)}°, ${num(point[1], 6)}°</div>`
      : `<div class="small">${esc(labelX(point[1], p.time, p.x1 - p.x0, true))}</div>` +
        p.graphs
          .map((g, i) => {
            if (p.hidden.has(i)) return "";
            const item = i === series ? point : g.points.find((v) => v[0] === point[0]);
            if (!item) return "";
            return `<div class="row"><i class="dot" style="--line-color:${p.colors[i]}"></i><span class="ellipsis">${esc(colTitle(g.column))}</span><b>${num(item[2], 6)}</b></div>`;
          })
          .join("");
    p.tip.innerHTML = `<strong>${uiText("Строка")} ${fmt(point[0])}</strong>${lines}`;
    p.tip.hidden = false;
    const w = p.tip.offsetWidth,
      h = p.tip.offsetHeight;
    p.tip.style.left = clamp(x + w + 22 > p.w ? x - w - 15 : x + 15, 2, p.w - w - 2) + "px";
    p.tip.style.top = clamp(y - h - 10, 3, p.h - h - 3) + "px";
  } else p.tip.hidden = true;
  queueDraw(p);
}
function pointerUp(p, e) {
  if (!p.drag || !p.project) return;
  const d = p.drag,
    { x, y } = position(p, e);
  p.drag = null;
  if (Math.abs(x - d.x) < 5 && Math.abs(y - d.y) < 5) {
    p.pinned = hoverPoint(p, x, y);
    p.selection = null;
  } else if (!p.gps && Math.abs(x - d.x) > 5) {
    const a = p.unproject(Math.min(x, d.x)),
      b = p.unproject(Math.max(x, d.x));
    if (a < b) {
      p.selection = [a, b];
      p.pinned = null;
    }
  }
  p.hover = null;
  p.tip.hidden = true;
  updatePlotFoot(p);
  queueDraw(p);
}
function updatePlotFoot(p) {
  const foot = $(".plotFoot");
  const actions = $("#actions");
  actions.innerHTML = btn("preview", uiText("Обновить"), "reset", "ghost");
  if (p.selection) {
    const [a, b] = p.selection;
    foot.innerHTML = `<div class="readout"><span>${esc(labelX(a, p.time, b - a))} — ${esc(labelX(b, p.time, b - a))}</span></div><div class="row">${btn("zoom:range", uiText("Увеличить"), "fit", "link")}${mini("clearPlot", "close", uiText("Снять выделение"))}</div>`;
    actions.insertAdjacentHTML("beforeend", btn("range", uiText("Показать строки"), "filter", "primary"));
  } else if (p.pinned) {
    const { point, series } = p.pinned;
    foot.innerHTML = `<div class="readout"><span>${uiText("Строка")} ${fmt(point[0])}</span>${p.gps ? num(point[2], 6) + "°, " + num(point[1], 6) + "°" : esc(colTitle(p.graphs[series].column)) + " · " + num(point[2], 6)}</div>${mini("clearPlot", "close", uiText("Снять выделение"))}`;
    actions.insertAdjacentHTML("beforeend", btn("jumpPlot", uiText("К строке"), "arrow", "primary"));
  } else
    foot.innerHTML = note(
      p.gps
        ? uiText("Потяните карту для перемещения. Нажмите точку маршрута, чтобы перейти к строке.")
        : uiText("Выделите интервал мышью или нажмите точку, чтобы перейти к строке."),
    );
  $("#status").textContent =
    fmt(p.graphs[0].valid) +
    uiText(" точек") +
    (p.graphs[0].valid > p.graphs[0].points.length ? uiText(" · показаны экстремумы") : "");
}
function zoomPlot(p, factor, pos) {
  if (p.gps) {
    const a = pos?.x ?? p.w / 2,
      b = pos?.y ?? p.h / 2;
    const zoom = clamp(p.zoom * factor, 0.04, 10000);
    p.center[0] += ((a - p.w / 2) * (1 - p.zoom / zoom)) / p.scale;
    p.center[1] -= ((b - p.h / 2) * (1 - p.zoom / zoom)) / p.scale;
    p.zoom = zoom;
  } else {
    const domain = p.home[1] - p.home[0];
    const frac = clamp(((pos?.x ?? (p.left + p.right) / 2) - p.left) / (p.right - p.left), 0, 1);
    const anchor = p.x0 + (p.x1 - p.x0) * frac;
    const size = clamp((p.x1 - p.x0) / factor, domain / 5000, domain);
    p.x0 = clamp(anchor - size * frac, p.home[0], p.home[1] - size);
    p.x1 = p.x0 + size;
    p.selection = null;
  }
  p.hover = null;
  p.tip.hidden = true;
  queueDraw(p);
  updatePlotFoot(p);
}
function jumpPlot(hit) {
  return send("jump", { row: hit.point[0], column: plotting.graphs[hit.series].column });
}
async function plotAction(el, act, arg) {
  const p = plotting;
  if (!p) return;
  if (act === "legend") {
    const i = +arg;
    if (p.hidden.has(i)) p.hidden.delete(i);
    else if (p.graphs.filter((g, k) => g.valid && !p.hidden.has(k)).length > 1) p.hidden.add(i);
    el.classList.toggle("off", p.hidden.has(i));
    el.setAttribute("aria-pressed", String(!p.hidden.has(i)));
    p.pinned = null;
  }
  if (act === "zoom") {
    if (arg === "fit") {
      [p.x0, p.x1] = p.home;
      p.center = null;
      p.zoom = 1;
      p.selection = null;
    } else if (arg === "range" && p.selection) {
      [p.x0, p.x1] = p.selection;
      p.selection = null;
    } else {
      zoomPlot(p, arg === "in" ? 1.5 : 1 / 1.5);
      return;
    }
  }
  if (act === "clearPlot") {
    p.selection = null;
    p.pinned = null;
  }
  if (act === "jumpPlot" && p.pinned) return jumpPlot(p.pinned);
  if (act === "range" && p.selection) {
    return request(
      "range",
      { ...currentVersion(), rule: packedRule(), scope, min: p.selection[0], max: p.selection[1] },
      uiText("Выбираем строки…"),
    );
  }
  updatePlotFoot(p);
  queueDraw(p);
}
function setupCanvas(canvas) {
  const dpr = window.devicePixelRatio || 1;
  const w = canvas.clientWidth,
    h = canvas.clientHeight;
  if (canvas.width !== Math.round(w * dpr)) canvas.width = Math.round(w * dpr);
  if (canvas.height !== Math.round(h * dpr)) canvas.height = Math.round(h * dpr);
  const ctx = canvas.getContext("2d");
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, w, h);
  ctx.font = "11px -apple-system";
  ctx.lineJoin = "round";
  ctx.lineCap = "round";
  return { ctx, w, h, dpr };
}
function dot(ctx, x, y, r, color, outline = "") {
  ctx.beginPath();
  ctx.arc(x, y, r, 0, Math.PI * 2);
  ctx.fillStyle = color;
  ctx.fill();
  if (outline) {
    ctx.lineWidth = 2;
    ctx.strokeStyle = outline;
    ctx.stroke();
  }
}
function drawPlot(p) {
  if (p !== plotting) return;
  Object.assign(p, setupCanvas(p.canvas));
  const { ctx, w, h } = p;
  if (w < 10 || h < 10) return;
  if (p.gps) drawMap(p);
  else drawLineChart(p);
  const hit = p.hover || p.pinned;
  if (hit) {
    const [x, y] = p.project(hit.point, p.graphs[hit.series]);
    if (x < p.left || x > p.right || y < 0 || y > h) return;
    if (!p.gps) {
      ctx.strokeStyle = theme("muted");
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.setLineDash([3, 3]);
      ctx.moveTo(x, 8);
      ctx.lineTo(x, h - 25);
      ctx.stroke();
      ctx.setLineDash([]);
    }
    dot(ctx, x, y, 4.6, p.colors[hit.series], theme("paper"));
  }
}
function drawLineChart(p) {
  const { ctx, w, h, x0, x1, graphs } = p;
  const normalized = !!rule.params.normalize;
  const active = graphs.filter((g, i) => g.valid && !p.hidden.has(i));
  let lo = normalized ? 0 : Math.min(...active.map((g) => g.y0)),
    hi = normalized ? 100 : Math.max(...active.map((g) => g.y1));
  if (lo === hi) {
    lo -= Math.abs(lo) * 0.03 || 1;
    hi += Math.abs(hi) * 0.03 || 1;
  }
  const pad = normalized ? 0 : (hi - lo) * 0.045;
  const dy = nice((hi - lo + 2 * pad) / clamp(Math.round(h / 58), 3, 9));
  const y0 = Math.floor((lo - pad) / dy) * dy,
    y1 = Math.ceil((hi + pad) / dy) * dy;
  const left = (p.left = Math.ceil(
    Math.max(44, ctx.measureText(num(y0)).width + 16, ctx.measureText(num(y1)).width + 16),
  ));
  const right = (p.right = w - 12),
    top = 12,
    bottom = h - 30;
  const X = (x) => left + ((x - x0) / (x1 - x0)) * (right - left);
  const Y = (y) => bottom - ((y - y0) / (y1 - y0)) * (bottom - top);
  p.unproject = (x) => x0 + (x1 - x0) * clamp((x - left) / (right - left), 0, 1);
  p.project = (point, g) => [
    X(point[1]),
    Y(normalized ? (g.y1 === g.y0 ? 50 : (100 * (point[2] - g.y0)) / (g.y1 - g.y0)) : point[2]),
  ];
  ctx.fillStyle = theme("soft");
  ctx.strokeStyle = theme("hair");
  ctx.lineWidth = 1;
  ctx.textBaseline = "middle";
  ctx.textAlign = "right";
  for (let i = 0; i < 32 && y0 + i * dy < y1 + dy * 0.01; ++i) {
    const y = y0 + i * dy,
      at = Y(y);
    ctx.beginPath();
    ctx.moveTo(left, at);
    ctx.lineTo(right, at);
    ctx.stroke();
    ctx.fillText(num(Math.abs(y / dy) < 1e-8 ? 0 : y) + (normalized ? "%" : ""), left - 10, at);
  }
  const ticks = clamp(Math.floor((right - left) / (p.time ? 110 : 96)), 2, 9);
  for (let i = 0; i <= ticks; ++i) {
    const x = x0 + ((x1 - x0) * i) / ticks;
    ctx.textAlign = i === 0 ? "left" : i === ticks ? "right" : "center";
    ctx.fillText(labelX(x, p.time, x1 - x0), X(x), h - 12);
  }
  ctx.save();
  ctx.beginPath();
  ctx.rect(left - 1, top - 4, right - left + 2, bottom - top + 8);
  ctx.clip();
  graphs.forEach((g, k) => {
    if (!g.valid || p.hidden.has(k)) return;
    const color = p.colors[k];
    ctx.strokeStyle = color;
    ctx.lineWidth = g.points.length > 1200 ? 1.25 : 1.8;
    const points = g.points;
    const sparse = points.length < 100;
    const pixels = [];
    ctx.beginPath();
    for (let i = 0; i < points.length; ++i) {
      const point = points[i],
        [x, y] = p.project(point, g);
      if (point[3] || !i) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
      if (sparse || (point[3] && (i === points.length - 1 || points[i + 1][3]))) pixels.push([x, y]);
    }
    ctx.stroke();
    ctx.fillStyle = color;
    for (const [x, y] of pixels)
      if (x >= left - 1 && x <= right + 1) {
        if (sparse || pixels.length < 750) dot(ctx, x, y, 2.1, color);
        else ctx.fillRect(x - 0.65, y - 0.7, 1.3, 1.4);
      }
  });
  const drag = p.drag && Math.abs(p.drag.x - p.drag.x1) > 2 ? [p.drag.x, p.drag.x1] : null;
  if (drag || p.selection) {
    const [a, b] = drag || p.selection.map(X);
    ctx.fillStyle = p.colors[0] + "29";
    ctx.fillRect(a, top, b - a, bottom - top);
    ctx.strokeStyle = p.colors[0];
    ctx.lineWidth = 1.5;
    for (const x of [a, b]) {
      ctx.beginPath();
      ctx.moveTo(x, top);
      ctx.lineTo(x, bottom);
      ctx.stroke();
    }
  }
  ctx.restore();
}

const rad = Math.PI / 180;
function merc(y) {
  return Math.asinh(Math.tan(clamp(y, -85.05113, 85.05113) * rad)) / rad;
}
function latitude(y) {
  return Math.atan(Math.sinh(y * rad)) / rad;
}
function unwrap(x, origin) {
  return x + 360 * Math.round((origin - x) / 360);
}
function drawMap(p) {
  const { w, h, ctx } = p;
  const g = p.graphs[0],
    pts = g.points;
  const origin = pts[0][1];
  let west = Infinity,
    east = -Infinity;
  for (const sample of pts) {
    const x = unwrap(sample[1], origin);
    west = Math.min(west, x);
    east = Math.max(east, x);
  }
  const north = merc(g.y1),
    south = merc(g.y0);
  const midX = (west + east) / 2;
  if (!p.center) p.center = [midX, (north + south) / 2];
  const [lon, my] = p.center;
  const scale = (p.scale =
    p.zoom * Math.min((w - 80) / Math.max(east - west, 0.001), (h - 76) / Math.max(north - south, 0.001)));
  p.left = 0;
  p.right = w;
  const X = (x) => w / 2 + (x - lon) * scale;
  const Y = (y) => h / 2 + (my - merc(y)) * scale;
  p.project = (point) => [X(unwrap(point[1], origin)), Y(point[2])];
  const cacheKey = [lon, my, scale, w, h, p.dpr, !!mapData, theme("paper")].join();
  if (p.mapCache !== cacheKey) {
    const layer = document.createElement("canvas");
    layer.width = w * p.dpr;
    layer.height = h * p.dpr;
    const c = layer.getContext("2d");
    c.scale(p.dpr, p.dpr);
    const dark = matchMedia("(prefers-color-scheme: dark)").matches;
    const water = dark ? "#1a344b" : "#c4dfee",
      land = dark ? "#293638" : "#edf1e8";
    c.fillStyle = water;
    c.fillRect(0, 0, w, h);
    const x0 = lon - w / (2 * scale),
      x1 = lon + w / (2 * scale);
    const bottom = latitude(my - h / (2 * scale)),
      top = latitude(my + h / (2 * scale));
    if (mapData) {
      const shape = (key, color, lines = false) => {
        c.fillStyle = c.strokeStyle = color;
        c.lineWidth = lines ? clamp(scale / 550, 1, 3) : 0.45;
        for (const [a, b, e, d, paths] of mapData[key]) {
          if (b > top * 1000 || d < bottom * 1000) continue;
          for (
            let offset = Math.floor((x0 + 180) / 360) * 360;
            offset <= Math.floor((x1 + 180) / 360) * 360;
            offset += 360
          ) {
            if (a / 1000 + offset > x1 || e / 1000 + offset < x0) continue;
            c.beginPath();
            for (const path of paths) {
              for (let i = 0; i < path.length; i += 2) {
                const x = X(path[i] / 1000 + offset),
                  y = Y(path[i + 1] / 1000);
                if (!i) c.moveTo(x, y);
                else c.lineTo(x, y);
              }
              if (!lines) c.closePath();
            }
            if (lines) c.stroke();
            else c.fill("evenodd");
          }
        }
      };
      shape("land", land);
      shape("water", water);
      shape("rivers", dark ? "#345773" : "#add6ec", true);
    }
    const grid = nice((x1 - x0) / 6);
    c.strokeStyle = dark ? "#e1efff12" : "#25496812";
    c.lineWidth = 1;
    c.beginPath();
    for (let i = 0; i < 50; ++i) {
      const lon = (Math.ceil(x0 / grid) + i) * grid,
        lat = (Math.ceil(bottom / grid) + i) * grid;
      if (lon > x1 && lat > top) break;
      if (lon <= x1) {
        c.moveTo(X(lon), 0);
        c.lineTo(X(lon), h);
      }
      if (lat <= top) {
        c.moveTo(0, Y(lat));
        c.lineTo(w, Y(lat));
      }
    }
    c.stroke();
    if (mapData) {
      c.font = "500 11px -apple-system";
      c.textBaseline = "middle";
      const others = [];
      for (const [a, b, name] of mapData.cities) {
        const x = X(unwrap(a / 1000, lon)),
          y = Y(b / 1000);
        if (
          x < 0 ||
          x > w ||
          y < 0 ||
          y > h ||
          others.some(([u, v]) => Math.abs(u - x) < 85 && Math.abs(v - y) < 22)
        )
          continue;
        others.push([x, y]);
        dot(c, x, y, 2, theme("muted"));
        c.fillStyle = theme("soft");
        c.fillText(name, x + 6, y - 2);
      }
    }
    const meters = (111319.49 * Math.cos(latitude(my) * rad)) / scale;
    const length = nice(48 * meters);
    if (length > 0 && Number.isFinite(length)) {
      c.strokeStyle = theme("soft");
      c.lineWidth = 1.5;
      c.beginPath();
      c.moveTo(13, h - 16);
      c.lineTo(13, h - 12);
      c.lineTo(13 + length / meters, h - 12);
      c.lineTo(13 + length / meters, h - 16);
      c.stroke();
      c.textBaseline = "alphabetic";
      c.font = "11px -apple-system";
      c.fillStyle = theme("soft");
      c.fillText(length >= 1000 ? num(length / 1000) + uiText(" км") : num(length) + uiText(" м"), 13, h - 20);
    }
    p.baseMap = layer;
    p.mapCache = cacheKey;
  }
  ctx.drawImage(p.baseMap, 0, 0, w, h);
  ctx.beginPath();
  for (let i = 0; i < pts.length; i++) {
    const [x, y] = p.project(pts[i]);
    if (i === 0 || pts[i][3]) ctx.moveTo(x, y);
    else ctx.lineTo(x, y);
  }
  ctx.strokeStyle = theme("paper");
  ctx.lineWidth = 5;
  ctx.stroke();
  ctx.strokeStyle = p.colors[0];
  ctx.lineWidth = 2.7;
  ctx.stroke();
  for (const [at, color] of [
    [0, "#18ac7c"],
    [pts.length - 1, "#e85a4e"],
  ]) {
    const [x, y] = p.project(pts[at]);
    dot(ctx, x, y, 5.5, color, theme("paper"));
  }
}
