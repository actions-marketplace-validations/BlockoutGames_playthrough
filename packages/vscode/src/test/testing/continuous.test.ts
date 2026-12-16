import test from "node:test";
import assert from "node:assert/strict";
import { coalesce } from "../../testing/continuous";

test("saves during a run make one more run after it, never two at once", async () => {
	let runs = 0;
	let active = 0;
	let finish: () => void = () => {};
	const rerun = coalesce(async () => {
		runs++;
		active++;
		assert.equal(active, 1);
		await new Promise<void>((resolve) => (finish = resolve));
		active--;
	});
	const first = rerun();
	const second = rerun();
	const third = rerun();
	assert.equal(runs, 1);
	finish();
	await new Promise((resolve) => setImmediate(resolve));
	assert.equal(runs, 2);
	finish();
	await Promise.all([first, second, third]);
	assert.equal(runs, 2);

	const later = rerun();
	assert.equal(runs, 3);
	finish();
	await later;
});

test("a run that throws does not stop later runs", async () => {
	let runs = 0;
	const rerun = coalesce(async () => {
		runs++;
		throw new Error("broken");
	});
	await assert.rejects(rerun(), /broken/);
	await assert.rejects(rerun(), /broken/);
	assert.equal(runs, 2);
});
