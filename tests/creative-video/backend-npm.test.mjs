// The real backend's npm install, run against a stub `npm` on PATH that
// records its arguments. npm only warns on an `engines` mismatch by default, so
// setup would stamp an install the pinned HyperFrames cannot run on.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { npmCi } from "../../skills/creative-video/scripts/lib/backend/browser.mjs";

test(
  "the install refuses a Node the packages' engines exclude",
  { skip: process.platform === "win32" && "the stub npm is a shell script" },
  async () => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "creative-npm-"));
    const said = path.join(tmp, "args");
    fs.writeFileSync(
      path.join(tmp, "npm"),
      `#!/bin/sh\nprintf '%s\\n' "$@" > '${said}'\n`,
      { mode: 0o755 },
    );
    try {
      const code = await npmCi(tmp, {
        ...process.env,
        PATH: `${tmp}${path.delimiter}${process.env.PATH}`,
      });
      assert.equal(code, 0);
      const args = fs.readFileSync(said, "utf8").trim().split("\n");
      assert.equal(args[0], "ci");
      assert.ok(args.includes("--engine-strict"), args.join(" "));
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  },
);
