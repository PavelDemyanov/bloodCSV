// Executed inside the integration build's live WebKit page. Only the
// native file picker is replaced. Parsing, preview and writing are real.
let checks = 0;
const check = (v, why) => {
  if (!v) throw new Error(why + " · " + document.body.innerText.slice(0, 900));
  ++checks;
};
const run = async (op, setup = () => {}) => {
  switchOp(op);
  setup();
  renderControls();
  await preview();
  check(!!latest, op);
};
const exportAs = (category, audit = false) => request("export", { ...currentVersion(), category, audit });
const next = async (op) => {
  toRecipe();
  check(tab === "recipe" && steps.at(-1).rule.op === op, "step " + op);
};
check(doc.height === 5 && doc.width === 4 && doc.header && doc.selection.col === 1, "headers");
switchTab("files");
await openRef();
check(ref.header && ref.height === 5 && rule.op === "compare", "reference");
check(
  rule.keys[0] === 0 && rule.rightKeys[0] === 1 && rule.columns.length === 1 && rule.columns[0] === 1,
  "auto match",
);
await preview();
check(
  latest?.changed === 1 &&
    latest.counts.extra === 1 &&
    latest.counts.missing === 2 &&
    latest.counts.conflict === 3,
  "compare",
);
check(latest.page.rows[0].edits[0][2] === "125", "preview price");
for (let i = 0; i < 3; i++) {
  let blocked = false;
  try {
    await exportAs("result");
  } catch (e) {
    blocked = String(e).includes("новое имя");
  }
  check(blocked, "protect input " + i);
}
check((await exportAs("result")).path.endsWith("result.csv"), "export result");
check((await exportAs("all", true)).path.endsWith("audit.csv"), "export audit");
check((await exportAs("extra")).path.endsWith("extra.csv"), "export extra");
await next("compare");
switchOp("percent");
rule.params.value = "20";
await next("percent");
switchOp("output");
await next("output");
await handleControl(null, "saveRecipe");
steps = [];
await handleControl(null, "loadRecipe");
check(steps.length === 3 && steps[0].refBindings.length === 2, "round trip recipe");
await runReport("recipe");
check(
  latest.type === "recipe" && latest.rows[0].changed === 1 && latest.rows[1].changed === 5 && latest.issues === 3,
  "recipe",
);
check((await exportAs("result")).path.endsWith("recipe.csv"), "export recipe");
await runReport("batch");
check(
  latest.type === "batch" && latest.rows.length === 3 && latest.valid === 2,
  "folder with mismatched headers",
);
const folder = (await request("writeBatch", { version: latest.version })).path;
await run("splitFiles", () => (rule.params.value = "2"));
check(latest.rows.length === 3 && latest.rows[2].matched === 1, "split in chunks");
const chunks = (await request("writeParts", { version: latest.version })).path;
await run("splitFiles", () => {
  rule.params.style = "column";
  rule.columns = [2];
});
check(latest.rows.length === 3, "split by field");
const groups = (await request("writeParts", { version: latest.version })).path;
await run("merge");
check(latest.files === 3 && latest.added === 7 && latest.data.height === 12 && latest.data.width === 5, "merge");
check((await exportAs("result")).path.endsWith("merged.csv"), "export merged");
switchOp("dict");
rule.params.fromRef = true;
await openRef();
await preview();
check(latest?.changed === 3 && latest.page.rows[0].edits[0][2] === "200", "dictionary");
check((await exportAs("result")).path.endsWith("dictionary.csv"), "export dictionary");
await run("dedup", () => {
  rule.keys = [2];
  rule.params.style = "first";
});
check(latest.groups === 2 && latest.counts.remove === 2, "grouping");
const removed = currentPage.rows.find((r) => r.kind === "remove");
await handlePreview(null, "prefer", removed.row);
check(
  rule.preferred[0] === removed.row && currentPage.rows.some((r) => r.row === removed.row && r.kind === "keep"),
  "manual keeper",
);
await run("compare", () => {
  rule.keys = [0];
});
await openRef();
rule.params.conflicts = "last";
renderControls();
await preview();
check(latest?.changed === 2 && latest.counts.extra === 1 && latest.counts.conflict === 0, "last key");
return { checks, folder, chunks, groups };
