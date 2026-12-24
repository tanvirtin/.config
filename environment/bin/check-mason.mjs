import { existsSync, readFileSync, readdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const data = process.env.XDG_DATA_HOME || join(homedir(), ".local", "share");
const packages = process.argv[2] || join(data, "nvim", "mason", "packages");
const patched = new Map([
  [
    "minimatch",
    new Map([
      [3, "3.1.5"],
      [4, "4.2.6"],
      [10, "10.2.6"],
    ]),
  ],
  ["picomatch", new Map([[2, "2.3.2"]])],
  ["lodash", new Map([[4, "4.18.1"]])],
]);

let checked = 0;
function inspect(directory) {
  if (!existsSync(directory)) return;
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    if (!entry.isDirectory() || entry.name.startsWith(".")) continue;
    const path = join(directory, entry.name);
    if (entry.name.startsWith("@")) {
      inspect(path);
      continue;
    }
    const branches = patched.get(entry.name);
    if (branches) {
      const { version } = JSON.parse(
        readFileSync(join(path, "package.json"), "utf8"),
      );
      const parts = version.split(".").map(Number);
      const floor = branches.get(parts[0]);
      checked++;
      if (
        !floor ||
        !/^\d+\.\d+\.\d+$/.test(version) ||
        version.localeCompare(floor, "en", { numeric: true }) < 0
      ) {
        console.error(
          path,
          version,
          floor ? "upgrade to at least " + floor : "review unverified major",
        );
        process.exitCode = 1;
      }
    }
    inspect(join(path, "node_modules"));
  }
}

for (const entry of readdirSync(packages, { withFileTypes: true })) {
  if (entry.isDirectory()) inspect(join(packages, entry.name, "node_modules"));
}
if (checked === 0)
  throw new Error(
    "No matching dependencies found. Check the Mason profile path.",
  );
console.log(
  "Checked",
  checked,
  "Mason dependencies against the reviewed patch levels.",
);
