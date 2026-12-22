import { run as runCtb } from "./companies/ctb/index.js";
import { runHKI as runGmbHKI, runKLN as runGmbKLN, runNT as runGmbNT } from "./companies/gmb/index.js";
import { run as runKmb } from "./companies/kmb/index.js";
import { run as runKmbCtb } from "./companies/kmbctb/index.js";
import { run as runLrt } from "./companies/lrt/index.js";
import { run as runMtr } from "./companies/mtr/index.js";
import { run as runMtrbus } from "./companies/mtrbus/index.js";
import { run as runNlb } from "./companies/nlb/index.js";
import { run as runFare } from "./fare/index.js";
import { describeError, initRunLog, logInfo } from "./lib/run-log.js";
import { parseAll } from "./parse.js";
import { run as runKmbTimetable } from "./time_table/companies/kmb/index.js";
import { run as runGmbHkiTimetable } from "./time_table/companies/gmb/index.js";
import { run as runGmbKlnTimetable } from "./time_table/companies/gmb/index.js";
import { run as runGmbNtTimetable } from "./time_table/companies/gmb/index.js";
import { run as runLrtTimetable } from "./time_table/companies/lrt/index.js";
import { run as runMtrTimetable } from "./time_table/companies/mtr/index.js";
import { run as runKmbCtbTimetable } from "./time_table/companies/kmbctb/index.js";
import {
  run as runTimetable,
} from "./time_table/index.js";
import { GmbRegion } from "./companies/gmb/api.js";

type RunOptions = { fresh?: boolean; test?: boolean };

const companies: Record<string, (options: RunOptions) => Promise<void>> = {
  kmb: () => runKmb(),
  ctb: (options) => runCtb(options),
  kmbctb: () => runKmbCtb(),
  mtrbus: () => runMtrbus(),
  mtr: () => runMtr(),
  lrt: () => runLrt(),
  gmbhki: (options) => runGmbHKI(options),
  gmbkln: (options) => runGmbKLN(options),
  gmbnt: (options) => runGmbNT(options),
  nlb: (options) => runNlb(options),
  timetable: (options) => runTimetable(options),
  "timetable-kmb": (options) => runKmbTimetable(options),
  "timetable-gmbhki": (options) => runGmbHkiTimetable({ region: "HKI" as GmbRegion, fresh: options.fresh }),
  "timetable-gmbkln": (options) => runGmbKlnTimetable({ region: "KLN" as GmbRegion, fresh: options.fresh }),
  "timetable-gmbnt": (options) => runGmbNtTimetable({ region: "NT" as GmbRegion, fresh: options.fresh }),
  "timetable-lrt": (options) => runLrtTimetable(options),
  "timetable-mtr": (options) => runMtrTimetable(options),
  "timetable-kmbctb": (options) => runKmbCtbTimetable(options),
  fare: () => runFare(),
};

const KNOWN_FLAGS = new Set(["--fresh", "--test", "--parse-output"]);
const LOG_FILE_FLAG = "--log-file=";

/** Exit code when some targets failed but the rest of the run completed. */
const EXIT_PARTIAL_FAILURE = 2;

async function main(): Promise<number> {
  const args = process.argv.slice(2);
  const fresh = args.includes("--fresh");
  const test = args.includes("--test");
  const parseOutput = args.includes("--parse-output");

  const logFile = args.find((a) => a.startsWith(LOG_FILE_FLAG))?.slice(LOG_FILE_FLAG.length);
  if (logFile) initRunLog(logFile);

  const targets: string[] = [];
  for (const a of args) {
    if (KNOWN_FLAGS.has(a) || a.startsWith(LOG_FILE_FLAG)) continue;
    targets.push(a.startsWith("--") ? a.slice(2) : a);
  }

  const hasTargets = targets.length > 0;
  const finalTargets = hasTargets ? targets : Object.keys(companies);

  const unknown = finalTargets.filter((name) => !companies[name]);
  if (unknown.length > 0) {
    throw new Error(`Unknown company: ${unknown.join(", ")}. Available: ${Object.keys(companies).join(", ")}`);
  }
  const runners = finalTargets.map((name) => ({ name, runner: companies[name]! }));

  // Fetch when: no --parse-output, OR the user named specific targets.
  // (`--parse-output` alone with no targets means "just aggregate what's on disk".)
  // A failing target is logged and skipped so the others still run; its previous
  // output on disk is left untouched (each runner only writes after a full fetch).
  const failures: { name: string; message: string }[] = [];
  const shouldFetch = hasTargets || !parseOutput;
  if (shouldFetch) {
    for (const { name, runner } of runners) {
      const started = Date.now();
      try {
        await runner({ fresh, test });
        logInfo(`[run] ${name} OK (${Math.round((Date.now() - started) / 1000)}s)`);
      } catch (err) {
        failures.push({ name, message: describeError(err) });
        console.error(`[run] ${name} FAILED after ${Math.round((Date.now() - started) / 1000)}s:`, err);
      }
    }
  }

  // parseAll runs when: no targets given (full pipeline), OR --parse-output was requested.
  const shouldParse = !hasTargets || parseOutput;
  if (shouldParse) {
    await parseAll();
    logInfo("[run] parse OK");
  }

  if (shouldFetch) {
    logInfo(`[run] summary: ${finalTargets.length - failures.length}/${finalTargets.length} targets succeeded`);
  }
  if (failures.length > 0) {
    for (const f of failures) console.error(`[run] FAILED ${f.name}: ${f.message}`);
    return EXIT_PARTIAL_FAILURE;
  }
  return 0;
}

main().then(
  (code) => process.exit(code),
  (err) => {
    console.error("[run] FATAL:", err);
    process.exit(1);
  },
);
