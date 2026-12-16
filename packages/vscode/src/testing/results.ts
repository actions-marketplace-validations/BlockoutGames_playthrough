// Reads the --json results of a run into one outcome per test.

import { testId } from "./tree";

export interface TestResult {
	name: string;
	status: "passed" | "failed" | "skipped";
	seconds?: number;
	error?: string;
	line?: number;
	flaky?: boolean;
}

export interface FileResult {
	file: string;
	tests?: TestResult[];
	seconds?: number;
	/** The file failed to load. */
	error?: string;
}

export interface Outcome {
	id: string;
	file: string;
	status: TestResult["status"];
	/** Milliseconds. */
	duration: number;
	error?: string;
	line?: number;
	flaky: boolean;
}

export interface Results {
	tests: Outcome[];
	fileErrors: { file: string; error: string }[];
}

export function mapResults(results: unknown): Results {
	// Lune encodes an empty list as {}.
	if (results && typeof results === "object" && Object.keys(results).length === 0) results = [];
	if (!Array.isArray(results)) throw new Error("the results file does not hold a list of files");
	const tests: Outcome[] = [];
	const fileErrors: Results["fileErrors"] = [];
	for (const file of results as FileResult[]) {
		if (file.error) fileErrors.push({ file: file.file, error: file.error });
		for (const test of Array.isArray(file.tests) ? file.tests : []) {
			tests.push({
				id: testId(file.file, test.name),
				file: file.file,
				status: test.status,
				duration: Math.round((test.seconds ?? 0) * 1000),
				error: test.error,
				line: test.line,
				flaky: test.flaky === true,
			});
		}
	}
	return { tests, fileErrors };
}

/**
 * Why a run that wrote no results file failed, or undefined when it did not: with exit code 0 the
 * CLI ran nothing on purpose and said why, as `--last-failed` does for a level where nothing failed.
 */
export function missingResults(code: number | null, stderr: string): string | undefined {
	if (code === 0) return undefined;
	return stderr.trim() || `playthrough exited with code ${code} and wrote no results`;
}
