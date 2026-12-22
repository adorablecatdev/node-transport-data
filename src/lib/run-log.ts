import { appendFileSync, mkdirSync } from "node:fs";
import { dirname } from "node:path";
import { format } from "node:util";

/**
 * Optional run log. When enabled via `initRunLog(path)`, every console.warn /
 * console.error (retries, skipped records, failed fetches, crashes) is also
 * appended to the file, plus any line written through `logInfo`.
 * Regular console.log progress output stays on the console only.
 */
let logPath: string | null = null;

function timestamp(): string {
  // "sv-SE" renders local time as "YYYY-MM-DD HH:mm:ss"
  return new Date().toLocaleString("sv-SE");
}

function write(level: string, message: string): void {
  if (!logPath) return;
  try {
    appendFileSync(logPath, `${timestamp()} [${level}] ${message}\n`, "utf8");
  } catch {
    // Never let logging break the run.
  }
}

export function initRunLog(path: string): void {
  mkdirSync(dirname(path), { recursive: true });
  logPath = path;
  write("INFO", `run started: ${process.argv.slice(2).join(" ")}`);

  const origWarn = console.warn.bind(console);
  const origError = console.error.bind(console);
  console.warn = (...args: unknown[]) => {
    origWarn(...args);
    write("WARN", format(...args));
  };
  console.error = (...args: unknown[]) => {
    origError(...args);
    write("ERROR", format(...args));
  };
}

/** console.log that is also recorded in the run log. */
export function logInfo(message: string): void {
  console.log(message);
  write("INFO", message);
}

/**
 * One-line error description including the underlying cause, e.g.
 * "fetch failed (ECONNREFUSED: connect ECONNREFUSED 127.0.0.1:9)".
 */
export function describeError(err: unknown): string {
  if (!(err instanceof Error)) return String(err);
  const cause = err.cause;
  if (cause instanceof Error) {
    const code = (cause as NodeJS.ErrnoException).code;
    return `${err.message} (${code ? `${code}: ` : ""}${cause.message})`;
  }
  return err.message;
}
