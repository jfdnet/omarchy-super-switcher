const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const script = path.resolve(__dirname, "..", "overview", "restore-section.sh");
const emptySource = "-- Omarchy Super Switcher: no bindings in this section.\n";
const hasJq = spawnSync("jq", ["--version"]).status === 0;

// 隔离目录里跑清理脚本: 假的 omarchy-shell 决定插件是否仍启用, 假的 hyprctl 只记录
// 有没有被调用。目录名带空格, 用来确认路径是作为参数传递的。
function fixture(t, { enabled }) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), "ss-restore-"));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const bin = path.join(home, "bin");
  const dir = path.join(home, "hypr config", "super-switcher.d");
  const target = path.join(dir, "keybindings.lua");
  const reloads = path.join(home, "reloads");
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, "omarchy-shell"),
    '#!/usr/bin/env bash\nprintf \'[{"id":"io.github.jfdnet.super-switcher","enabled":%s}]\' "${FAKE_ENABLED:-true}"\n');
  fs.writeFileSync(path.join(bin, "hyprctl"), `#!/usr/bin/env bash\necho "$*" >> ${JSON.stringify(reloads)}\n`);
  for (const name of ["omarchy-shell", "hyprctl"])
    fs.chmodSync(path.join(bin, name), 0o755);
  const env = { ...process.env, PATH: `${bin}:${process.env.PATH}`,
    FAKE_ENABLED: enabled ? "true" : "false", SUPER_SWITCHER_RESTORE_DELAY: "0" };
  return {
    dir,
    target,
    reloaded: () => fs.existsSync(reloads),
    go: () => spawnSync("bash", [script, dir, target], { env, encoding: "utf8" })
  };
}

test("restore leaves the section alone while the plugin is still enabled", { skip: !hasJq }, t => {
  const f = fixture(t, { enabled: true });
  fs.mkdirSync(f.dir, { recursive: true });
  const before = "hl.bind(\"ALT + TAB\", 1)\n";
  fs.writeFileSync(f.target, before);
  const result = f.go();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(f.target, "utf8"), before);
  assert.equal(f.reloaded(), false);
});

test("restore empties the generated section and reloads once the plugin is disabled", { skip: !hasJq }, t => {
  const f = fixture(t, { enabled: false });
  const result = f.go();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.readFileSync(f.target, "utf8"), emptySource);
  assert.equal(f.reloaded(), true);
});

test("restore replaces a symlinked section instead of writing through it", { skip: !hasJq }, t => {
  const f = fixture(t, { enabled: false });
  fs.mkdirSync(f.dir, { recursive: true });
  const victim = path.join(f.dir, "victim.txt");
  fs.writeFileSync(victim, "keep me\n");
  fs.symlinkSync(victim, f.target);
  const result = f.go();
  assert.equal(result.status, 0, result.stderr);
  assert.equal(fs.lstatSync(f.target).isSymbolicLink(), false);
  assert.equal(fs.readFileSync(f.target, "utf8"), emptySource);
  assert.equal(fs.readFileSync(victim, "utf8"), "keep me\n");
});
